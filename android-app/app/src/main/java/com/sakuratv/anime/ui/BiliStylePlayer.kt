package com.sakuratv.anime.ui

import android.app.Activity
import android.content.Context
import android.media.AudioManager
import android.view.SurfaceView
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import com.sakuratv.anime.model.EpisodeItem
import com.sakuratv.anime.model.PlayStreamSource
import com.sakuratv.anime.player.Anime4kMode
import com.sakuratv.anime.player.InterpolationMode
import com.sakuratv.anime.player.PlayerEngineType
import com.sakuratv.anime.player.SakuraPlayerController
import kotlinx.coroutines.delay
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.abs

private enum class PanelMode { NONE, EPISODES, SPEED, SOURCES, ENHANCE }

private enum class DragGestureMode { NONE, SEEK, BRIGHTNESS, VOLUME }

private val SPEED_OPTIONS = listOf(0.5f, 0.75f, 1.0f, 1.25f, 1.5f, 2.0f)

private fun formatDurationMs(ms: Long): String {
    val totalSec = (ms / 1000L).coerceAtLeast(0L)
    val h = totalSec / 3600L
    val m = (totalSec % 3600L) / 60L
    val s = totalSec % 60L
    return if (h > 0) String.format(Locale.US, "%d:%02d:%02d", h, m, s)
    else String.format(Locale.US, "%02d:%02d", m, s)
}

@Composable
private fun BiliSeekBar(
    progress: Float,
    buffered: Float,
    isScrubbing: Boolean,
    onScrubStartOrChange: (Float) -> Unit,
    onScrubEnd: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var barWidthPx by remember { mutableFloatStateOf(1f) }
    val clampedProgress = progress.coerceIn(0f, 1f)
    val clampedBuffered = buffered.coerceIn(0f, 1f)

    Box(
        modifier = modifier
            .height(24.dp)
            .onSizeChanged { barWidthPx = it.width.coerceAtLeast(1).toFloat() }
            .pointerInput(Unit) {
                detectTapGestures { offset ->
                    val frac = (offset.x / barWidthPx).coerceIn(0f, 1f)
                    onScrubStartOrChange(frac)
                    onScrubEnd()
                }
            }
            .pointerInput(Unit) {
                detectHorizontalDragGestures(
                    onDragStart = { offset ->
                        onScrubStartOrChange((offset.x / barWidthPx).coerceIn(0f, 1f))
                    },
                    onHorizontalDrag = { change, _ ->
                        change.consume()
                        onScrubStartOrChange((change.position.x / barWidthPx).coerceIn(0f, 1f))
                    },
                    onDragEnd = { onScrubEnd() },
                    onDragCancel = { onScrubEnd() },
                )
            },
        contentAlignment = Alignment.Center,
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            val trackHeight = if (isScrubbing) 4.dp.toPx() else 3.dp.toPx()
            val centerY = size.height / 2f
            val corner = CornerRadius(trackHeight / 2f, trackHeight / 2f)
            val thumbRadius = if (isScrubbing) 7.5.dp.toPx() else 5.5.dp.toPx()
            val usableWidth = (size.width - thumbRadius * 2f).coerceAtLeast(1f)
            val startX = thumbRadius

            drawRoundRect(
                color = Color(0x4DFFFFFF),
                topLeft = Offset(startX, centerY - trackHeight / 2f),
                size = Size(usableWidth, trackHeight),
                cornerRadius = corner,
            )
            if (clampedBuffered > 0f) {
                drawRoundRect(
                    color = Color(0x88FFFFFF),
                    topLeft = Offset(startX, centerY - trackHeight / 2f),
                    size = Size(usableWidth * clampedBuffered, trackHeight),
                    cornerRadius = corner,
                )
            }
            val activeW = usableWidth * clampedProgress
            if (activeW > 0f) {
                drawRoundRect(
                    color = SakuraPink,
                    topLeft = Offset(startX, centerY - trackHeight / 2f),
                    size = Size(activeW, trackHeight),
                    cornerRadius = corner,
                )
            }
            val cx = startX + activeW
            if (isScrubbing) {
                drawCircle(
                    color = Color(0x55FF5C8D),
                    radius = thumbRadius + 4.dp.toPx(),
                    center = Offset(cx, centerY),
                )
            }
            drawCircle(
                color = Color.White,
                radius = thumbRadius,
                center = Offset(cx, centerY),
            )
            drawCircle(
                color = SakuraPink,
                radius = thumbRadius - 1.8.dp.toPx(),
                center = Offset(cx, centerY),
            )
        }
    }
}

/**
 * 仿 B 站风格纯 Compose 播放器（双引擎：MPV GPU 实时 60 帧插帧 + Anime4K 超分 / Media3 ExoPlayer）
 */
@OptIn(UnstableApi::class)
@kotlin.OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BiliStylePlayer(
    controller: SakuraPlayerController,
    title: String,
    episodeName: String,
    statusText: String,
    isLoading: Boolean,
    isFullscreen: Boolean,
    episodes: List<EpisodeItem>,
    currentEpisodeId: Int,
    sources: List<PlayStreamSource>,
    currentSourceIdx: Int,
    hasNextEpisode: Boolean,
    onToggleFullscreen: () -> Unit,
    onBack: () -> Unit,
    onSelectEpisode: (Int) -> Unit,
    onNextEpisode: () -> Unit,
    onSelectSource: (Int) -> Unit,
    onReload: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val view = LocalView.current
    val activity = context as? Activity
    val audioManager = remember(context) { context.getSystemService(Context.AUDIO_SERVICE) as AudioManager }

    var controlsVisible by remember { mutableStateOf(true) }
    var isLocked by remember { mutableStateOf(false) }
    var activePanel by remember { mutableStateOf(PanelMode.NONE) }
    var interactTick by remember { mutableIntStateOf(0) }
    var clockText by remember { mutableStateOf("") }

    var isScrubbing by remember { mutableStateOf(false) }
    var scrubPosition by remember { mutableLongStateOf(0L) }

    var isLongPress2x by remember { mutableStateOf(false) }
    var gestureMode by remember { mutableStateOf(DragGestureMode.NONE) }
    var gestureSeekTarget by remember { mutableLongStateOf(0L) }
    var gestureSeekDelta by remember { mutableLongStateOf(0L) }
    var gesturePercent by remember { mutableFloatStateOf(0f) }
    var containerSize by remember { mutableStateOf(IntSize(1, 1)) }

    val isPlaying = controller.isPlaying
    val isBuffering = controller.isBuffering
    val currentPos = controller.positionMs
    val duration = controller.durationMs
    val bufferedPos = controller.bufferedMs
    val currentSpeed = controller.playbackSpeed

    LaunchedEffect(isFullscreen) {
        activePanel = PanelMode.NONE
    }

    DisposableEffect(isFullscreen) {
        val window = activity?.window
        if (window != null) {
            val ctrl = WindowCompat.getInsetsController(window, view)
            if (isFullscreen) {
                ctrl.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                ctrl.hide(WindowInsetsCompat.Type.systemBars())
            } else {
                ctrl.show(WindowInsetsCompat.Type.systemBars())
            }
        }
        onDispose {
            if (isFullscreen) {
                activity?.window?.let { w ->
                    WindowCompat.getInsetsController(w, view).show(WindowInsetsCompat.Type.systemBars())
                }
            }
        }
    }

    LaunchedEffect(controller) {
        val fmt = SimpleDateFormat("HH:mm", Locale.getDefault())
        while (true) {
            if (controller.engineType == PlayerEngineType.EXO && !isScrubbing && gestureMode != DragGestureMode.SEEK) {
                controller.pollExoProgress()
            }
            clockText = fmt.format(Date())
            delay(350L)
        }
    }

    LaunchedEffect(controlsVisible, interactTick, isPlaying, activePanel, isScrubbing) {
        if (controlsVisible && isPlaying && activePanel == PanelMode.NONE && !isScrubbing) {
            delay(4000L)
            controlsVisible = false
        }
    }

    val exoResizeMode = when (controller.resizeModeIdx) {
        1 -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
        2 -> AspectRatioFrameLayout.RESIZE_MODE_FILL
        else -> AspectRatioFrameLayout.RESIZE_MODE_FIT
    }
    val resizeLabel = when (controller.resizeModeIdx) {
        1 -> "铺满"
        2 -> "拉伸"
        else -> "适应"
    }

    Box(
        modifier = modifier
            .background(Color.Black)
            .onSizeChanged { containerSize = it },
    ) {
        // 1. 双引擎视频渲染画布（MPV SurfaceView / ExoPlayer PlayerView）
        if (controller.engineType == PlayerEngineType.MPV) {
            AndroidView(
                factory = { ctx ->
                    SurfaceView(ctx).apply {
                        holder.addCallback(controller.mpvSurfaceCallback)
                        layoutParams = FrameLayout.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT,
                            ViewGroup.LayoutParams.MATCH_PARENT,
                        )
                    }
                },
                modifier = Modifier.fillMaxSize(),
            )
        } else {
            AndroidView(
                factory = { ctx ->
                    PlayerView(ctx).apply {
                        player = controller.exoPlayer
                        useController = false
                        resizeMode = exoResizeMode
                        layoutParams = FrameLayout.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT,
                            ViewGroup.LayoutParams.MATCH_PARENT,
                        )
                    }
                },
                update = { pv ->
                    if (pv.player !== controller.exoPlayer) pv.player = controller.exoPlayer
                    if (pv.resizeMode != exoResizeMode) pv.resizeMode = exoResizeMode
                },
                modifier = Modifier.fillMaxSize(),
            )
        }

        // 2. 手势层
        Box(
            modifier = Modifier
                .fillMaxSize()
                .pointerInput(isLocked, currentSpeed) {
                    detectTapGestures(
                        onPress = {
                            tryAwaitRelease()
                            if (isLongPress2x) {
                                isLongPress2x = false
                                controller.setSpeed(currentSpeed, persist = false)
                            }
                        },
                        onTap = {
                            if (activePanel != PanelMode.NONE) {
                                activePanel = PanelMode.NONE
                            } else {
                                controlsVisible = !controlsVisible
                                interactTick++
                            }
                        },
                        onDoubleTap = {
                            if (!isLocked) {
                                controller.togglePlayPause()
                                interactTick++
                            }
                        },
                        onLongPress = {
                            if (!isLocked && controller.isPlaying) {
                                isLongPress2x = true
                                controller.setSpeed(2.0f, persist = false)
                            }
                        },
                    )
                }
                .pointerInput(isLocked, duration) {
                    var startX = 0f
                    var totalDx = 0f
                    var totalDy = 0f
                    var startPosMs = 0L
                    var startBrightness = 0.5f
                    var startVolRatio = 0.5f

                    detectDragGestures(
                        onDragStart = { offset ->
                            if (isLocked || activePanel != PanelMode.NONE) return@detectDragGestures
                            startX = offset.x
                            totalDx = 0f
                            totalDy = 0f
                            gestureMode = DragGestureMode.NONE
                            startPosMs = controller.positionMs.coerceAtLeast(0L)
                            val b = activity?.window?.attributes?.screenBrightness ?: -1f
                            startBrightness = if (b < 0f) 0.5f else b.coerceIn(0.05f, 1f)
                            val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                            startVolRatio = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC).toFloat() / maxVol
                        },
                        onDragEnd = {
                            if (gestureMode == DragGestureMode.SEEK) {
                                controller.seekTo(gestureSeekTarget)
                            }
                            gestureMode = DragGestureMode.NONE
                        },
                        onDragCancel = { gestureMode = DragGestureMode.NONE },
                        onDrag = { change, dragAmount ->
                            if (isLocked || activePanel != PanelMode.NONE) return@detectDragGestures
                            totalDx += dragAmount.x
                            totalDy += dragAmount.y

                            if (gestureMode == DragGestureMode.NONE) {
                                if (abs(totalDx) > 16f || abs(totalDy) > 16f) {
                                    gestureMode = if (abs(totalDx) > abs(totalDy)) {
                                        DragGestureMode.SEEK
                                    } else if (startX < containerSize.width / 2f) {
                                        DragGestureMode.BRIGHTNESS
                                    } else {
                                        DragGestureMode.VOLUME
                                    }
                                }
                            }

                            when (gestureMode) {
                                DragGestureMode.SEEK -> {
                                    change.consume()
                                    val w = containerSize.width.coerceAtLeast(1).toFloat()
                                    val deltaMs = ((totalDx / w) * 90_000f).toLong()
                                    val maxDur = duration.coerceAtLeast(1L)
                                    gestureSeekTarget = (startPosMs + deltaMs).coerceIn(0L, maxDur)
                                    gestureSeekDelta = gestureSeekTarget - startPosMs
                                }
                                DragGestureMode.BRIGHTNESS -> {
                                    change.consume()
                                    val h = containerSize.height.coerceAtLeast(1).toFloat()
                                    val target = (startBrightness - totalDy / (h * 0.75f)).coerceIn(0.02f, 1f)
                                    gesturePercent = target
                                    activity?.window?.let { win ->
                                        val lp = win.attributes
                                        lp.screenBrightness = target
                                        win.attributes = lp
                                    }
                                }
                                DragGestureMode.VOLUME -> {
                                    change.consume()
                                    val h = containerSize.height.coerceAtLeast(1).toFloat()
                                    val target = (startVolRatio - totalDy / (h * 0.75f)).coerceIn(0f, 1f)
                                    gesturePercent = target
                                    val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                                    audioManager.setStreamVolume(
                                        AudioManager.STREAM_MUSIC,
                                        (target * maxVol).toInt().coerceIn(0, maxVol),
                                        0,
                                    )
                                }
                                DragGestureMode.NONE -> Unit
                            }
                        },
                    )
                },
        )

        // 3. 长按 2.0x 倍速提示胶囊
        AnimatedVisibility(
            visible = isLongPress2x,
            enter = fadeIn(),
            exit = fadeOut(),
            modifier = Modifier
                .align(Alignment.TopCenter)
                .padding(top = 16.dp),
        ) {
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color(0xB8000000))
                    .padding(horizontal = 14.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Icon(Icons.Default.FastForward, contentDescription = null, tint = SakuraPink, modifier = Modifier.size(16.dp))
                Text("2.0x 倍速播放中", color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            }
        }

        // 4. 拖动进度条或手势滑动时的居中 HUD
        if (gestureMode != DragGestureMode.NONE || isScrubbing) {
            Box(
                modifier = Modifier
                    .align(Alignment.Center)
                    .clip(RoundedCornerShape(12.dp))
                    .background(Color(0xCC12141C))
                    .padding(horizontal = 18.dp, vertical = 10.dp),
            ) {
                when {
                    isScrubbing -> {
                        Text(
                            text = "${formatDurationMs(scrubPosition)} / ${formatDurationMs(duration)}",
                            color = Color.White,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.Bold,
                        )
                    }
                    gestureMode == DragGestureMode.SEEK -> {
                        val sign = if (gestureSeekDelta >= 0) "+" else "-"
                        val sec = abs(gestureSeekDelta) / 1000L
                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                            Text(
                                text = "${formatDurationMs(gestureSeekTarget)} / ${formatDurationMs(duration)}",
                                color = Color.White,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.Bold,
                            )
                            Text(text = "$sign${sec}s", color = SakuraPink, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                        }
                    }
                    gestureMode == DragGestureMode.BRIGHTNESS || gestureMode == DragGestureMode.VOLUME -> {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Icon(
                                imageVector = if (gestureMode == DragGestureMode.BRIGHTNESS) Icons.Default.Brightness6
                                else Icons.AutoMirrored.Filled.VolumeUp,
                                contentDescription = null,
                                tint = SakuraPink,
                                modifier = Modifier.size(20.dp),
                            )
                            Box(
                                modifier = Modifier
                                    .width(108.dp)
                                    .height(4.dp)
                                    .clip(RoundedCornerShape(2.dp))
                                    .background(Color(0x55FFFFFF)),
                            ) {
                                Box(
                                    modifier = Modifier
                                        .fillMaxHeight()
                                        .fillMaxWidth(gesturePercent.coerceIn(0f, 1f))
                                        .background(SakuraPink),
                                )
                            }
                            Text("${(gesturePercent * 100).toInt()}%", color = Color.White, fontSize = 12.sp)
                        }
                    }
                }
            }
        }

        // 5. 无转圈律动波浪缓冲提示 + 底部微光流动条
        if ((isLoading || isBuffering) && gestureMode == DragGestureMode.NONE && !isScrubbing) {
            SakuraFlowBar(modifier = Modifier.align(Alignment.BottomCenter))
            Row(
                modifier = Modifier
                    .align(Alignment.Center)
                    .clip(RoundedCornerShape(18.dp))
                    .background(Color(0xA811131B))
                    .padding(horizontal = 16.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                SakuraPulseWave(barWidth = 3.5.dp, maxHeight = 18.dp)
                Text(
                    text = statusText.ifBlank { "正在缓冲..." },
                    color = Color(0xFFF0F2F7),
                    fontSize = 12.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        // 6. 全屏左侧防误触锁屏按钮
        AnimatedVisibility(
            visible = isFullscreen && controlsVisible && activePanel == PanelMode.NONE,
            enter = fadeIn(),
            exit = fadeOut(),
            modifier = Modifier
                .align(Alignment.CenterStart)
                .padding(start = 18.dp),
        ) {
            IconButton(
                onClick = {
                    isLocked = !isLocked
                    interactTick++
                },
                modifier = Modifier
                    .size(40.dp)
                    .clip(CircleShape)
                    .background(Color(0x88000000)),
            ) {
                Icon(
                    imageVector = if (isLocked) Icons.Default.Lock else Icons.Default.LockOpen,
                    contentDescription = "锁屏",
                    tint = if (isLocked) SakuraPink else Color.White,
                    modifier = Modifier.size(20.dp),
                )
            }
        }

        // 7. 顶底半透明渐变控制栏
        AnimatedVisibility(
            visible = controlsVisible && !isLocked && !(isFullscreen && activePanel != PanelMode.NONE),
            enter = fadeIn(),
            exit = fadeOut(),
            modifier = Modifier.fillMaxSize(),
        ) {
            Box(modifier = Modifier.fillMaxSize()) {
                // 顶栏
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .align(Alignment.TopCenter)
                        .background(
                            Brush.verticalGradient(
                                colors = listOf(Color(0xCC000000), Color(0x44000000), Color.Transparent),
                            ),
                        )
                        .padding(
                            start = if (isFullscreen) 14.dp else 4.dp,
                            end = if (isFullscreen) 14.dp else 6.dp,
                            top = if (isFullscreen) 10.dp else 4.dp,
                            bottom = 14.dp,
                        ),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(
                        onClick = { if (isFullscreen) onToggleFullscreen() else onBack() },
                        modifier = Modifier.size(36.dp),
                    ) {
                        Icon(
                            imageVector = Icons.AutoMirrored.Filled.ArrowBack,
                            contentDescription = "返回",
                            tint = Color.White,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                    Text(
                        text = if (episodeName.isNotBlank()) "$title · $episodeName" else title.ifBlank { "樱花TV" },
                        color = Color.White,
                        fontSize = if (isFullscreen) 15.sp else 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    if (isFullscreen && clockText.isNotBlank()) {
                        Text(
                            text = clockText,
                            color = Color(0xCCFFFFFF),
                            fontSize = 12.sp,
                            modifier = Modifier.padding(end = 8.dp),
                        )
                    }

                    // 实时 60 帧 / Anime4K 状态徽章（点击直达画质增强面板）
                    if (controller.engineType == PlayerEngineType.MPV &&
                        (controller.interpolationEnabled || controller.anime4kMode != Anime4kMode.OFF)
                    ) {
                        val badgeText = buildList {
                            if (controller.interpolationEnabled) add("60帧")
                            if (controller.anime4kMode != Anime4kMode.OFF) add("A4K")
                        }.joinToString("·")
                        Text(
                            text = badgeText,
                            color = SakuraPink,
                            fontSize = 10.sp,
                            fontWeight = FontWeight.Bold,
                            modifier = Modifier
                                .padding(end = 6.dp)
                                .clip(RoundedCornerShape(4.dp))
                                .background(Color(0x44FF5C8D))
                                .border(0.7.dp, Color(0x88FF5C8D), RoundedCornerShape(4.dp))
                                .clickable {
                                    activePanel = PanelMode.ENHANCE
                                    interactTick++
                                }
                                .padding(horizontal = 6.dp, vertical = 3.dp),
                        )
                    }

                    Text(
                        text = resizeLabel,
                        color = Color(0xEEFFFFFF),
                        fontSize = 11.sp,
                        modifier = Modifier
                            .clip(RoundedCornerShape(4.dp))
                            .background(Color(0x55000000))
                            .clickable {
                                controller.cycleResizeMode()
                                interactTick++
                            }
                            .padding(horizontal = 7.dp, vertical = 4.dp),
                    )
                    Spacer(modifier = Modifier.width(2.dp))
                    IconButton(
                        onClick = {
                            onReload()
                            interactTick++
                        },
                        modifier = Modifier.size(32.dp),
                    ) {
                        Icon(
                            imageVector = Icons.Default.Refresh,
                            contentDescription = "刷新",
                            tint = Color.White,
                            modifier = Modifier.size(18.dp),
                        )
                    }
                }

                // 底栏
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .align(Alignment.BottomCenter)
                        .background(
                            Brush.verticalGradient(
                                colors = listOf(Color.Transparent, Color(0x55000000), Color(0xD9000000)),
                            ),
                        )
                        .padding(
                            start = if (isFullscreen) 18.dp else 10.dp,
                            end = if (isFullscreen) 18.dp else 10.dp,
                            top = 12.dp,
                            bottom = if (isFullscreen) 12.dp else 6.dp,
                        ),
                ) {
                    val displayPos = if (isScrubbing) scrubPosition else currentPos
                    val safeDuration = duration.coerceAtLeast(1L)
                    val progressFrac = (displayPos.toFloat() / safeDuration).coerceIn(0f, 1f)
                    val bufferedFrac = (bufferedPos.toFloat() / safeDuration).coerceIn(0f, 1f)

                    BiliSeekBar(
                        progress = progressFrac,
                        buffered = bufferedFrac,
                        isScrubbing = isScrubbing,
                        onScrubStartOrChange = { frac ->
                            isScrubbing = true
                            scrubPosition = (frac * safeDuration).toLong()
                            interactTick++
                        },
                        onScrubEnd = {
                            controller.seekTo(scrubPosition)
                            isScrubbing = false
                            interactTick++
                        },
                        modifier = Modifier.fillMaxWidth(),
                    )

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        IconButton(
                            onClick = {
                                controller.togglePlayPause()
                                interactTick++
                            },
                            modifier = Modifier.size(30.dp),
                        ) {
                            Icon(
                                imageVector = if (isPlaying) Icons.Default.Pause else Icons.Default.PlayArrow,
                                contentDescription = "播放暂停",
                                tint = Color.White,
                                modifier = Modifier.size(22.dp),
                            )
                        }

                        if (hasNextEpisode) {
                            IconButton(
                                onClick = {
                                    onNextEpisode()
                                    interactTick++
                                },
                                modifier = Modifier.size(28.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Default.SkipNext,
                                    contentDescription = "下一集",
                                    tint = Color.White,
                                    modifier = Modifier.size(20.dp),
                                )
                            }
                        }

                        Spacer(modifier = Modifier.width(3.dp))
                        Text(
                            text = "${formatDurationMs(displayPos)} / ${formatDurationMs(duration)}",
                            color = Color(0xEEFFFFFF),
                            fontSize = 11.sp,
                        )

                        Spacer(modifier = Modifier.weight(1f))

                        // 画质/插帧/超分增强入口
                        val enhanceActive = controller.engineType == PlayerEngineType.MPV &&
                            (controller.interpolationEnabled || controller.anime4kMode != Anime4kMode.OFF)
                        Text(
                            text = "画质",
                            color = if (enhanceActive) SakuraPink else Color.White,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.SemiBold,
                            modifier = Modifier
                                .clip(RoundedCornerShape(4.dp))
                                .clickable {
                                    activePanel = PanelMode.ENHANCE
                                    interactTick++
                                }
                                .padding(horizontal = 7.dp, vertical = 4.dp),
                        )

                        // 倍速按钮
                        Text(
                            text = if (currentSpeed == 1.0f) "倍速" else "${currentSpeed}x",
                            color = if (currentSpeed != 1.0f) SakuraPink else Color.White,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                            modifier = Modifier
                                .clip(RoundedCornerShape(4.dp))
                                .clickable {
                                    activePanel = PanelMode.SPEED
                                    interactTick++
                                }
                                .padding(horizontal = 7.dp, vertical = 4.dp),
                        )

                        // 线路按钮
                        if (sources.isNotEmpty()) {
                            val activeLabel = if (sources.size > 1) "线路${currentSourceIdx + 1}" else "线路"
                            Text(
                                text = activeLabel,
                                color = Color.White,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Medium,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(4.dp))
                                    .clickable {
                                        activePanel = PanelMode.SOURCES
                                        interactTick++
                                    }
                                    .padding(horizontal = 7.dp, vertical = 4.dp),
                            )
                        }

                        if (isFullscreen && episodes.isNotEmpty()) {
                            Text(
                                text = "选集",
                                color = Color.White,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Medium,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(4.dp))
                                    .clickable {
                                        activePanel = PanelMode.EPISODES
                                        interactTick++
                                    }
                                    .padding(horizontal = 7.dp, vertical = 4.dp),
                            )
                        }

                        IconButton(
                            onClick = {
                                onToggleFullscreen()
                                interactTick++
                            },
                            modifier = Modifier.size(30.dp),
                        ) {
                            Icon(
                                imageVector = if (isFullscreen) Icons.Default.FullscreenExit else Icons.Default.Fullscreen,
                                contentDescription = "全屏切换",
                                tint = Color.White,
                                modifier = Modifier.size(20.dp),
                            )
                        }
                    }
                }
            }
        }

        // 8A. 全屏横屏模式：右侧滑出式半透明抽屉
        AnimatedVisibility(
            visible = isFullscreen && activePanel != PanelMode.NONE,
            enter = slideInHorizontally(initialOffsetX = { it }) + fadeIn(),
            exit = slideOutHorizontally(targetOffsetX = { it }) + fadeOut(),
            modifier = Modifier
                .align(Alignment.CenterEnd)
                .fillMaxHeight()
                .width(292.dp),
        ) {
            PlayerOptionPanelContent(
                mode = activePanel,
                controller = controller,
                sources = sources,
                currentSourceIdx = currentSourceIdx,
                episodes = episodes,
                currentEpisodeId = currentEpisodeId,
                onClose = { activePanel = PanelMode.NONE },
                onPickSpeed = { sp ->
                    controller.setSpeed(sp, persist = true)
                    activePanel = PanelMode.NONE
                    interactTick++
                },
                onPickSource = { idx ->
                    onSelectSource(idx)
                    activePanel = PanelMode.NONE
                    interactTick++
                },
                onPickEpisode = { epId ->
                    onSelectEpisode(epId)
                    activePanel = PanelMode.NONE
                    interactTick++
                },
                modifier = Modifier
                    .fillMaxSize()
                    .background(Color(0xEB11131B))
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null,
                        onClick = {},
                    )
                    .padding(14.dp),
            )
        }
    }

    // 8B. 竖屏小窗模式：底部弹出清爽 ModalBottomSheet
    if (!isFullscreen && activePanel != PanelMode.NONE) {
        ModalBottomSheet(
            onDismissRequest = { activePanel = PanelMode.NONE },
            containerColor = SakuraSurface,
            dragHandle = { BottomSheetDefaults.DragHandle(color = SakuraDivider) },
        ) {
            PlayerOptionPanelContent(
                mode = activePanel,
                controller = controller,
                sources = sources,
                currentSourceIdx = currentSourceIdx,
                episodes = episodes,
                currentEpisodeId = currentEpisodeId,
                onClose = { activePanel = PanelMode.NONE },
                onPickSpeed = { sp ->
                    controller.setSpeed(sp, persist = true)
                    activePanel = PanelMode.NONE
                    interactTick++
                },
                onPickSource = { idx ->
                    onSelectSource(idx)
                    activePanel = PanelMode.NONE
                    interactTick++
                },
                onPickEpisode = { epId ->
                    onSelectEpisode(epId)
                    activePanel = PanelMode.NONE
                    interactTick++
                },
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(horizontal = 16.dp, vertical = 4.dp)
                    .padding(bottom = 18.dp),
            )
        }
    }
}

@Composable
private fun PlayerOptionPanelContent(
    mode: PanelMode,
    controller: SakuraPlayerController,
    sources: List<PlayStreamSource>,
    currentSourceIdx: Int,
    episodes: List<EpisodeItem>,
    currentEpisodeId: Int,
    onClose: () -> Unit,
    onPickSpeed: (Float) -> Unit,
    onPickSource: (Int) -> Unit,
    onPickEpisode: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(modifier = modifier) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = when (mode) {
                    PanelMode.SPEED -> "播放倍速"
                    PanelMode.SOURCES -> "切换播放线路（自动保留进度）"
                    PanelMode.EPISODES -> "选集 (${episodes.size})"
                    PanelMode.ENHANCE -> "画质与 60 帧增强引擎"
                    PanelMode.NONE -> ""
                },
                color = Color.White,
                fontSize = 14.sp,
                fontWeight = FontWeight.Bold,
            )
            IconButton(onClick = onClose, modifier = Modifier.size(26.dp)) {
                Icon(Icons.Default.Close, contentDescription = "关闭", tint = SakuraTextSecondary, modifier = Modifier.size(18.dp))
            }
        }
        Spacer(modifier = Modifier.height(10.dp))

        when (mode) {
            PanelMode.ENHANCE -> {
                val isMpv = controller.engineType == PlayerEngineType.MPV
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(max = 420.dp)
                        .verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    // 1. 实时 60 帧平滑插帧控制区
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(Color(0x18FFFFFF))
                            .padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text("60 帧平滑插帧 (GPU)", color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                                val fpsInfo = if (controller.sourceFps > 1.0) {
                                    val srcStr = String.format(Locale.US, "%.1f", controller.sourceFps)
                                    val outStr = if (isMpv && controller.interpolationEnabled) {
                                        String.format(Locale.US, "%.0f", controller.displayFps)
                                    } else srcStr
                                    "源视频 ${srcStr}fps -> 实时渲染 ${outStr}fps"
                                } else {
                                    "实时时间轴帧插值，消除 24fps 番剧顿挫"
                                }
                                Text(fpsInfo, color = if (isMpv && controller.interpolationEnabled) SakuraPink else SakuraTextSecondary, fontSize = 11.sp)
                            }
                            Switch(
                                checked = isMpv && controller.interpolationEnabled,
                                onCheckedChange = { on ->
                                    if (!isMpv && on) controller.switchEngine(PlayerEngineType.MPV)
                                    controller.setInterpolation(on)
                                },
                                colors = SwitchDefaults.colors(
                                    checkedThumbColor = Color.White,
                                    checkedTrackColor = SakuraPink,
                                ),
                            )
                        }

                        if (isMpv && controller.interpolationEnabled) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                InterpolationMode.entries.forEach { m ->
                                    val on = m == controller.interpolationMode
                                    Box(
                                        modifier = Modifier
                                            .weight(1f)
                                            .clip(RoundedCornerShape(8.dp))
                                            .background(if (on) SakuraPinkSoft else Color(0x1AFFFFFF))
                                            .border(1.dp, if (on) SakuraPink else Color.Transparent, RoundedCornerShape(8.dp))
                                            .clickable { controller.setInterpolation(true, m) }
                                            .padding(vertical = 8.dp, horizontal = 4.dp),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Text(
                                            text = m.label,
                                            color = if (on) SakuraPink else Color.White,
                                            fontSize = 11.sp,
                                            fontWeight = if (on) FontWeight.Bold else FontWeight.Normal,
                                            maxLines = 1,
                                        )
                                    }
                                }
                            }
                        }
                    }

                    // 2. Anime4K GLSL 实时超分
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(Color(0x18FFFFFF))
                            .padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text("Anime4K 实时超分着色器 (GLSL)", color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                        Text(
                            text = if (isMpv) controller.anime4kMode.desc else "切换回 MPV GPU 内核后生效",
                            color = SakuraTextSecondary,
                            fontSize = 11.sp,
                        )
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Anime4kMode.entries.forEach { m ->
                                val on = isMpv && m == controller.anime4kMode
                                Box(
                                    modifier = Modifier
                                        .weight(1f)
                                        .clip(RoundedCornerShape(8.dp))
                                        .background(if (on) SakuraPinkSoft else Color(0x1AFFFFFF))
                                        .border(1.dp, if (on) SakuraPink else Color.Transparent, RoundedCornerShape(8.dp))
                                        .clickable {
                                            if (!isMpv && m != Anime4kMode.OFF) controller.switchEngine(PlayerEngineType.MPV)
                                            controller.setAnime4k(m)
                                        }
                                        .padding(vertical = 8.dp, horizontal = 2.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text(
                                        text = m.label,
                                        color = if (on) SakuraPink else Color.White,
                                        fontSize = 11.sp,
                                        fontWeight = if (on) FontWeight.Bold else FontWeight.Normal,
                                        maxLines = 1,
                                    )
                                }
                            }
                        }
                    }

                    // 3. 双播放器内核切换
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(Color(0x18FFFFFF))
                            .padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text("播放引擎内核（切换自动保留进度）", color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                        PlayerEngineType.entries.forEach { eng ->
                            val on = eng == controller.engineType
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(if (on) SakuraPinkSoft else Color(0x16FFFFFF))
                                    .border(1.dp, if (on) SakuraPink else Color.Transparent, RoundedCornerShape(8.dp))
                                    .clickable { controller.switchEngine(eng) }
                                    .padding(horizontal = 10.dp, vertical = 9.dp),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = eng.label,
                                        color = if (on) SakuraPink else Color.White,
                                        fontSize = 12.sp,
                                        fontWeight = if (on) FontWeight.Bold else FontWeight.Normal,
                                    )
                                    Text(eng.desc, color = SakuraTextSecondary, fontSize = 10.sp)
                                }
                                if (on) {
                                    Text("运行中", color = SakuraPink, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                                }
                            }
                        }
                    }
                }
            }

            PanelMode.SPEED -> {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    SPEED_OPTIONS.forEach { sp ->
                        val on = sp == controller.playbackSpeed
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(8.dp))
                                .background(if (on) SakuraPinkSoft else Color(0x22FFFFFF))
                                .border(1.dp, if (on) SakuraPink else Color.Transparent, RoundedCornerShape(8.dp))
                                .clickable { onPickSpeed(sp) }
                                .padding(vertical = 10.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                text = "${sp}x",
                                color = if (on) SakuraPink else Color.White,
                                fontSize = 12.sp,
                                fontWeight = if (on) FontWeight.Bold else FontWeight.Normal,
                            )
                        }
                    }
                }
            }

            PanelMode.SOURCES -> {
                LazyColumn(
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.heightIn(max = 300.dp),
                ) {
                    itemsIndexed(sources) { idx, src ->
                        val on = idx == currentSourceIdx
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .background(if (on) SakuraPinkSoft else Color(0x18FFFFFF))
                                .border(1.dp, if (on) SakuraPink else Color.Transparent, RoundedCornerShape(10.dp))
                                .clickable { onPickSource(idx) }
                                .padding(horizontal = 14.dp, vertical = 11.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column {
                                Text(
                                    text = "线路 ${idx + 1} · ${src.label}",
                                    color = if (on) SakuraPink else Color.White,
                                    fontSize = 13.sp,
                                    fontWeight = if (on) FontWeight.Bold else FontWeight.Normal,
                                )
                                Text(
                                    text = "清晰度 ${src.quality}P · 节点 ${src.tag}",
                                    color = SakuraTextSecondary,
                                    fontSize = 11.sp,
                                )
                            }
                            if (on) {
                                Text("当前", color = SakuraPink, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                            }
                        }
                    }
                }
            }

            PanelMode.EPISODES -> {
                LazyVerticalGrid(
                    columns = GridCells.Fixed(3),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    items(episodes, key = { it.episodeId }) { ep ->
                        val on = ep.episodeId == currentEpisodeId
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .background(if (on) SakuraPinkSoft else Color(0x22FFFFFF))
                                .border(1.dp, if (on) SakuraPink else Color.Transparent, RoundedCornerShape(6.dp))
                                .clickable { onPickEpisode(ep.episodeId) }
                                .padding(vertical = 8.dp, horizontal = 4.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                text = ep.name,
                                color = if (on) SakuraPink else Color.White,
                                fontSize = 11.sp,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }

            PanelMode.NONE -> Unit
        }
    }
}
