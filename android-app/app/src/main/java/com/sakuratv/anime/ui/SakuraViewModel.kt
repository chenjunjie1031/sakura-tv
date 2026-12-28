package com.sakuratv.anime.ui

import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.sakuratv.anime.model.*
import com.sakuratv.anime.network.YhdmtvRepository
import kotlinx.coroutines.launch

data class LibrarySliceState(
    val page: Int = 1,
    val totalPages: Int = 1,
    val items: List<AnimeCard> = emptyList(),
)

/**
 * 全局常驻 ViewModel：持有全部主页面数据、分页、筛选条件、搜索记录与 LazyListState 滚动位置。
 * 页面跳转、看番返回、切 Tab 均 0ms 瞬回原位，零重复请求、零转圈；支持下拉主动刷新。
 */
class SakuraViewModel : ViewModel() {

    // 导航与 Tab 状态
    var mainTab by mutableIntStateOf(0)
    var discoverSubTab by mutableIntStateOf(0)

    // 各列表滚动位置（跨路由永久保持）
    val homeListState = LazyListState()
    val libraryListState = LazyListState()
    val rankListState = LazyListState()
    val todayListState = LazyListState()
    val topicListState = LazyListState()
    val newsListState = LazyListState()
    val searchListState = LazyListState()

    // 1. 首页
    var homeData by mutableStateOf<HomeData?>(null)
    var homeLoading by mutableStateOf(false)
    var homeRefreshing by mutableStateOf(false)
    var homeError by mutableStateOf<String?>(null)

    fun ensureHomeLoaded(forceRefresh: Boolean = false) {
        if (!forceRefresh && (homeData != null || homeLoading)) return
        viewModelScope.launch {
            if (homeData != null) homeRefreshing = true else homeLoading = true
            homeError = null
            runCatching { YhdmtvRepository.getHome() }
                .onSuccess { data ->
                    homeData = data
                    homeLoading = false
                    homeRefreshing = false
                    // 首页加载完成后，后台静默预热 PoW 反爬盾，后续点番剧秒进！
                    val sample = data.banners.firstOrNull()
                    if (sample != null) {
                        viewModelScope.launch {
                            YhdmtvRepository.prewarmGuardAsync(sample.id, sample.categoryId)
                        }
                    }
                }
                .onFailure { err ->
                    if (homeData == null) homeError = err.message ?: "首页加载失败"
                    homeLoading = false
                    homeRefreshing = false
                }
        }
    }

    // 2. 片库（按 category_year 缓存每一组筛选与已翻页结果）
    var selectedCategory by mutableIntStateOf(153)
    var selectedYear by mutableIntStateOf(0)
    val libraryCache = mutableStateMapOf<String, LibrarySliceState>()
    var libraryLoading by mutableStateOf(false)
    var libraryRefreshing by mutableStateOf(false)
    var libraryLoadingMore by mutableStateOf(false)
    var libraryError by mutableStateOf<String?>(null)

    private fun libKey(cat: Int = selectedCategory, year: Int = selectedYear) = "${cat}_$year"

    fun currentLibrarySlice(): LibrarySliceState? = libraryCache[libKey()]

    fun selectLibraryFilter(cat: Int, year: Int = selectedYear) {
        val changed = (cat != selectedCategory || year != selectedYear)
        selectedCategory = cat
        selectedYear = year
        if (changed) {
            libraryError = null
            ensureLibraryLoaded(forceRefresh = false)
        }
    }

    fun ensureLibraryLoaded(forceRefresh: Boolean = false) {
        val cat = selectedCategory
        val year = selectedYear
        val key = libKey(cat, year)
        val existing = libraryCache[key]
        if (!forceRefresh && (existing != null || libraryLoading)) return
        viewModelScope.launch {
            if (existing != null) libraryRefreshing = true else libraryLoading = true
            libraryError = null
            runCatching { YhdmtvRepository.getVodList(cat, year, 1) }
                .onSuccess { res ->
                    libraryCache[key] = LibrarySliceState(res.page, res.totalPages, res.items)
                    libraryLoading = false
                    libraryRefreshing = false
                }
                .onFailure { err ->
                    if (existing == null) libraryError = err.message ?: "片库加载失败"
                    libraryLoading = false
                    libraryRefreshing = false
                }
        }
    }

    fun loadMoreLibrary() {
        val cat = selectedCategory
        val year = selectedYear
        val key = libKey(cat, year)
        val cur = libraryCache[key] ?: return
        if (libraryLoadingMore || cur.page >= cur.totalPages) return
        viewModelScope.launch {
            libraryLoadingMore = true
            runCatching { YhdmtvRepository.getVodList(cat, year, cur.page + 1) }
                .onSuccess { res ->
                    val merged = (cur.items + res.items).distinctBy { "${it.id}_${it.categoryId}" }
                    libraryCache[key] = LibrarySliceState(res.page, res.totalPages, merged)
                    libraryLoadingMore = false
                }
                .onFailure {
                    libraryLoadingMore = false
                }
        }
    }

    // 3. 热榜
    var rankItems by mutableStateOf<List<RankItem>>(emptyList())
    var rankLoading by mutableStateOf(false)
    var rankRefreshing by mutableStateOf(false)
    var rankError by mutableStateOf<String?>(null)

    fun ensureRankLoaded(forceRefresh: Boolean = false) {
        if (!forceRefresh && (rankItems.isNotEmpty() || rankLoading)) return
        viewModelScope.launch {
            if (rankItems.isNotEmpty()) rankRefreshing = true else rankLoading = true
            rankError = null
            runCatching { YhdmtvRepository.getRank(1, 0) }
                .onSuccess { rankItems = it; rankLoading = false; rankRefreshing = false }
                .onFailure { err ->
                    if (rankItems.isEmpty()) rankError = err.message ?: "热榜加载失败"
                    rankLoading = false
                    rankRefreshing = false
                }
        }
    }

    // 4. 发现：今日更新 / 专题 / 资讯
    var todayItems by mutableStateOf<List<AnimeCard>>(emptyList())
    var todayLoading by mutableStateOf(false)
    var todayRefreshing by mutableStateOf(false)
    var todayError by mutableStateOf<String?>(null)

    fun ensureTodayLoaded(forceRefresh: Boolean = false) {
        if (!forceRefresh && (todayItems.isNotEmpty() || todayLoading)) return
        viewModelScope.launch {
            if (todayItems.isNotEmpty()) todayRefreshing = true else todayLoading = true
            todayError = null
            runCatching { YhdmtvRepository.getTodayUpdates(1) }
                .onSuccess { todayItems = it.items; todayLoading = false; todayRefreshing = false }
                .onFailure { err ->
                    if (todayItems.isEmpty()) todayError = err.message ?: "今日更新加载失败"
                    todayLoading = false
                    todayRefreshing = false
                }
        }
    }

    var topicItems by mutableStateOf<List<TopicItem>>(emptyList())
    var topicLoading by mutableStateOf(false)
    var topicRefreshing by mutableStateOf(false)
    var topicError by mutableStateOf<String?>(null)

    fun ensureTopicsLoaded(forceRefresh: Boolean = false) {
        if (!forceRefresh && (topicItems.isNotEmpty() || topicLoading)) return
        viewModelScope.launch {
            if (topicItems.isNotEmpty()) topicRefreshing = true else topicLoading = true
            topicError = null
            runCatching { YhdmtvRepository.getTopics(1) }
                .onSuccess { topicItems = it; topicLoading = false; topicRefreshing = false }
                .onFailure { err ->
                    if (topicItems.isEmpty()) topicError = err.message ?: "专题加载失败"
                    topicLoading = false
                    topicRefreshing = false
                }
        }
    }

    var newsItems by mutableStateOf<List<NewsItem>>(emptyList())
    var newsLoading by mutableStateOf(false)
    var newsRefreshing by mutableStateOf(false)
    var newsError by mutableStateOf<String?>(null)

    fun ensureNewsLoaded(forceRefresh: Boolean = false) {
        if (!forceRefresh && (newsItems.isNotEmpty() || newsLoading)) return
        viewModelScope.launch {
            if (newsItems.isNotEmpty()) newsRefreshing = true else newsLoading = true
            newsError = null
            runCatching { YhdmtvRepository.getNewsList(0, 1) }
                .onSuccess { newsItems = it; newsLoading = false; newsRefreshing = false }
                .onFailure { err ->
                    if (newsItems.isEmpty()) newsError = err.message ?: "资讯加载失败"
                    newsLoading = false
                    newsRefreshing = false
                }
        }
    }

    // 5. 搜索状态（点进搜索结果看完返回搜索页，关键词与结果原地保留）
    var searchQuery by mutableStateOf("")
    var searchResult by mutableStateOf<PagedAnimeResult?>(null)
    var searchItems by mutableStateOf<List<AnimeCard>>(emptyList())
    var searchLoading by mutableStateOf(false)
    var searchError by mutableStateOf<String?>(null)

    fun doSearch(keyword: String, page: Int = 1, append: Boolean = false) {
        val k = keyword.trim()
        if (k.isEmpty()) return
        searchQuery = k
        viewModelScope.launch {
            if (!append) searchLoading = true
            searchError = null
            runCatching { YhdmtvRepository.search(k, page) }
                .onSuccess { res ->
                    searchResult = res
                    searchItems = if (append) searchItems + res.items else res.items
                    searchLoading = false
                }
                .onFailure { err ->
                    if (!append) searchError = err.message ?: "搜索失败"
                    searchLoading = false
                }
        }
    }

    fun clearSearch() {
        searchQuery = ""
        searchResult = null
        searchItems = emptyList()
        searchError = null
    }
}
