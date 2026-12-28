package com.sakuratv.anime.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.viewmodel.compose.viewModel
import coil.compose.AsyncImage
import com.sakuratv.anime.model.*
import com.sakuratv.anime.network.YhdmtvRepository
import kotlinx.coroutines.launch

sealed class ScreenRoute {
    data object Main : ScreenRoute()
    data object Search : ScreenRoute()
    data class PlayerDetail(val vodId: Int, val categoryId: Int, val episodeId: Int = 0) : ScreenRoute()
    data class TopicDetailPage(val topicId: Int) : ScreenRoute()
    data class NewsDetailPage(val newsId: Int) : ScreenRoute()
}

@Composable
fun SakuraAppRoot(vm: SakuraViewModel = viewModel()) {
    val backStack = remember { mutableStateListOf<ScreenRoute>(ScreenRoute.Main) }

    fun push(route: ScreenRoute) {
        backStack.add(route)
    }

    fun pop() {
        if (backStack.size > 1) backStack.removeAt(backStack.lastIndex)
    }

    val current = backStack.last()
    BackHandler(enabled = backStack.size > 1) { pop() }

    when (current) {
        is ScreenRoute.Main -> MainTabShell(
            vm = vm,
            onJumpCategory = { catId ->
                vm.selectLibraryFilter(catId, 0)
                vm.mainTab = 1
            },
            onOpenSearch = { push(ScreenRoute.Search) },
            onOpenAnime = { vid, cid -> push(ScreenRoute.PlayerDetail(vid, cid, 0)) },
            onOpenTopic = { tid -> push(ScreenRoute.TopicDetailPage(tid)) },
            onOpenNews = { nid -> push(ScreenRoute.NewsDetailPage(nid)) },
        )

        is ScreenRoute.Search -> SearchScreen(
            vm = vm,
            onBack = ::pop,
            onOpenAnime = { vid, cid -> push(ScreenRoute.PlayerDetail(vid, cid, 0)) },
        )

        is ScreenRoute.PlayerDetail -> key(current.vodId, current.categoryId, current.episodeId) {
            PlayerDetailScreen(
                vodId = current.vodId,
                categoryId = current.categoryId,
                initialEpisodeId = current.episodeId,
                onBack = ::pop,
                onOpenAnime = { vid, cid -> push(ScreenRoute.PlayerDetail(vid, cid, 0)) },
            )
        }

        is ScreenRoute.TopicDetailPage -> TopicDetailScreen(
            topicId = current.topicId,
            onBack = ::pop,
            onOpenAnime = { vid, cid -> push(ScreenRoute.PlayerDetail(vid, cid, 0)) },
        )

        is ScreenRoute.NewsDetailPage -> NewsDetailScreen(
            newsId = current.newsId,
            onBack = ::pop,
            onOpenAnime = { vid, cid -> push(ScreenRoute.PlayerDetail(vid, cid, 0)) },
        )
    }
}

@Composable
private fun MainTabShell(
    vm: SakuraViewModel,
    onJumpCategory: (Int) -> Unit,
    onOpenSearch: () -> Unit,
    onOpenAnime: (Int, Int) -> Unit,
    onOpenTopic: (Int) -> Unit,
    onOpenNews: (Int) -> Unit,
) {
    Scaffold(
        containerColor = SakuraBg,
        bottomBar = {
            NavigationBar(containerColor = SakuraSurface, tonalElevation = 0.dp) {
                val tabs = listOf(
                    Triple("首页", Icons.Default.Home, 0),
                    Triple("片库", Icons.Default.GridView, 1),
                    Triple("热榜", Icons.Default.Whatshot, 2),
                    Triple("发现", Icons.Default.Explore, 3),
                )
                tabs.forEach { (label, icon, idx) ->
                    NavigationBarItem(
                        selected = vm.mainTab == idx,
                        onClick = { vm.mainTab = idx },
                        icon = { Icon(icon, contentDescription = label) },
                        label = { Text(label, fontSize = 11.sp) },
                        colors = NavigationBarItemDefaults.colors(
                            selectedIconColor = SakuraPink,
                            selectedTextColor = SakuraPink,
                            unselectedIconColor = SakuraTextSecondary,
                            unselectedTextColor = SakuraTextSecondary,
                            indicatorColor = SakuraPinkSoft,
                        ),
                    )
                }
            }
        },
    ) { innerPadding ->
        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
                .statusBarsPadding(),
        ) {
            when (vm.mainTab) {
                0 -> HomeTabScreen(
                    vm = vm,
                    onOpenSearch = onOpenSearch,
                    onOpenAnime = onOpenAnime,
                    onJumpCategory = onJumpCategory,
                    onJumpDiscover = { vm.mainTab = 3 },
                )
                1 -> LibraryTabScreen(
                    vm = vm,
                    onOpenSearch = onOpenSearch,
                    onOpenAnime = onOpenAnime,
                )
                2 -> RankTabScreen(
                    vm = vm,
                    onOpenAnime = onOpenAnime,
                )
                3 -> DiscoverTabScreen(
                    vm = vm,
                    onOpenAnime = onOpenAnime,
                    onOpenTopic = onOpenTopic,
                    onOpenNews = onOpenNews,
                )
            }
        }
    }
}

// =============================================================================
// Tab 1: 首页（常驻缓存 + 滚动位置保留 + 下拉刷新）
// =============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun HomeTabScreen(
    vm: SakuraViewModel,
    onOpenSearch: () -> Unit,
    onOpenAnime: (Int, Int) -> Unit,
    onJumpCategory: (Int) -> Unit,
    onJumpDiscover: () -> Unit,
) {
    LaunchedEffect(Unit) { vm.ensureHomeLoaded(false) }

    Column(modifier = Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(
                text = "樱花TV",
                color = SakuraPink,
                fontSize = 20.sp,
                fontWeight = FontWeight.ExtraBold,
            )
            Row(
                modifier = Modifier
                    .weight(1f)
                    .height(36.dp)
                    .clip(RoundedCornerShape(18.dp))
                    .background(SakuraCardBg)
                    .clickable(onClick = onOpenSearch)
                    .padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(
                    imageVector = Icons.Default.Search,
                    contentDescription = "搜索",
                    tint = SakuraTextSecondary,
                    modifier = Modifier.size(18.dp),
                )
                Spacer(modifier = Modifier.width(6.dp))
                Text(
                    text = "搜索番剧、国漫、剧场版...",
                    color = SakuraTextSecondary,
                    fontSize = 13.sp,
                )
            }
        }

        val data = vm.homeData
        when {
            data == null && vm.homeLoading -> HomeSkeleton()
            data == null && vm.homeError != null -> CenterError(vm.homeError ?: "加载失败") { vm.ensureHomeLoaded(true) }
            data != null -> {
                SakuraPullToRefresh(
                    isRefreshing = vm.homeRefreshing,
                    onRefresh = { vm.ensureHomeLoaded(true) },
                    modifier = Modifier.fillMaxSize(),
                ) {
                    LazyColumn(
                        state = vm.homeListState,
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(bottom = 18.dp),
                        verticalArrangement = Arrangement.spacedBy(16.dp),
                    ) {
                        if (data.banners.isNotEmpty()) {
                            item {
                                LazyRow(
                                    contentPadding = PaddingValues(horizontal = 14.dp),
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    items(data.banners.take(8), key = { "${it.id}_${it.categoryId}" }) { b ->
                                        Box(
                                            modifier = Modifier
                                                .width(308.dp)
                                                .height(166.dp)
                                                .clip(RoundedCornerShape(14.dp))
                                                .background(SakuraCardBg)
                                                .clickable { onOpenAnime(b.id, b.categoryId) },
                                        ) {
                                            AsyncImage(
                                                model = b.imageUrl,
                                                contentDescription = b.title,
                                                contentScale = ContentScale.Crop,
                                                modifier = Modifier.fillMaxSize(),
                                            )
                                            Box(
                                                modifier = Modifier
                                                    .fillMaxSize()
                                                    .background(
                                                        Brush.verticalGradient(
                                                            colors = listOf(Color(0x22000000), Color(0xDD0D0E14)),
                                                        ),
                                                    ),
                                            )
                                            Column(
                                                modifier = Modifier
                                                    .align(Alignment.BottomStart)
                                                    .padding(12.dp),
                                            ) {
                                                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                                    Text(
                                                        text = b.categoryName,
                                                        color = Color.White,
                                                        fontSize = 10.sp,
                                                        modifier = Modifier
                                                            .background(SakuraPink, RoundedCornerShape(4.dp))
                                                            .padding(horizontal = 6.dp, vertical = 2.dp),
                                                    )
                                                    if (b.note.isNotBlank()) {
                                                        Text(
                                                            text = b.note,
                                                            color = Color.White,
                                                            fontSize = 10.sp,
                                                            modifier = Modifier
                                                                .background(Color(0x99000000), RoundedCornerShape(4.dp))
                                                                .padding(horizontal = 6.dp, vertical = 2.dp),
                                                        )
                                                    }
                                                }
                                                Spacer(modifier = Modifier.height(5.dp))
                                                Text(
                                                    text = b.title,
                                                    color = Color.White,
                                                    fontSize = 15.sp,
                                                    fontWeight = FontWeight.Bold,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                                if (b.desc.isNotBlank()) {
                                                    Text(
                                                        text = b.desc,
                                                        color = Color(0xFFD0D4E0),
                                                        fontSize = 11.sp,
                                                        maxLines = 1,
                                                        overflow = TextOverflow.Ellipsis,
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        item {
                            LazyRow(
                                contentPadding = PaddingValues(horizontal = 14.dp),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                item {
                                    AssistChip(
                                        onClick = onJumpDiscover,
                                        label = { Text("今日更新", color = SakuraPink, fontSize = 12.sp) },
                                        colors = AssistChipDefaults.assistChipColors(containerColor = SakuraPinkSoft),
                                        border = null,
                                    )
                                }
                                items(SiteConstants.CATEGORIES) { cat ->
                                    AssistChip(
                                        onClick = { onJumpCategory(cat.id) },
                                        label = { Text(cat.name, color = SakuraTextPrimary, fontSize = 12.sp) },
                                        colors = AssistChipDefaults.assistChipColors(containerColor = SakuraCardBg),
                                        border = null,
                                    )
                                }
                            }
                        }

                        items(data.sections, key = { it.title }) { sec ->
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 14.dp),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Text(
                                        text = sec.title,
                                        color = SakuraTextPrimary,
                                        fontSize = 16.sp,
                                        fontWeight = FontWeight.Bold,
                                    )
                                    if (sec.categoryId != null) {
                                        Text(
                                            text = "更多 >",
                                            color = SakuraTextSecondary,
                                            fontSize = 12.sp,
                                            modifier = Modifier.clickable { onJumpCategory(sec.categoryId) },
                                        )
                                    }
                                }
                                LazyRow(
                                    contentPadding = PaddingValues(horizontal = 14.dp),
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    items(sec.items.take(15), key = { "${sec.title}_${it.id}_${it.categoryId}" }) { item ->
                                        AnimePosterCard(
                                            item = item,
                                            onClick = { onOpenAnime(item.id, item.categoryId) },
                                            modifier = Modifier.width(110.dp),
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

// =============================================================================
// Tab 2: 片库筛选（按分类+年份常驻缓存 + 下拉刷新 + 保留翻页进度）
// =============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun LibraryTabScreen(
    vm: SakuraViewModel,
    onOpenSearch: () -> Unit,
    onOpenAnime: (Int, Int) -> Unit,
) {
    LaunchedEffect(vm.selectedCategory, vm.selectedYear) {
        vm.ensureLibraryLoaded(false)
    }

    val slice = vm.currentLibrarySlice()

    Column(modifier = Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 10.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("全部片库", color = SakuraTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold)
            IconButton(onClick = onOpenSearch, modifier = Modifier.size(32.dp)) {
                Icon(Icons.Default.Search, contentDescription = "搜索", tint = SakuraTextPrimary)
            }
        }

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = 14.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            SiteConstants.CATEGORIES.forEach { cat ->
                val on = cat.id == vm.selectedCategory
                Text(
                    text = cat.name,
                    color = if (on) Color.White else SakuraTextSecondary,
                    fontSize = 12.sp,
                    fontWeight = if (on) FontWeight.Bold else FontWeight.Normal,
                    modifier = Modifier
                        .clip(RoundedCornerShape(16.dp))
                        .background(if (on) SakuraPink else SakuraCardBg)
                        .clickable { vm.selectLibraryFilter(cat.id, vm.selectedYear) }
                        .padding(horizontal = 12.dp, vertical = 6.dp),
                )
            }
        }

        Spacer(modifier = Modifier.height(8.dp))

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = 14.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            SiteConstants.YEARS.forEach { y ->
                val on = y.id == vm.selectedYear
                Text(
                    text = y.name,
                    color = if (on) SakuraPink else SakuraTextSecondary,
                    fontSize = 12.sp,
                    modifier = Modifier
                        .clip(RoundedCornerShape(14.dp))
                        .background(if (on) SakuraPinkSoft else SakuraSurface)
                        .clickable { vm.selectLibraryFilter(vm.selectedCategory, y.id) }
                        .padding(horizontal = 10.dp, vertical = 5.dp),
                )
            }
        }

        Spacer(modifier = Modifier.height(10.dp))

        when {
            slice == null && vm.libraryLoading -> PosterGridSkeleton()
            slice == null && vm.libraryError != null -> CenterError(vm.libraryError ?: "加载失败") { vm.ensureLibraryLoaded(true) }
            slice != null -> {
                val rows = slice.items.chunked(3)
                SakuraPullToRefresh(
                    isRefreshing = vm.libraryRefreshing,
                    onRefresh = { vm.ensureLibraryLoaded(true) },
                    modifier = Modifier.fillMaxSize(),
                ) {
                    LazyColumn(
                        state = vm.libraryListState,
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(horizontal = 14.dp, vertical = 6.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        items(rows) { row ->
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                row.forEach { item ->
                                    AnimePosterCard(
                                        item = item,
                                        onClick = { onOpenAnime(item.id, item.categoryId) },
                                        modifier = Modifier.weight(1f),
                                    )
                                }
                                repeat(3 - row.size) { Spacer(modifier = Modifier.weight(1f)) }
                            }
                        }
                        if (slice.page < slice.totalPages) {
                            item {
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(vertical = 12.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Button(
                                        onClick = { vm.loadMoreLibrary() },
                                        colors = ButtonDefaults.buttonColors(containerColor = SakuraCardBg),
                                        shape = RoundedCornerShape(20.dp),
                                    ) {
                                        Text(
                                            text = if (vm.libraryLoadingMore) "正在加载..." else "加载下一页 (${slice.page} / ${slice.totalPages})",
                                            color = SakuraPink,
                                            fontSize = 13.sp,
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

// =============================================================================
// Tab 3: 热榜
// =============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun RankTabScreen(
    vm: SakuraViewModel,
    onOpenAnime: (Int, Int) -> Unit,
) {
    LaunchedEffect(Unit) { vm.ensureRankLoaded(false) }

    Column(modifier = Modifier.fillMaxSize()) {
        Text(
            text = "动漫热榜",
            color = SakuraTextPrimary,
            fontSize = 18.sp,
            fontWeight = FontWeight.Bold,
            modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
        )
        when {
            vm.rankItems.isEmpty() && vm.rankLoading -> ListCardSkeleton()
            vm.rankItems.isEmpty() && vm.rankError != null -> CenterError(vm.rankError ?: "加载失败") { vm.ensureRankLoaded(true) }
            else -> SakuraPullToRefresh(
                isRefreshing = vm.rankRefreshing,
                onRefresh = { vm.ensureRankLoaded(true) },
                modifier = Modifier.fillMaxSize(),
            ) {
                LazyColumn(
                    state = vm.rankListState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 4.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    items(vm.rankItems, key = { "${it.rank}_${it.id}" }) { r ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(SakuraSurface)
                                .clickable { onOpenAnime(r.id, r.categoryId) }
                                .padding(10.dp),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .width(78.dp)
                                    .height(108.dp)
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(SakuraCardBg),
                            ) {
                                AsyncImage(
                                    model = r.cover,
                                    contentDescription = r.title,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize(),
                                )
                                val badgeColor = when (r.rank) {
                                    1 -> Color(0xFFFF4D4F)
                                    2 -> Color(0xFFFF8F1F)
                                    3 -> Color(0xFFE6B800)
                                    else -> Color(0xCC222636)
                                }
                                Text(
                                    text = "TOP ${r.rank}",
                                    color = Color.White,
                                    fontSize = 10.sp,
                                    fontWeight = FontWeight.Bold,
                                    modifier = Modifier
                                        .align(Alignment.TopStart)
                                        .background(badgeColor, RoundedCornerShape(bottomEnd = 6.dp))
                                        .padding(horizontal = 6.dp, vertical = 2.dp),
                                )
                            }
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                Text(
                                    text = r.title,
                                    color = SakuraTextPrimary,
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.Bold,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    if (r.categoryName.isNotBlank()) {
                                        Text(
                                            text = r.categoryName,
                                            color = SakuraPink,
                                            fontSize = 11.sp,
                                            modifier = Modifier
                                                .background(SakuraPinkSoft, RoundedCornerShape(4.dp))
                                                .padding(horizontal = 6.dp, vertical = 2.dp),
                                        )
                                    }
                                    if (r.note.isNotBlank()) {
                                        Text(
                                            text = r.note,
                                            color = SakuraTextSecondary,
                                            fontSize = 11.sp,
                                            modifier = Modifier
                                                .background(SakuraCardBg, RoundedCornerShape(4.dp))
                                                .padding(horizontal = 6.dp, vertical = 2.dp),
                                        )
                                    }
                                }
                                if (r.heatReason.isNotBlank()) {
                                    Text(
                                        text = r.heatReason,
                                        color = Color(0xFFFFB86C),
                                        fontSize = 12.sp,
                                        fontWeight = FontWeight.Medium,
                                    )
                                }
                                if (r.metaSummary.isNotBlank()) {
                                    Text(
                                        text = r.metaSummary,
                                        color = SakuraTextSecondary,
                                        fontSize = 11.sp,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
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

// =============================================================================
// Tab 4: 发现（今日更新 / 专题合集 / 动漫资讯，全部常驻缓存 + 下拉刷新）
// =============================================================================

@Composable
private fun DiscoverTabScreen(
    vm: SakuraViewModel,
    onOpenAnime: (Int, Int) -> Unit,
    onOpenTopic: (Int) -> Unit,
    onOpenNews: (Int) -> Unit,
) {
    val subTitles = listOf("今日更新", "系列专题", "动漫资讯")

    Column(modifier = Modifier.fillMaxSize()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            subTitles.forEachIndexed { idx, label ->
                val on = idx == vm.discoverSubTab
                Text(
                    text = label,
                    color = if (on) Color.White else SakuraTextSecondary,
                    fontSize = 14.sp,
                    fontWeight = if (on) FontWeight.Bold else FontWeight.Normal,
                    modifier = Modifier
                        .clip(RoundedCornerShape(18.dp))
                        .background(if (on) SakuraPink else SakuraCardBg)
                        .clickable { vm.discoverSubTab = idx }
                        .padding(horizontal = 14.dp, vertical = 7.dp),
                )
            }
        }

        when (vm.discoverSubTab) {
            0 -> TodayUpdateSubTab(vm, onOpenAnime)
            1 -> TopicListSubTab(vm, onOpenTopic)
            2 -> NewsListSubTab(vm, onOpenNews)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TodayUpdateSubTab(vm: SakuraViewModel, onOpenAnime: (Int, Int) -> Unit) {
    LaunchedEffect(Unit) { vm.ensureTodayLoaded(false) }

    when {
        vm.todayItems.isEmpty() && vm.todayLoading -> PosterGridSkeleton()
        vm.todayItems.isEmpty() && vm.todayError != null -> CenterError(vm.todayError ?: "加载失败") { vm.ensureTodayLoaded(true) }
        else -> {
            val rows = vm.todayItems.chunked(3)
            SakuraPullToRefresh(
                isRefreshing = vm.todayRefreshing,
                onRefresh = { vm.ensureTodayLoaded(true) },
                modifier = Modifier.fillMaxSize(),
            ) {
                LazyColumn(
                    state = vm.todayListState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(horizontal = 14.dp, vertical = 6.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    items(rows) { row ->
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            row.forEach { item ->
                                AnimePosterCard(item, { onOpenAnime(item.id, item.categoryId) }, Modifier.weight(1f))
                            }
                            repeat(3 - row.size) { Spacer(modifier = Modifier.weight(1f)) }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun TopicListSubTab(vm: SakuraViewModel, onOpenTopic: (Int) -> Unit) {
    LaunchedEffect(Unit) { vm.ensureTopicsLoaded(false) }

    when {
        vm.topicItems.isEmpty() && vm.topicLoading -> TextCardSkeleton()
        vm.topicItems.isEmpty() && vm.topicError != null -> CenterError(vm.topicError ?: "加载失败") { vm.ensureTopicsLoaded(true) }
        else -> SakuraPullToRefresh(
            isRefreshing = vm.topicRefreshing,
            onRefresh = { vm.ensureTopicsLoaded(true) },
            modifier = Modifier.fillMaxSize(),
        ) {
            LazyColumn(
                state = vm.topicListState,
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(horizontal = 14.dp, vertical = 6.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                items(vm.topicItems, key = { it.id }) { t ->
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(SakuraSurface)
                            .clickable { onOpenTopic(t.id) }
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                text = t.title,
                                color = SakuraTextPrimary,
                                fontSize = 15.sp,
                                fontWeight = FontWeight.Bold,
                                modifier = Modifier.weight(1f),
                            )
                            if (t.workCount != null) {
                                Text(
                                    text = "${t.workCount} 部作品",
                                    color = SakuraPink,
                                    fontSize = 11.sp,
                                    modifier = Modifier
                                        .background(SakuraPinkSoft, RoundedCornerShape(10.dp))
                                        .padding(horizontal = 8.dp, vertical = 3.dp),
                                )
                            }
                        }
                        if (t.description.isNotBlank()) {
                            Text(
                                text = t.description,
                                color = SakuraTextSecondary,
                                fontSize = 12.sp,
                                lineHeight = 18.sp,
                                maxLines = 3,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun NewsListSubTab(vm: SakuraViewModel, onOpenNews: (Int) -> Unit) {
    LaunchedEffect(Unit) { vm.ensureNewsLoaded(false) }

    when {
        vm.newsItems.isEmpty() && vm.newsLoading -> TextCardSkeleton()
        vm.newsItems.isEmpty() && vm.newsError != null -> CenterError(vm.newsError ?: "加载失败") { vm.ensureNewsLoaded(true) }
        else -> SakuraPullToRefresh(
            isRefreshing = vm.newsRefreshing,
            onRefresh = { vm.ensureNewsLoaded(true) },
            modifier = Modifier.fillMaxSize(),
        ) {
            LazyColumn(
                state = vm.newsListState,
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(horizontal = 14.dp, vertical = 6.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                items(vm.newsItems, key = { it.id }) { n ->
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(SakuraSurface)
                            .clickable { onOpenNews(n.id) }
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = n.title,
                            color = SakuraTextPrimary,
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            lineHeight = 20.sp,
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            if (n.publishedAt.isNotBlank()) {
                                Text(n.publishedAt, color = SakuraTextSecondary, fontSize = 11.sp)
                            }
                            if (n.views != null) {
                                Text("${n.views} 阅读", color = SakuraTextSecondary, fontSize = 11.sp)
                            }
                        }
                    }
                }
            }
        }
    }
}

// =============================================================================
// 独立页面：搜索页（点进番剧看完返回，搜索关键词、结果与滚动位置完整保留）
// =============================================================================

@Composable
private fun SearchScreen(
    vm: SakuraViewModel,
    onBack: () -> Unit,
    onOpenAnime: (Int, Int) -> Unit,
) {
    val hotKeywords = vm.homeData?.hotKeywords.orEmpty()

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(SakuraBg)
            .statusBarsPadding()
            .navigationBarsPadding(),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 8.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            IconButton(onClick = onBack) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回", tint = SakuraTextPrimary)
            }
            OutlinedTextField(
                value = vm.searchQuery,
                onValueChange = { vm.searchQuery = it },
                placeholder = { Text("输入番剧名称（如 凡人修仙传 / 鬼灭）", fontSize = 13.sp, color = SakuraTextSecondary) },
                singleLine = true,
                trailingIcon = {
                    if (vm.searchQuery.isNotEmpty()) {
                        IconButton(onClick = { vm.clearSearch() }) {
                            Icon(Icons.Default.Close, contentDescription = "清空", tint = SakuraTextSecondary, modifier = Modifier.size(18.dp))
                        }
                    }
                },
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = { vm.doSearch(vm.searchQuery) }),
                colors = OutlinedTextFieldDefaults.colors(
                    focusedBorderColor = SakuraPink,
                    unfocusedBorderColor = SakuraDivider,
                    focusedTextColor = SakuraTextPrimary,
                    unfocusedTextColor = SakuraTextPrimary,
                    focusedContainerColor = SakuraSurface,
                    unfocusedContainerColor = SakuraSurface,
                ),
                shape = RoundedCornerShape(22.dp),
                modifier = Modifier.weight(1f),
            )
            TextButton(onClick = { vm.doSearch(vm.searchQuery) }) {
                Text("搜索", color = SakuraPink, fontWeight = FontWeight.Bold)
            }
        }

        val res = vm.searchResult
        when {
            res == null && !vm.searchLoading -> {
                val kws = hotKeywords.ifEmpty {
                    listOf("凡人修仙传", "吞噬星空", "斗破苍穹", "完美世界", "海贼王", "名侦探柯南", "鬼灭之刃", "仙逆")
                }
                Column(modifier = Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("大家都在搜", color = SakuraTextPrimary, fontSize = 14.sp, fontWeight = FontWeight.Bold)
                    kws.chunked(3).forEach { row ->
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            row.forEach { kw ->
                                Text(
                                    text = kw,
                                    color = SakuraTextPrimary,
                                    fontSize = 12.sp,
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(16.dp))
                                        .background(SakuraCardBg)
                                        .clickable { vm.doSearch(kw) }
                                        .padding(horizontal = 12.dp, vertical = 7.dp),
                                )
                            }
                        }
                    }
                }
            }
            vm.searchLoading -> ListCardSkeleton(4)
            vm.searchError != null -> CenterError(vm.searchError ?: "搜索失败") { vm.doSearch(vm.searchQuery) }
            res != null -> {
                Text(
                    text = "共找到 ${res.total} 部作品${res.elapsedMs?.let { " · 耗时 ${it}ms" }.orEmpty()}",
                    color = SakuraTextSecondary,
                    fontSize = 12.sp,
                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 4.dp),
                )
                LazyColumn(
                    state = vm.searchListState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(14.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    items(vm.searchItems, key = { "${it.id}_${it.categoryId}" }) { item ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(SakuraSurface)
                                .clickable { onOpenAnime(item.id, item.categoryId) }
                                .padding(10.dp),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            AsyncImage(
                                model = item.cover,
                                contentDescription = item.title,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier
                                    .width(80.dp)
                                    .height(112.dp)
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(SakuraCardBg),
                            )
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                Text(
                                    text = item.title,
                                    color = SakuraTextPrimary,
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.Bold,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = listOf(item.categoryName, item.year, item.region, item.note)
                                        .filter { it.isNotBlank() }
                                        .joinToString(" · "),
                                    color = SakuraPink,
                                    fontSize = 11.sp,
                                )
                                if (item.intro.isNotBlank()) {
                                    Text(
                                        text = item.intro,
                                        color = SakuraTextSecondary,
                                        fontSize = 12.sp,
                                        lineHeight = 17.sp,
                                        maxLines = 3,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                        }
                    }
                    if (res.page < res.totalPages) {
                        item {
                            Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                                TextButton(onClick = { vm.doSearch(vm.searchQuery, res.page + 1, append = true) }) {
                                    Text("加载更多 (${res.page}/${res.totalPages})", color = SakuraPink)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// =============================================================================
// 独立页面：专题详情 & 资讯详情（带 Repository 10 分钟 TTL 缓存）
// =============================================================================

@Composable
private fun TopicDetailScreen(
    topicId: Int,
    onBack: () -> Unit,
    onOpenAnime: (Int, Int) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var detail by remember(topicId) { mutableStateOf<TopicDetail?>(null) }
    var loading by remember(topicId) { mutableStateOf(true) }
    var error by remember(topicId) { mutableStateOf<String?>(null) }

    fun load(force: Boolean = false) {
        scope.launch {
            if (detail == null) loading = true
            error = null
            runCatching { YhdmtvRepository.getTopicDetail(topicId, 1, forceRefresh = force) }
                .onSuccess { detail = it; loading = false }
                .onFailure { error = it.message; loading = false }
        }
    }

    LaunchedEffect(topicId) { load(false) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(SakuraBg)
            .statusBarsPadding()
            .navigationBarsPadding(),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 6.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onBack) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回", tint = SakuraTextPrimary)
            }
            Text(
                text = detail?.title ?: "专题合集",
                color = SakuraTextPrimary,
                fontSize = 16.sp,
                fontWeight = FontWeight.Bold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        when {
            loading -> PosterGridSkeleton()
            error != null -> CenterError(error ?: "加载失败") { load(true) }
            detail != null -> {
                val d = detail!!
                val rows = d.items.chunked(3)
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(14.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    if (d.description.isNotBlank()) {
                        item {
                            Text(d.description, color = SakuraTextSecondary, fontSize = 12.sp, lineHeight = 18.sp)
                        }
                    }
                    items(rows) { row ->
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            row.forEach { item ->
                                AnimePosterCard(item, { onOpenAnime(item.id, item.categoryId) }, Modifier.weight(1f))
                            }
                            repeat(3 - row.size) { Spacer(modifier = Modifier.weight(1f)) }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun NewsDetailScreen(
    newsId: Int,
    onBack: () -> Unit,
    onOpenAnime: (Int, Int) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var detail by remember(newsId) { mutableStateOf<NewsDetail?>(null) }
    var loading by remember(newsId) { mutableStateOf(true) }
    var error by remember(newsId) { mutableStateOf<String?>(null) }

    fun load(force: Boolean = false) {
        scope.launch {
            if (detail == null) loading = true
            error = null
            runCatching { YhdmtvRepository.getNewsDetail(newsId, forceRefresh = force) }
                .onSuccess { detail = it; loading = false }
                .onFailure { error = it.message; loading = false }
        }
    }

    LaunchedEffect(newsId) { load(false) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(SakuraBg)
            .statusBarsPadding()
            .navigationBarsPadding(),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 6.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onBack) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回", tint = SakuraTextPrimary)
            }
            Text("动漫资讯", color = SakuraTextPrimary, fontSize = 16.sp, fontWeight = FontWeight.Bold)
        }
        when {
            loading -> TextCardSkeleton(4)
            error != null -> CenterError(error ?: "加载失败") { load(true) }
            detail != null -> {
                val d = detail!!
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    item {
                        Text(d.title, color = SakuraTextPrimary, fontSize = 18.sp, fontWeight = FontWeight.Bold, lineHeight = 25.sp)
                        if (d.publishedAt.isNotBlank()) {
                            Spacer(modifier = Modifier.height(6.dp))
                            Text(d.publishedAt, color = SakuraTextSecondary, fontSize = 12.sp)
                        }
                    }
                    if (d.mentionedVods.isNotEmpty()) {
                        item {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text("文中关联番剧（点击直达观看）", color = SakuraPink, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                                LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                    items(d.mentionedVods, key = { "${it.id}_${it.categoryId}" }) { v ->
                                        AnimePosterCard(v, { onOpenAnime(v.id, v.categoryId) }, Modifier.width(100.dp))
                                    }
                                }
                            }
                        }
                    }
                    items(d.paragraphs) { p ->
                        Text(p, color = SakuraTextPrimary, fontSize = 14.sp, lineHeight = 22.sp)
                    }
                }
            }
        }
    }
}
