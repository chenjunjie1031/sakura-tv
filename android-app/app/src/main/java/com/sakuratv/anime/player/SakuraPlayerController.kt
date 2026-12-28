package com.sakuratv.anime.player

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.Surface
import android.view.SurfaceHolder
import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import com.sakuratv.anime.model.SiteConstants
import com.sakuratv.anime.network.HttpClients
import dev.jdtech.mpv.MPVLib

/**
 * 统一双引擎播放器控制器：
 * - 主内核：libmpv (GPU OpenGL ES 管线)，支持实时 60 帧平滑插帧 (interpolation + tscale) + Anime4K GLSL 实时超分
 * - 备内核：Media3 ExoPlayer，一键热切换并保留播放进度
 */
@OptIn(UnstableApi::class)
class SakuraPlayerController(
    private val context: Context,
    private val onPlaybackReady: () -> Unit,
    private val onPlaybackEnded: () -> Unit,
    private val onPlaybackError: (String) -> Unit,
) {
    private val mainHandler = Handler(Looper.getMainLooper())

    var engineType by mutableStateOf(PlayerEngineType.MPV)
        private set

    // 默认开启 60 帧平滑插帧 + 轻量 Anime4K 超分
    var interpolationEnabled by mutableStateOf(true)
        private set
    var interpolationMode by mutableStateOf(InterpolationMode.OVERSAMPLE)
        private set
    var anime4kMode by mutableStateOf(Anime4kMode.FAST_A)
        private set

    // 实时播放状态
    var isPlaying by mutableStateOf(false)
        private set
    var isBuffering by mutableStateOf(true)
        private set
    var positionMs by mutableLongStateOf(0L)
        private set
    var durationMs by mutableLongStateOf(0L)
        private set
    var bufferedMs by mutableLongStateOf(0L)
        private set
    var playbackSpeed by mutableFloatStateOf(1.0f)
        private set
    var resizeModeIdx by mutableIntStateOf(0) // 0: 适应 1: 铺满 2: 拉伸
        private set

    // 实时帧率遥测（用于面板可视化展示：例如 23.98fps -> 60.0fps）
    var sourceFps by mutableDoubleStateOf(0.0)
        private set
    var displayFps by mutableDoubleStateOf(60.0)
        private set

    private var currentUrl: String = ""
    private var pendingSeekMs: Long = 0L
    private var mpvLoadGen: Int = 0
    private var mpvActiveLoad: Boolean = false
    private var mpvFileLoaded: Boolean = false
    private var mpvIgnoredEndFiles: Int = 0
    private var mpvWatchdog: Runnable? = null
    private var released = false

    // MPV 状态
    private var mpv: MPVLib? = null
    private var mpvSurfaceAttached = false
    private var mpvPendingUrl: String? = null
    private var mpvObserver: MPVLib.EventObserver? = null

    // ExoPlayer 状态
    var exoPlayer: ExoPlayer? = null
        private set
    private var exoListener: Player.Listener? = null

    init {
        Anime4kShaders.ensureExtracted(context)
        initMpvEngine()
    }

    // -------------------------------------------------------------------------
    // 1. 初始化 libmpv GPU 增强内核
    // -------------------------------------------------------------------------

    private fun initMpvEngine() {
        if (mpv != null) return
        val instance = MPVLib.create(context.applicationContext) ?: return

        instance.setOptionString("profile", "fast")
        instance.setOptionString("vo", "null") // 等待 Surface 绑定后切换为 gpu
        instance.setOptionString("gpu-context", "android")
        instance.setOptionString("opengl-es", "yes")
        // 使用 mediacodec-copy（硬解+纹理拷贝）保证 100% 兼容 Anime4K GLSL 着色器与模拟器
        instance.setOptionString("hwdec", "mediacodec-copy")
        instance.setOptionString("hwdec-codecs", "h264,hevc,vp8,vp9,av1")
        instance.setOptionString("ao", "audiotrack,opensles")
        instance.setOptionString("tls-verify", "no")
        instance.setOptionString("user-agent", SiteConstants.USER_AGENT)
        instance.setOptionString("demuxer-max-bytes", "32MiB")
        instance.setOptionString("demuxer-max-back-bytes", "16MiB")
        instance.setOptionString("cache", "yes")
        instance.setOptionString("cache-secs", "20")
        instance.setOptionString("keep-open", "no")
        instance.setOptionString("force-window", "yes")
        instance.setOptionString("override-display-fps", "60")

        // 初始化实时 60 帧插帧参数
        if (interpolationEnabled) {
            instance.setOptionString("video-sync", "display-resample")
            instance.setOptionString("interpolation", "yes")
            instance.setOptionString("tscale", interpolationMode.tscale)
        } else {
            instance.setOptionString("video-sync", "audio")
            instance.setOptionString("interpolation", "no")
        }

        // 初始化 Anime4K GLSL 着色器链
        val chain = Anime4kShaders.buildGlslShaderChain(context, anime4kMode)
        if (chain.isNotEmpty()) {
            instance.setOptionString("glsl-shaders", chain)
        }

        instance.init()

        // 监听关键属性
        instance.observeProperty("time-pos", MPVLib.MpvFormat.MPV_FORMAT_DOUBLE)
        instance.observeProperty("duration", MPVLib.MpvFormat.MPV_FORMAT_DOUBLE)
        instance.observeProperty("demuxer-cache-time", MPVLib.MpvFormat.MPV_FORMAT_DOUBLE)
        instance.observeProperty("pause", MPVLib.MpvFormat.MPV_FORMAT_FLAG)
        instance.observeProperty("paused-for-cache", MPVLib.MpvFormat.MPV_FORMAT_FLAG)
        instance.observeProperty("eof-reached", MPVLib.MpvFormat.MPV_FORMAT_FLAG)
        instance.observeProperty("container-fps", MPVLib.MpvFormat.MPV_FORMAT_DOUBLE)
        instance.observeProperty("display-fps", MPVLib.MpvFormat.MPV_FORMAT_DOUBLE)

        val observer = object : MPVLib.EventObserver {
            override fun event(eventId: Int) {
                if (released || engineType != PlayerEngineType.MPV) return
                when (eventId) {
                    MPVLib.MpvEvent.MPV_EVENT_START_FILE -> {
                        mainHandler.post {
                            if (!released) {
                                mpvFileLoaded = false
                                isBuffering = true
                            }
                        }
                    }
                    MPVLib.MpvEvent.MPV_EVENT_FILE_LOADED -> {
                        mainHandler.post {
                            if (released) return@post
                            cancelWatchdog()
                            mpvFileLoaded = true
                            mpvActiveLoad = true
                            isBuffering = false
                            isPlaying = !(mpv?.getPropertyBoolean("pause") ?: false)
                            if (pendingSeekMs > 1000L) {
                                val sec = pendingSeekMs / 1000.0
                                pendingSeekMs = 0L
                                mpv?.command(arrayOf("seek", sec.toString(), "absolute"))
                            }
                            onPlaybackReady()
                        }
                    }
                    MPVLib.MpvEvent.MPV_EVENT_PLAYBACK_RESTART -> {
                        mainHandler.post {
                            if (!released) {
                                isBuffering = false
                                isPlaying = !(mpv?.getPropertyBoolean("pause") ?: false)
                            }
                        }
                    }
                    MPVLib.MpvEvent.MPV_EVENT_END_FILE -> {
                        mainHandler.post {
                            if (released) return@post
                            // 丢弃由 loadfile(replace) / stop 主动顶替旧流所产生的迟到 END_FILE 事件，
                            // 彻底杜绝“多条线路连锁误判失败后又自己播出来”的竞态问题。
                            if (mpvIgnoredEndFiles > 0) {
                                mpvIgnoredEndFiles--
                                return@post
                            }
                            cancelWatchdog()
                            val wasLoaded = mpvFileLoaded
                            mpvActiveLoad = false
                            mpvFileLoaded = false
                            isPlaying = false
                            isBuffering = false
                            if (!wasLoaded) {
                                onPlaybackError("MPV_LOAD_ERROR")
                            } else {
                                onPlaybackEnded()
                            }
                        }
                    }
                }
            }

            override fun eventProperty(property: String) {}

            override fun eventProperty(property: String, value: Long) {}

            override fun eventProperty(property: String, value: String) {}

            override fun eventProperty(property: String, value: Double) {
                if (released || engineType != PlayerEngineType.MPV) return
                mainHandler.post {
                    if (released) return@post
                    when (property) {
                        "time-pos" -> positionMs = (value * 1000.0).toLong().coerceAtLeast(0L)
                        "duration" -> if (value > 0) durationMs = (value * 1000.0).toLong()
                        "demuxer-cache-time" -> bufferedMs = (value * 1000.0).toLong().coerceAtLeast(0L)
                        "container-fps" -> if (value > 1.0) sourceFps = value
                        "display-fps" -> if (value > 10.0) displayFps = value
                    }
                }
            }

            override fun eventProperty(property: String, value: Boolean) {
                if (released || engineType != PlayerEngineType.MPV) return
                mainHandler.post {
                    if (released) return@post
                    when (property) {
                        "pause" -> isPlaying = !value
                        "paused-for-cache" -> isBuffering = value
                    }
                }
            }
        }
        instance.addObserver(observer)
        mpvObserver = observer
        mpv = instance
    }

    /** 提供给 SurfaceView 的 SurfaceHolder.Callback */
    val mpvSurfaceCallback = object : SurfaceHolder.Callback {
        override fun surfaceCreated(holder: SurfaceHolder) {
            attachMpvSurface(holder.surface)
        }

        override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
            if (width > 0 && height > 0) {
                runCatching { mpv?.setPropertyString("android-surface-size", "${width}x$height") }
            }
        }

        override fun surfaceDestroyed(holder: SurfaceHolder) {
            detachMpvSurface()
        }
    }

    private fun attachMpvSurface(surface: Surface) {
        val m = mpv ?: return
        runCatching {
            m.attachSurface(surface)
            m.setPropertyString("vo", "gpu")
            mpvSurfaceAttached = true
            mpvPendingUrl?.let { url ->
                mpvPendingUrl = null
                loadIntoMpv(url)
            }
        }
    }

    private fun detachMpvSurface() {
        val m = mpv ?: return
        mpvSurfaceAttached = false
        runCatching {
            m.setPropertyString("vo", "null")
            m.detachSurface()
        }
    }

    private fun cancelWatchdog() {
        mpvWatchdog?.let { mainHandler.removeCallbacks(it) }
        mpvWatchdog = null
    }

    private fun loadIntoMpv(url: String) {
        val m = mpv ?: return
        cancelWatchdog()
        val gen = ++mpvLoadGen
        // 如果当前已有活跃的旧加载/播放任务，本次 loadfile(replace) 会使 mpv 补发一次旧任务的 END_FILE
        if (mpvActiveLoad) {
            mpvIgnoredEndFiles++
        }
        mpvActiveLoad = true
        mpvFileLoaded = false
        isBuffering = true
        // 通过本机环回 OkHttp/BoringSSL 代理拉流，绕开 mbedTLS 握手失败并自动过滤 HLS 插播广告
        val playUrl = if (url.startsWith("http://") || url.startsWith("https://")) {
            LocalHlsProxy.wrapUrl(url)
        } else url
        val wd = Runnable {
            if (!released && engineType == PlayerEngineType.MPV && gen == mpvLoadGen && !mpvFileLoaded) {
                isBuffering = false
                onPlaybackError("MPV_LOAD_TIMEOUT")
            }
        }
        mpvWatchdog = wd
        mainHandler.postDelayed(wd, 12_000L)
        runCatching {
            m.setPropertyBoolean("pause", false)
            m.setPropertyDouble("speed", playbackSpeed.toDouble())
            m.command(arrayOf("loadfile", playUrl, "replace"))
        }.onFailure {
            cancelWatchdog()
            mpvActiveLoad = false
            onPlaybackError(it.message ?: "MPV loadfile failed")
        }
    }

    // -------------------------------------------------------------------------
    // 2. 初始化 ExoPlayer 备用轻量内核
    // -------------------------------------------------------------------------

    private fun ensureExoEngine(): ExoPlayer {
        exoPlayer?.let { return it }
        val dsFactory = OkHttpDataSource.Factory(HttpClients.mediaClient)
        val fastFailPolicy = object : DefaultLoadErrorHandlingPolicy(1) {
            override fun getRetryDelayMsFor(loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo): Long {
                val ex = loadErrorInfo.exception
                if (ex is HttpDataSource.InvalidResponseCodeException && ex.responseCode in listOf(403, 404, 410)) {
                    return C.TIME_UNSET
                }
                return super.getRetryDelayMsFor(loadErrorInfo)
            }
        }
        val mediaSourceFactory = DefaultMediaSourceFactory(dsFactory).setLoadErrorHandlingPolicy(fastFailPolicy)
        val player = ExoPlayer.Builder(context)
            .setMediaSourceFactory(mediaSourceFactory)
            .build()
            .apply { playWhenReady = true }

        val listener = object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                if (released || engineType != PlayerEngineType.EXO) return
                when (state) {
                    Player.STATE_BUFFERING -> isBuffering = true
                    Player.STATE_READY -> {
                        isBuffering = false
                        isPlaying = player.isPlaying
                        onPlaybackReady()
                    }
                    Player.STATE_ENDED -> {
                        isPlaying = false
                        onPlaybackEnded()
                    }
                }
            }

            override fun onIsPlayingChanged(playing: Boolean) {
                if (!released && engineType == PlayerEngineType.EXO) {
                    isPlaying = playing
                }
            }

            override fun onPlayerError(error: PlaybackException) {
                if (!released && engineType == PlayerEngineType.EXO) {
                    isBuffering = false
                    isPlaying = false
                    onPlaybackError(error.errorCodeName)
                }
            }
        }
        player.addListener(listener)
        exoListener = listener
        exoPlayer = player
        return player
    }

    fun pollExoProgress() {
        if (engineType != PlayerEngineType.EXO || released) return
        val p = exoPlayer ?: return
        isPlaying = p.isPlaying
        isBuffering = p.playbackState == Player.STATE_BUFFERING
        val d = p.duration
        if (d > 0) durationMs = d
        positionMs = p.currentPosition.coerceAtLeast(0L)
        bufferedMs = p.bufferedPosition.coerceAtLeast(0L)
        p.videoFormat?.frameRate?.let { fr ->
            if (fr > 1f) sourceFps = fr.toDouble()
        }
    }

    // -------------------------------------------------------------------------
    // 3. 统一播放控制接口
    // -------------------------------------------------------------------------

    fun loadUrl(url: String, preservePosition: Boolean = false) {
        val resumePos = if (preservePosition) positionMs.coerceAtLeast(0L) else 0L
        currentUrl = url
        pendingSeekMs = resumePos
        if (!preservePosition) {
            positionMs = 0L
            durationMs = 0L
            bufferedMs = 0L
        }
        isBuffering = true

        when (engineType) {
            PlayerEngineType.MPV -> {
                if (mpv == null) initMpvEngine()
                if (mpvSurfaceAttached) {
                    loadIntoMpv(url)
                } else {
                    mpvPendingUrl = url
                }
            }
            PlayerEngineType.EXO -> {
                val p = ensureExoEngine()
                p.stop()
                p.setMediaItem(MediaItem.fromUri(url))
                p.playbackParameters = PlaybackParameters(playbackSpeed)
                if (resumePos > 0L) p.seekTo(resumePos)
                p.prepare()
                p.playWhenReady = true
            }
        }
    }

    fun togglePlayPause() {
        when (engineType) {
            PlayerEngineType.MPV -> {
                val m = mpv ?: return
                val nextPause = isPlaying
                runCatching { m.setPropertyBoolean("pause", nextPause) }
                isPlaying = !nextPause
            }
            PlayerEngineType.EXO -> {
                val p = exoPlayer ?: return
                if (p.isPlaying) p.pause() else p.play()
                isPlaying = p.isPlaying
            }
        }
    }

    fun seekTo(targetMs: Long) {
        val clamped = targetMs.coerceIn(0L, durationMs.coerceAtLeast(1L))
        positionMs = clamped
        when (engineType) {
            PlayerEngineType.MPV -> {
                runCatching { mpv?.command(arrayOf("seek", (clamped / 1000.0).toString(), "absolute")) }
            }
            PlayerEngineType.EXO -> {
                exoPlayer?.seekTo(clamped)
            }
        }
    }

    fun setSpeed(speed: Float, persist: Boolean = true) {
        if (persist) playbackSpeed = speed
        when (engineType) {
            PlayerEngineType.MPV -> runCatching { mpv?.setPropertyDouble("speed", speed.toDouble()) }
            PlayerEngineType.EXO -> exoPlayer?.playbackParameters = PlaybackParameters(speed)
        }
    }

    fun cycleResizeMode() {
        resizeModeIdx = (resizeModeIdx + 1) % 3
        applyMpvResizeMode()
    }

    private fun applyMpvResizeMode() {
        val m = mpv ?: return
        runCatching {
            when (resizeModeIdx) {
                1 -> { // 铺满（裁剪黑边）
                    m.setPropertyBoolean("keepaspect", true)
                    m.setPropertyDouble("panscan", 1.0)
                }
                2 -> { // 拉伸填满
                    m.setPropertyBoolean("keepaspect", false)
                    m.setPropertyDouble("panscan", 0.0)
                }
                else -> { // 适应原始比例
                    m.setPropertyBoolean("keepaspect", true)
                    m.setPropertyDouble("panscan", 0.0)
                }
            }
        }
    }

    // -------------------------------------------------------------------------
    // 4. 实时热切换：60 帧平滑插帧 / Anime4K 超分 / 双内核切换
    // -------------------------------------------------------------------------

    fun setInterpolation(enabled: Boolean, mode: InterpolationMode = interpolationMode) {
        interpolationEnabled = enabled
        interpolationMode = mode
        val m = mpv ?: return
        runCatching {
            if (enabled) {
                m.setPropertyString("video-sync", "display-resample")
                m.setPropertyBoolean("interpolation", true)
                m.setPropertyString("tscale", mode.tscale)
            } else {
                m.setPropertyBoolean("interpolation", false)
                m.setPropertyString("video-sync", "audio")
            }
        }
    }

    fun setAnime4k(mode: Anime4kMode) {
        anime4kMode = mode
        val m = mpv ?: return
        runCatching {
            val chain = Anime4kShaders.buildGlslShaderChain(context, mode)
            m.setPropertyString("glsl-shaders", chain)
        }
    }

    fun switchEngine(target: PlayerEngineType) {
        if (target == engineType) return
        val resume = positionMs
        val url = currentUrl

        // 暂停旧引擎
        if (engineType == PlayerEngineType.MPV) {
            cancelWatchdog()
            if (mpvActiveLoad) {
                mpvIgnoredEndFiles++
                mpvActiveLoad = false
            }
            mpvFileLoaded = false
            runCatching { mpv?.setPropertyBoolean("pause", true) }
            runCatching { mpv?.command(arrayOf("stop")) }
        } else {
            exoPlayer?.stop()
        }

        engineType = target
        if (target == PlayerEngineType.MPV) {
            initMpvEngine()
        } else {
            ensureExoEngine()
        }

        if (url.isNotBlank()) {
            positionMs = resume
            loadUrl(url, preservePosition = true)
        }
    }

    fun clearBuffering() {
        isBuffering = false
    }

    fun release() {
        if (released) return
        released = true
        cancelWatchdog()
        runCatching {
            mpvObserver?.let { mpv?.removeObserver(it) }
            detachMpvSurface()
            mpv?.destroy()
        }
        mpv = null
        runCatching {
            exoListener?.let { exoPlayer?.removeListener(it) }
            exoPlayer?.release()
        }
        exoPlayer = null
    }
}
