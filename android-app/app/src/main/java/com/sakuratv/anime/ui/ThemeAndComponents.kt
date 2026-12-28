package com.sakuratv.anime.ui

import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import com.sakuratv.anime.model.AnimeCard

val SakuraBg = Color(0xFF0E1016)
val SakuraSurface = Color(0xFF171A24)
val SakuraCardBg = Color(0xFF1E2230)
val SakuraPink = Color(0xFFFF5C8D)
val SakuraPinkSoft = Color(0x33FF5C8D)
val SakuraTextPrimary = Color(0xFFF3F4F8)
val SakuraTextSecondary = Color(0xFF9EA5B8)
val SakuraDivider = Color(0xFF282D3E)

private val SakuraColorScheme = darkColorScheme(
    primary = SakuraPink,
    onPrimary = Color.White,
    background = SakuraBg,
    onBackground = SakuraTextPrimary,
    surface = SakuraSurface,
    onSurface = SakuraTextPrimary,
    surfaceVariant = SakuraCardBg,
    onSurfaceVariant = SakuraTextSecondary,
    outline = SakuraDivider,
)

@Composable
fun SakuraTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = SakuraColorScheme,
        content = content,
    )
}

@Composable
fun AnimePosterCard(
    item: AnimeCard,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(10.dp))
            .clickable(onClick = onClick),
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(0.72f)
                .clip(RoundedCornerShape(10.dp))
                .background(SakuraCardBg),
        ) {
            AsyncImage(
                model = item.cover,
                contentDescription = item.title,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(44.dp)
                    .align(Alignment.BottomCenter)
                    .background(
                        Brush.verticalGradient(
                            colors = listOf(Color.Transparent, Color(0xCC000000)),
                        ),
                    ),
            )
            if (item.note.isNotBlank()) {
                Text(
                    text = item.note,
                    color = Color.White,
                    fontSize = 10.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(horizontal = 6.dp, vertical = 4.dp),
                )
            }
            if (item.categoryName.isNotBlank()) {
                Text(
                    text = item.categoryName,
                    color = Color.White,
                    fontSize = 9.sp,
                    fontWeight = FontWeight.Medium,
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .padding(5.dp)
                        .background(Color(0xB3101116), RoundedCornerShape(4.dp))
                        .padding(horizontal = 5.dp, vertical = 2.dp),
                )
            }
        }
        Spacer(modifier = Modifier.height(5.dp))
        Text(
            text = item.title,
            color = SakuraTextPrimary,
            fontSize = 12.sp,
            fontWeight = FontWeight.Medium,
            maxLines = 2,
            lineHeight = 16.sp,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

// =============================================================================
// 微光骨架屏 & 波浪呼吸动效（全站零转圈圈）
// =============================================================================

@Composable
fun rememberShimmerBrush(): Brush {
    val transition = rememberInfiniteTransition(label = "shimmer")
    val translate by transition.animateFloat(
        initialValue = -400f,
        targetValue = 1200f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1250, easing = LinearEasing),
            repeatMode = RepeatMode.Restart,
        ),
        label = "shimmerOffset",
    )
    return Brush.linearGradient(
        colors = listOf(
            Color(0xFF1A1E2B),
            Color(0xFF282E42),
            Color(0xFF1A1E2B),
        ),
        start = Offset(translate, 0f),
        end = Offset(translate + 360f, 260f),
    )
}

@Composable
private fun ShimmerBlock(
    brush: Brush,
    modifier: Modifier = Modifier,
    radius: Dp = 8.dp,
) {
    Box(
        modifier = modifier
            .clip(RoundedCornerShape(radius))
            .background(brush),
    )
}

/** 优雅的 5 柱樱花粉律动波浪（用于播放器缓冲 & 下拉刷新，彻底替代转圈） */
@Composable
fun SakuraPulseWave(
    modifier: Modifier = Modifier,
    barColor: Color = SakuraPink,
    barWidth: Dp = 3.5.dp,
    maxHeight: Dp = 20.dp,
) {
    val transition = rememberInfiniteTransition(label = "pulseWave")
    val heights = List(5) { idx ->
        transition.animateFloat(
            initialValue = 0.28f,
            targetValue = 1.0f,
            animationSpec = infiniteRepeatable(
                animation = tween(
                    durationMillis = 480,
                    delayMillis = idx * 90,
                    easing = FastOutSlowInEasing,
                ),
                repeatMode = RepeatMode.Reverse,
            ),
            label = "bar$idx",
        )
    }

    Row(
        modifier = modifier.height(maxHeight),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        heights.forEach { anim ->
            Box(
                modifier = Modifier
                    .width(barWidth)
                    .fillMaxHeight(anim.value)
                    .clip(RoundedCornerShape(50))
                    .background(barColor),
            )
        }
    }
}

/** 顶部流动樱花粉细光条（用于播放器顶部/底部轻提示） */
@Composable
fun SakuraFlowBar(modifier: Modifier = Modifier) {
    val transition = rememberInfiniteTransition(label = "flowBar")
    val x by transition.animateFloat(
        initialValue = -0.35f,
        targetValue = 1.35f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1050, easing = LinearEasing),
            repeatMode = RepeatMode.Restart,
        ),
        label = "flowX",
    )
    Box(
        modifier = modifier
            .fillMaxWidth()
            .height(2.dp)
            .background(Color(0x22FFFFFF)),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(
                    Brush.horizontalGradient(
                        colorStops = arrayOf(
                            (x - 0.25f).coerceIn(0f, 1f) to Color.Transparent,
                            x.coerceIn(0f, 1f) to SakuraPink,
                            (x + 0.25f).coerceIn(0f, 1f) to Color.Transparent,
                        ),
                    ),
                ),
        )
    }
}

/** 首页微光骨架屏 */
@Composable
fun HomeSkeleton() {
    val brush = rememberShimmerBrush()
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 14.dp, vertical = 6.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        // Banner 骨架
        ShimmerBlock(brush, Modifier.fillMaxWidth().height(166.dp), radius = 14.dp)

        // 分类胶囊骨架
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            repeat(4) {
                ShimmerBlock(brush, Modifier.width(74.dp).height(30.dp), radius = 15.dp)
            }
        }

        // 2 组横向推荐区骨架
        repeat(2) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    ShimmerBlock(brush, Modifier.width(86.dp).height(18.dp), radius = 5.dp)
                    ShimmerBlock(brush, Modifier.width(42.dp).height(14.dp), radius = 5.dp)
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    repeat(3) {
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            ShimmerBlock(brush, Modifier.fillMaxWidth().aspectRatio(0.72f), radius = 10.dp)
                            ShimmerBlock(brush, Modifier.fillMaxWidth(0.82f).height(12.dp), radius = 4.dp)
                        }
                    }
                }
            }
        }
    }
}

/** 3 列海报网格骨架屏（片库 / 今日更新 / 专题详情） */
@Composable
fun PosterGridSkeleton(rows: Int = 3) {
    val brush = rememberShimmerBrush()
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 14.dp, vertical = 6.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        repeat(rows) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                repeat(3) {
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        ShimmerBlock(brush, Modifier.fillMaxWidth().aspectRatio(0.72f), radius = 10.dp)
                        ShimmerBlock(brush, Modifier.fillMaxWidth(0.85f).height(12.dp), radius = 4.dp)
                    }
                }
            }
        }
    }
}

/** 横向图文卡片列表骨架屏（热榜 / 搜索） */
@Composable
fun ListCardSkeleton(count: Int = 5) {
    val brush = rememberShimmerBrush()
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 14.dp, vertical = 6.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        repeat(count) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(SakuraSurface)
                    .padding(10.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                ShimmerBlock(brush, Modifier.width(78.dp).height(108.dp), radius = 8.dp)
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    ShimmerBlock(brush, Modifier.fillMaxWidth(0.65f).height(16.dp), radius = 5.dp)
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        ShimmerBlock(brush, Modifier.width(56.dp).height(18.dp), radius = 4.dp)
                        ShimmerBlock(brush, Modifier.width(68.dp).height(18.dp), radius = 4.dp)
                    }
                    ShimmerBlock(brush, Modifier.fillMaxWidth(0.9f).height(12.dp), radius = 4.dp)
                    ShimmerBlock(brush, Modifier.fillMaxWidth(0.72f).height(12.dp), radius = 4.dp)
                }
            }
        }
    }
}

/** 文本卡片骨架屏（专题列表 / 资讯列表 / 资讯详情） */
@Composable
fun TextCardSkeleton(count: Int = 5) {
    val brush = rememberShimmerBrush()
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 14.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        repeat(count) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(SakuraSurface)
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                ShimmerBlock(brush, Modifier.fillMaxWidth(0.75f).height(16.dp), radius = 5.dp)
                ShimmerBlock(brush, Modifier.fillMaxWidth().height(12.dp), radius = 4.dp)
                ShimmerBlock(brush, Modifier.fillMaxWidth(0.6f).height(12.dp), radius = 4.dp)
            }
        }
    }
}

/** 番剧详情与选集网格骨架屏 */
@Composable
fun DetailSkeleton() {
    val brush = rememberShimmerBrush()
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        ShimmerBlock(brush, Modifier.fillMaxWidth(0.62f).height(22.dp), radius = 6.dp)
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            repeat(4) {
                ShimmerBlock(brush, Modifier.width(58.dp).height(20.dp), radius = 4.dp)
            }
        }
        ShimmerBlock(brush, Modifier.fillMaxWidth(0.42f).height(13.dp), radius = 4.dp)
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            ShimmerBlock(brush, Modifier.fillMaxWidth().height(12.dp), radius = 4.dp)
            ShimmerBlock(brush, Modifier.fillMaxWidth(0.92f).height(12.dp), radius = 4.dp)
            ShimmerBlock(brush, Modifier.fillMaxWidth(0.7f).height(12.dp), radius = 4.dp)
        }
        Spacer(modifier = Modifier.height(4.dp))
        ShimmerBlock(brush, Modifier.width(100.dp).height(18.dp), radius = 5.dp)
        repeat(2) {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                repeat(4) {
                    ShimmerBlock(brush, Modifier.weight(1f).height(36.dp), radius = 8.dp)
                }
            }
        }
    }
}

/** 无转圈圈的樱花风格下拉刷新容器（使用律动波浪胶囊代替系统转圈） */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SakuraPullToRefresh(
    isRefreshing: Boolean,
    onRefresh: () -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable BoxScope.() -> Unit,
) {
    val state = rememberPullToRefreshState()
    PullToRefreshBox(
        isRefreshing = isRefreshing,
        onRefresh = onRefresh,
        state = state,
        modifier = modifier,
        indicator = {
            val fraction = state.distanceFraction.coerceIn(0f, 1.2f)
            if (isRefreshing || fraction > 0.08f) {
                Row(
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .padding(top = (fraction * 22f).dp.coerceAtLeast(8.dp))
                        .clip(RoundedCornerShape(18.dp))
                        .background(Color(0xEE1A1E2B))
                        .padding(horizontal = 14.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (isRefreshing) {
                        SakuraPulseWave(barWidth = 3.dp, maxHeight = 14.dp)
                        Text("正在更新...", color = SakuraPink, fontSize = 11.sp, fontWeight = FontWeight.Medium)
                    } else {
                        Text(
                            text = if (fraction >= 1f) "松手立即刷新" else "下拉刷新",
                            color = if (fraction >= 1f) SakuraPink else SakuraTextSecondary,
                            fontSize = 11.sp,
                        )
                    }
                }
            }
        },
        content = content,
    )
}

@Composable
fun CenterError(message: String, onRetry: () -> Unit) {
    Box(
        modifier = Modifier
            .fillMaxSize()
            .padding(24.dp),
        contentAlignment = Alignment.Center,
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(
                text = message,
                color = SakuraTextSecondary,
                fontSize = 13.sp,
            )
            Spacer(modifier = Modifier.height(14.dp))
            Button(
                onClick = onRetry,
                colors = ButtonDefaults.buttonColors(containerColor = SakuraPink),
                shape = RoundedCornerShape(20.dp),
            ) {
                Text("重试", color = Color.White)
            }
        }
    }
}
