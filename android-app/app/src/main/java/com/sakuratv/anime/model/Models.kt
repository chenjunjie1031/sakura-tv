package com.sakuratv.anime.model

data class CategoryOption(val id: Int, val name: String)
data class YearOption(val id: Int, val name: String)

object SiteConstants {
    const val BASE_URL = "https://www.yhdmtv.cc"
    const val USER_AGENT =
        "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"

    val CATEGORIES = listOf(
        CategoryOption(1, "国产动漫"),
        CategoryOption(153, "日韩动漫"),
        CategoryOption(154, "欧美动漫"),
        CategoryOption(155, "动画电影"),
        CategoryOption(156, "港台动漫"),
        CategoryOption(157, "海外动漫"),
        CategoryOption(523, "动漫短剧"),
        CategoryOption(364, "综合"),
    )

    val CATEGORY_MAP = CATEGORIES.associate { it.id to it.name }

    val YEARS = listOf(
        YearOption(0, "全部"),
        YearOption(80, "2026"),
        YearOption(72, "2025"),
        YearOption(2, "2024"),
        YearOption(3, "2023"),
        YearOption(4, "2022"),
        YearOption(5, "2021"),
        YearOption(6, "2020"),
        YearOption(7, "2019"),
        YearOption(8, "2018"),
        YearOption(9, "2017"),
        YearOption(10, "2016"),
        YearOption(11, "2015"),
        YearOption(12, "2014"),
        YearOption(13, "2013"),
        YearOption(14, "2012"),
        YearOption(15, "2011"),
        YearOption(16, "2010"),
        YearOption(81, "更早"),
    )
}

data class BannerItem(
    val id: Int,
    val categoryId: Int,
    val categoryName: String,
    val title: String,
    val note: String,
    val desc: String,
    val imageUrl: String,
)

data class AnimeCard(
    val id: Int,
    val categoryId: Int,
    val categoryName: String,
    val title: String,
    val subtitle: String = "",
    val note: String = "",
    val cover: String = "",
    val coverFallback: String = "",
    val year: String = "",
    val region: String = "",
    val intro: String = "",
)

data class HomeSection(
    val title: String,
    val categoryId: Int?,
    val items: List<AnimeCard>,
)

data class HomeData(
    val banners: List<BannerItem>,
    val hotKeywords: List<String>,
    val sections: List<HomeSection>,
)

data class PagedAnimeResult(
    val page: Int,
    val totalPages: Int,
    val total: Int = 0,
    val elapsedMs: Int? = null,
    val items: List<AnimeCard>,
)

data class EpisodeItem(
    val episodeId: Int,
    val name: String,
)

data class PlayLineGroup(
    val lineIndex: Int,
    val lineName: String,
    val episodes: List<EpisodeItem>,
)

data class AnimeDetail(
    val id: Int,
    val categoryId: Int,
    val categoryName: String,
    val title: String,
    val cover: String,
    val coverFallback: String,
    val year: String,
    val region: String,
    val director: String,
    val actors: String,
    val statusNote: String,
    val doubanScore: String,
    val description: String,
    val playLines: List<PlayLineGroup>,
    val related: List<AnimeCard>,
)

data class PlayStreamSource(
    val sourceId: Int,
    val label: String,
    val quality: Int,
    val tag: String,
    val url: String,
    val encrypted: Boolean,
)

data class ResolvedEpisodePlay(
    val vodId: Int,
    val categoryId: Int,
    val episodeId: Int,
    val episodeName: String,
    val nextEpisodeId: Int?,
    val skippedHoneypots: Int,
    val sources: List<PlayStreamSource>,
)

data class RankItem(
    val rank: Int,
    val id: Int,
    val categoryId: Int,
    val categoryName: String,
    val title: String,
    val note: String,
    val cover: String,
    val coverFallback: String,
    val heatReason: String,
    val metaSummary: String,
)

data class TopicItem(
    val id: Int,
    val title: String,
    val description: String,
    val workCount: Int?,
    val cover: String,
)

data class TopicDetail(
    val id: Int,
    val title: String,
    val description: String,
    val page: Int,
    val totalPages: Int,
    val items: List<AnimeCard>,
)

data class NewsItem(
    val id: Int,
    val title: String,
    val views: Int?,
    val publishedAt: String,
    val cover: String,
)

data class NewsDetail(
    val id: Int,
    val title: String,
    val publishedAt: String,
    val paragraphs: List<String>,
    val mentionedVods: List<AnimeCard>,
)
