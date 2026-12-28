class CategoryOption {
  final int id;
  final String name;
  const CategoryOption(this.id, this.name);
}

class YearOption {
  final int id;
  final String name;
  const YearOption(this.id, this.name);
}

class SiteConstants {
  static const String baseUrl = 'https://www.yhdmtv.cc';
  static const String userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  static const List<CategoryOption> categories = [
    CategoryOption(1, '国产动漫'),
    CategoryOption(153, '日韩动漫'),
    CategoryOption(154, '欧美动漫'),
    CategoryOption(155, '动画电影'),
    CategoryOption(156, '港台动漫'),
    CategoryOption(157, '海外动漫'),
    CategoryOption(523, '动漫短剧'),
    CategoryOption(364, '综合'),
  ];

  static final Map<int, String> categoryMap = {
    for (final c in categories) c.id: c.name,
  };

  static const List<YearOption> years = [
    YearOption(0, '全部'),
    YearOption(80, '2026'),
    YearOption(72, '2025'),
    YearOption(2, '2024'),
    YearOption(3, '2023'),
    YearOption(4, '2022'),
    YearOption(5, '2021'),
    YearOption(6, '2020'),
    YearOption(7, '2019'),
    YearOption(8, '2018'),
    YearOption(9, '2017'),
    YearOption(10, '2016'),
    YearOption(11, '2015'),
    YearOption(12, '2014'),
    YearOption(13, '2013'),
    YearOption(14, '2012'),
    YearOption(15, '2011'),
    YearOption(16, '2010'),
    YearOption(81, '更早'),
  ];
}

enum Anime4kMode {
  off('关闭', '原始画质输出', []),
  fastA('轻量超分', 'Anime4K Mode A (Fast) · 推荐流畅清晰', [
    'Anime4K_Clamp_Highlights.glsl',
    'Anime4K_Restore_CNN_S.glsl',
    'Anime4K_Upscale_CNN_x2_S.glsl',
  ]),
  hqA('高清重建', 'Anime4K Mode A (HQ) · 极致线条锐度', [
    'Anime4K_Clamp_Highlights.glsl',
    'Anime4K_Restore_CNN_M.glsl',
    'Anime4K_Upscale_CNN_x2_M.glsl',
  ]),
  softB('柔和去噪', 'Anime4K Mode B (Soft) · 适合老番降噪', [
    'Anime4K_Clamp_Highlights.glsl',
    'Anime4K_Restore_CNN_Soft_M.glsl',
    'Anime4K_Upscale_CNN_x2_S.glsl',
  ]);

  final String label;
  final String desc;
  final List<String> shaders;
  const Anime4kMode(this.label, this.desc, this.shaders);
}

enum InterpolationMode {
  oversample('丝滑无伪影', 'oversample', '消除 24fps 抖动，二次元零重影'),
  mitchell('柔和插帧', 'mitchell', '平滑时间轴混合，观感柔和'),
  catmullRom('锐利插帧', 'catmull_rom', '高清晰度帧间插值，动效更顺');

  final String label;
  final String tscale;
  final String desc;
  const InterpolationMode(this.label, this.tscale, this.desc);
}

class BannerItem {
  final int id;
  final int categoryId;
  final String categoryName;
  final String title;
  final String note;
  final String desc;
  final String imageUrl;

  const BannerItem({
    required this.id,
    required this.categoryId,
    required this.categoryName,
    required this.title,
    required this.note,
    required this.desc,
    required this.imageUrl,
  });
}

class AnimeCard {
  final int id;
  final int categoryId;
  final String categoryName;
  final String title;
  final String subtitle;
  final String note;
  final String cover;
  final String coverFallback;
  final String year;
  final String region;
  final String intro;

  const AnimeCard({
    required this.id,
    required this.categoryId,
    required this.categoryName,
    required this.title,
    this.subtitle = '',
    this.note = '',
    this.cover = '',
    this.coverFallback = '',
    this.year = '',
    this.region = '',
    this.intro = '',
  });
}

class HomeSection {
  final String title;
  final int? categoryId;
  final List<AnimeCard> items;

  const HomeSection({
    required this.title,
    required this.categoryId,
    required this.items,
  });
}

class HomeData {
  final List<BannerItem> banners;
  final List<String> hotKeywords;
  final List<HomeSection> sections;

  const HomeData({
    required this.banners,
    required this.hotKeywords,
    required this.sections,
  });
}

class PagedAnimeResult {
  final int page;
  final int totalPages;
  final int total;
  final int? elapsedMs;
  final List<AnimeCard> items;

  const PagedAnimeResult({
    required this.page,
    required this.totalPages,
    this.total = 0,
    this.elapsedMs,
    required this.items,
  });
}

class EpisodeItem {
  final int episodeId;
  final String name;
  const EpisodeItem({required this.episodeId, required this.name});
}

class PlayLineGroup {
  final int lineIndex;
  final String lineName;
  final List<EpisodeItem> episodes;

  const PlayLineGroup({
    required this.lineIndex,
    required this.lineName,
    required this.episodes,
  });
}

class AnimeDetail {
  final int id;
  final int categoryId;
  final String categoryName;
  final String title;
  final String cover;
  final String coverFallback;
  final String year;
  final String region;
  final String director;
  final String actors;
  final String statusNote;
  final String doubanScore;
  final String description;
  final List<PlayLineGroup> playLines;
  final List<AnimeCard> related;

  const AnimeDetail({
    required this.id,
    required this.categoryId,
    required this.categoryName,
    required this.title,
    required this.cover,
    required this.coverFallback,
    required this.year,
    required this.region,
    required this.director,
    required this.actors,
    required this.statusNote,
    required this.doubanScore,
    required this.description,
    required this.playLines,
    required this.related,
  });
}

class PlayStreamSource {
  final int sourceId;
  final String label;
  final int quality;
  final String tag;
  final String url;
  final bool encrypted;

  const PlayStreamSource({
    required this.sourceId,
    required this.label,
    required this.quality,
    required this.tag,
    required this.url,
    required this.encrypted,
  });
}

class ResolvedEpisodePlay {
  final int vodId;
  final int categoryId;
  final int episodeId;
  final String episodeName;
  final int? nextEpisodeId;
  final int skippedHoneypots;
  final List<PlayStreamSource> sources;

  const ResolvedEpisodePlay({
    required this.vodId,
    required this.categoryId,
    required this.episodeId,
    required this.episodeName,
    required this.nextEpisodeId,
    required this.skippedHoneypots,
    required this.sources,
  });
}

class RankItem {
  final int rank;
  final int id;
  final int categoryId;
  final String categoryName;
  final String title;
  final String note;
  final String cover;
  final String coverFallback;
  final String heatReason;
  final String metaSummary;

  const RankItem({
    required this.rank,
    required this.id,
    required this.categoryId,
    required this.categoryName,
    required this.title,
    required this.note,
    required this.cover,
    required this.coverFallback,
    required this.heatReason,
    required this.metaSummary,
  });
}

class TopicItem {
  final int id;
  final String title;
  final String description;
  final int? workCount;
  final String cover;

  const TopicItem({
    required this.id,
    required this.title,
    required this.description,
    required this.workCount,
    required this.cover,
  });
}

class TopicDetail {
  final int id;
  final String title;
  final String description;
  final int page;
  final int totalPages;
  final List<AnimeCard> items;

  const TopicDetail({
    required this.id,
    required this.title,
    required this.description,
    required this.page,
    required this.totalPages,
    required this.items,
  });
}

class NewsItem {
  final int id;
  final String title;
  final int? views;
  final String publishedAt;
  final String cover;

  const NewsItem({
    required this.id,
    required this.title,
    required this.views,
    required this.publishedAt,
    required this.cover,
  });
}

class NewsDetail {
  final int id;
  final String title;
  final String publishedAt;
  final List<String> paragraphs;
  final List<AnimeCard> mentionedVods;

  const NewsDetail({
    required this.id,
    required this.title,
    required this.publishedAt,
    required this.paragraphs,
    required this.mentionedVods,
  });
}
