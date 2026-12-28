package com.sakuratv.anime.ui

import android.app.Activity
import android.content.pm.ActivityInfo
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.SwapVert
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.sakuratv.anime.model.*
import com.sakuratv.anime.network.YhdmtvRepository
import com.sakuratv.anime.player.SakuraPlayerController
import kotlinx.coroutines.launch

@Composable
fun PlayerDetailScreen(
    vodId: Int,
    categoryId: Int,
    initialEpisodeId: Int = 0,
    onBack: () -> Unit,
    onOpenAnime: (Int, Int) -> Unit,
) {
    val context = LocalContext.current
    val activity = context as? Activity
    val scope = rememberCoroutineScope()

    var detail by remember(vodId, categoryId) { mutableStateOf<AnimeDetail?>(null) }
    var detailLoading by remember(vodId, categoryId) { mutableStateOf(true) }
    var detailError by remember(vodId, categoryId) { mutableStateOf<String?>(null) }

    var selectedLineIdx by remember(vodId) { mutableIntStateOf(0) }
    var reverseOrder by remember(vodId) { mutableStateOf(false) }
    var descExpanded by remember(vodId) { mutableStateOf(false) }

    var currentEpisodeId by remember(vodId) { mutableIntStateOf(initialEpisodeId) }
    var playState by remember(vodId) { mutableStateOf<ResolvedEpisodePlay?>(null) }
    var playLoading by remember(vodId) { mutableStateOf(false) }
    var playStatusMsg by remember(vodId) { mutableStateOf("正在解析播放线路...") }
    var playFailedBanner by remember(vodId) { mutableStateOf<String?>(null) }
    var currentSourceIdx by remember(vodId) { mutableIntStateOf(0) }
    var isFullscreen by remember { mutableStateOf(false) }

    // 回调桥接，避免闭包捕获过期 state
    val playStateRef = rememberUpdatedState(playState)
    val currentSourceIdxRef = rememberUpdatedState(currentSourceIdx)
    lateinit var playerController: SakuraPlayerController
    var loadEpisodeAction: ((Int) -> Unit)? = null

    fun playSourceAt(resolved: ResolvedEpisodePlay, idx: Int, preservePosition: Boolean = false) {
        if (idx !in resolved.sources.indices) {
            playFailedBanner = "当前集数全部线路加载失败，请点击刷新重试"
            playStatusMsg = ""
            return
        }
        val src = resolved.sources[idx]
        currentSourceIdx = idx
        playFailedBanner = null
        playStatusMsg = "正在缓冲 ${resolved.episodeName} · 线路${idx + 1}"
        playerController.loadUrl(src.url, preservePosition = preservePosition)
    }

    playerController = remember(context, vodId) {
        SakuraPlayerController(
            context = context,
            onPlaybackReady = {
                playFailedBanner = null
                playStatusMsg = ""
            },
            onPlaybackEnded = {
                val nextId = playStateRef.value?.nextEpisodeId
                if (nextId != null && nextId > 0) {
                    loadEpisodeAction?.invoke(nextId)
                }
            },
            onPlaybackError = { errCode ->
                val p = playStateRef.value ?: return@SakuraPlayerController
                val nextIdx = currentSourceIdxRef.value + 1
                if (nextIdx < p.sources.size) {
                    playStatusMsg = "当前线路不可用，自动切至线路${nextIdx + 1}..."
                    playSourceAt(p, nextIdx, preservePosition = true)
                } else {
                    playFailedBanner = "全部 ${p.sources.size} 条线路加载失败 ($errCode)，请点刷新或切换引擎"
                    playStatusMsg = ""
                }
            },
        )
    }

    fun loadEpisode(epId: Int) {
        scope.launch {
            playLoading = true
            playFailedBanner = null
            currentEpisodeId = epId
            playStatusMsg = "正在解析播放源..."
            runCatching {
                YhdmtvRepository.resolvePlaySources(vodId, categoryId, epId)
            }.onSuccess { resolved ->
                playState = resolved
                currentEpisodeId = resolved.episodeId
                playLoading = false
                if (resolved.sources.isEmpty()) {
                    playFailedBanner = "该集暂无可用播放线路"
                    playStatusMsg = ""
                } else {
                    playSourceAt(resolved, 0, preservePosition = false)
                }
            }.onFailure { err ->
                playLoading = false
                playerController.clearBuffering()
                playFailedBanner = "解析失败: ${err.message}"
                playStatusMsg = ""
            }
        }
    }
    loadEpisodeAction = ::loadEpisode

    DisposableEffect(playerController) {
        onDispose {
            playerController.release()
            activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        }
    }

    LaunchedEffect(isFullscreen) {
        activity?.requestedOrientation = if (isFullscreen) {
            ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        } else {
            ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        }
    }

    BackHandler {
        if (isFullscreen) isFullscreen = false else onBack()
    }

    fun reloadAll() {
        scope.launch {
            detailLoading = true
            detailError = null
            runCatching {
                YhdmtvRepository.getDetail(vodId, categoryId)
            }.onSuccess { d ->
                detail = d
                detailLoading = false
            }.onFailure { e ->
                detailLoading = false
                detailError = e.message ?: "详情加载失败"
            }
        }
        loadEpisode(initialEpisodeId)
    }

    LaunchedEffect(vodId, categoryId) { reloadAll() }

    val activeLineEpisodes = remember(detail, selectedLineIdx) {
        val lines = detail?.playLines.orEmpty()
        if (lines.isEmpty()) emptyList()
        else lines[selectedLineIdx.coerceIn(0, lines.lastIndex)].episodes
    }

    val nextEpisodeId = remember(playState, activeLineEpisodes, currentEpisodeId) {
        playState?.nextEpisodeId ?: run {
            val idx = activeLineEpisodes.indexOfFirst { it.episodeId == currentEpisodeId }
            if (idx >= 0 && idx + 1 < activeLineEpisodes.size) activeLineEpisodes[idx + 1].episodeId else null
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(SakuraBg)
            .let { if (isFullscreen) it else it.statusBarsPadding() },
    ) {
        BiliStylePlayer(
            controller = playerController,
            title = detail?.title.orEmpty(),
            episodeName = playState?.episodeName.orEmpty(),
            statusText = playStatusMsg,
            isLoading = playLoading,
            isFullscreen = isFullscreen,
            episodes = activeLineEpisodes,
            currentEpisodeId = currentEpisodeId,
            sources = playState?.sources.orEmpty(),
            currentSourceIdx = currentSourceIdx,
            hasNextEpisode = nextEpisodeId != null && nextEpisodeId > 0,
            onToggleFullscreen = { isFullscreen = !isFullscreen },
            onBack = onBack,
            onSelectEpisode = { loadEpisode(it) },
            onNextEpisode = { nextEpisodeId?.let { loadEpisode(it) } },
            onSelectSource = { idx -> playState?.let { playSourceAt(it, idx, preservePosition = true) } },
            onReload = { loadEpisode(currentEpisodeId) },
            modifier = if (isFullscreen) {
                Modifier.fillMaxSize()
            } else {
                Modifier
                    .fillMaxWidth()
                    .aspectRatio(16f / 9f)
            },
        )

        if (isFullscreen) return@Column

        if (playFailedBanner != null) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(Color(0x33FF5C8D))
                    .padding(horizontal = 14.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = playFailedBanner.orEmpty(),
                    color = SakuraPink,
                    fontSize = 12.sp,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    text = "重试",
                    color = Color.White,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Bold,
                    modifier = Modifier
                        .clip(RoundedCornerShape(12.dp))
                        .background(SakuraPink)
                        .clickable { loadEpisode(currentEpisodeId) }
                        .padding(horizontal = 10.dp, vertical = 4.dp),
                )
            }
        }

        when {
            detailLoading -> DetailSkeleton()
            detailError != null -> CenterError(detailError ?: "加载失败", onRetry = ::reloadAll)
            detail != null -> {
                val d = detail!!
                LazyColumn(
                    modifier = Modifier
                        .fillMaxSize()
                        .navigationBarsPadding(),
                    contentPadding = PaddingValues(14.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    item {
                        Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                            Text(
                                text = d.title,
                                color = SakuraTextPrimary,
                                fontSize = 18.sp,
                                fontWeight = FontWeight.Bold,
                            )
                            val chips = listOfNotNull(
                                d.categoryName.takeIf { it.isNotBlank() },
                                d.year.takeIf { it.isNotBlank() },
                                d.region.takeIf { it.isNotBlank() },
                                d.statusNote.takeIf { it.isNotBlank() },
                                d.doubanScore.takeIf { it.isNotBlank() }?.let { "豆瓣 $it" },
                            )
                            Row(
                                modifier = Modifier.horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                chips.forEach { label ->
                                    Text(
                                        text = label,
                                        color = SakuraTextSecondary,
                                        fontSize = 11.sp,
                                        modifier = Modifier
                                            .background(SakuraCardBg, RoundedCornerShape(4.dp))
                                            .padding(horizontal = 7.dp, vertical = 3.dp),
                                    )
                                }
                            }
                            if (d.director.isNotBlank()) {
                                Text(
                                    text = "导演：${d.director}",
                                    color = SakuraTextSecondary,
                                    fontSize = 12.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            if (d.actors.isNotBlank()) {
                                Text(
                                    text = "主演：${d.actors}",
                                    color = SakuraTextSecondary,
                                    fontSize = 12.sp,
                                    maxLines = if (descExpanded) 6 else 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            if (d.description.isNotBlank()) {
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { descExpanded = !descExpanded },
                                ) {
                                    Text(
                                        text = d.description,
                                        color = SakuraTextSecondary,
                                        fontSize = 12.sp,
                                        lineHeight = 18.sp,
                                        maxLines = if (descExpanded) 20 else 3,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Text(
                                        text = if (descExpanded) "收起简介" else "展开全部",
                                        color = SakuraPink,
                                        fontSize = 11.sp,
                                        modifier = Modifier.padding(top = 3.dp),
                                    )
                                }
                            }
                        }
                    }

                    if (d.playLines.isNotEmpty()) {
                        val safeLineIdx = selectedLineIdx.coerceIn(0, d.playLines.lastIndex)
                        val activeLine = d.playLines[safeLineIdx]
                        val eps = if (reverseOrder) activeLine.episodes.reversed() else activeLine.episodes

                        item {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                if (d.playLines.size == 1) {
                                    Text(
                                        text = "选集 · 共 ${activeLine.episodes.size} 集",
                                        color = SakuraTextPrimary,
                                        fontSize = 15.sp,
                                        fontWeight = FontWeight.Bold,
                                    )
                                } else {
                                    Row(
                                        modifier = Modifier
                                            .weight(1f)
                                            .horizontalScroll(rememberScrollState()),
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        d.playLines.forEachIndexed { idx, line ->
                                            val on = idx == safeLineIdx
                                            Text(
                                                text = "${line.lineName} (${line.episodes.size})",
                                                color = if (on) SakuraPink else SakuraTextSecondary,
                                                fontSize = 13.sp,
                                                fontWeight = if (on) FontWeight.Bold else FontWeight.Normal,
                                                modifier = Modifier
                                                    .clip(RoundedCornerShape(6.dp))
                                                    .background(if (on) SakuraPinkSoft else SakuraCardBg)
                                                    .clickable { selectedLineIdx = idx }
                                                    .padding(horizontal = 10.dp, vertical = 6.dp),
                                            )
                                        }
                                    }
                                }
                                TextButton(onClick = { reverseOrder = !reverseOrder }) {
                                    Icon(
                                        imageVector = Icons.Default.SwapVert,
                                        contentDescription = "排序",
                                        tint = SakuraTextSecondary,
                                        modifier = Modifier.size(16.dp),
                                    )
                                    Spacer(modifier = Modifier.width(3.dp))
                                    Text(
                                        text = if (reverseOrder) "倒序" else "正序",
                                        color = SakuraTextSecondary,
                                        fontSize = 12.sp,
                                    )
                                }
                            }
                        }

                        val rows = eps.chunked(4)
                        items(rows) { rowItems ->
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                rowItems.forEach { ep ->
                                    val isPlaying = ep.episodeId == currentEpisodeId
                                    Box(
                                        modifier = Modifier
                                            .weight(1f)
                                            .clip(RoundedCornerShape(8.dp))
                                            .background(if (isPlaying) SakuraPinkSoft else SakuraCardBg)
                                            .border(
                                                width = 1.dp,
                                                color = if (isPlaying) SakuraPink else Color.Transparent,
                                                shape = RoundedCornerShape(8.dp),
                                            )
                                            .clickable { loadEpisode(ep.episodeId) }
                                            .padding(vertical = 9.dp, horizontal = 4.dp),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Text(
                                            text = ep.name,
                                            color = if (isPlaying) SakuraPink else SakuraTextPrimary,
                                            fontSize = 12.sp,
                                            fontWeight = if (isPlaying) FontWeight.Bold else FontWeight.Normal,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                }
                                repeat(4 - rowItems.size) {
                                    Spacer(modifier = Modifier.weight(1f))
                                }
                            }
                        }
                    }

                    if (d.related.isNotEmpty()) {
                        item {
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                Text(
                                    text = "相关推荐",
                                    color = SakuraTextPrimary,
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.Bold,
                                )
                                LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                    items(d.related, key = { "${it.id}_${it.categoryId}" }) { rel ->
                                        AnimePosterCard(
                                            item = rel,
                                            onClick = { onOpenAnime(rel.id, rel.categoryId) },
                                            modifier = Modifier.width(108.dp),
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
