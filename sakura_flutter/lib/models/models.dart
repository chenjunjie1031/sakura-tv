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
    'Anime4K_AutoDownscalePre_x2.glsl',
  ]),
  hqA('高清重建', 'Anime4K Mode A (HQ) · 极致线条锐度', [
    'Anime4K_Clamp_Highlights.glsl',
    'Anime4K_Restore_CNN_M.glsl',
    'Anime4K_Upscale_CNN_x2_M.glsl',
    'Anime4K_AutoDownscalePre_x2.glsl',
  ]),
  softB('柔和去噪', 'Anime4K Mode B (Soft) · 适合老番降噪', [
    'Anime4K_Clamp_Highlights.glsl',
    'Anime4K_Restore_CNN_Soft_M.glsl',
    'Anime4K_Upscale_CNN_x2_S.glsl',
    'Anime4K_AutoDownscalePre_x2.glsl',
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

// =============================================================================
// 追番（想看 / 在看 / 已看）与历史播放模型
// =============================================================================

enum FollowStatus {
  watching('在看', '正在追更'),
  want('想看', '加入想看'),
  watched('已看', '已看完结');

  final String label;
  final String desc;
  const FollowStatus(this.label, this.desc);

  static FollowStatus fromName(String? raw) {
    for (final v in FollowStatus.values) {
      if (v.name == raw) return v;
    }
    return FollowStatus.watching;
  }
}

class FollowAnimeItem {
  final int vodId;
  final int categoryId;
  final String categoryName;
  final String title;
  final String cover;
  final String coverFallback;
  final String statusNote;
  final String year;
  final FollowStatus status;
  final int followedAtMs;
  final int updatedAtMs;

  const FollowAnimeItem({
    required this.vodId,
    required this.categoryId,
    this.categoryName = '',
    required this.title,
    this.cover = '',
    this.coverFallback = '',
    this.statusNote = '',
    this.year = '',
    this.status = FollowStatus.watching,
    required this.followedAtMs,
    required this.updatedAtMs,
  });

  String get key => '${vodId}_$categoryId';

  FollowAnimeItem copyWith({
    String? categoryName,
    String? title,
    String? cover,
    String? coverFallback,
    String? statusNote,
    String? year,
    FollowStatus? status,
    int? followedAtMs,
    int? updatedAtMs,
  }) {
    return FollowAnimeItem(
      vodId: vodId,
      categoryId: categoryId,
      categoryName: categoryName ?? this.categoryName,
      title: title ?? this.title,
      cover: cover ?? this.cover,
      coverFallback: coverFallback ?? this.coverFallback,
      statusNote: statusNote ?? this.statusNote,
      year: year ?? this.year,
      status: status ?? this.status,
      followedAtMs: followedAtMs ?? this.followedAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'vodId': vodId,
        'categoryId': categoryId,
        'categoryName': categoryName,
        'title': title,
        'cover': cover,
        'coverFallback': coverFallback,
        'statusNote': statusNote,
        'year': year,
        'status': status.name,
        'followedAtMs': followedAtMs,
        'updatedAtMs': updatedAtMs,
      };

  factory FollowAnimeItem.fromJson(Map<String, dynamic> j) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return FollowAnimeItem(
      vodId: (j['vodId'] as num?)?.toInt() ?? 0,
      categoryId: (j['categoryId'] as num?)?.toInt() ?? 0,
      categoryName: j['categoryName']?.toString() ?? '',
      title: j['title']?.toString() ?? '',
      cover: j['cover']?.toString() ?? '',
      coverFallback: j['coverFallback']?.toString() ?? '',
      statusNote: j['statusNote']?.toString() ?? '',
      year: j['year']?.toString() ?? '',
      status: FollowStatus.fromName(j['status']?.toString()),
      followedAtMs: (j['followedAtMs'] as num?)?.toInt() ?? now,
      updatedAtMs: (j['updatedAtMs'] as num?)?.toInt() ?? now,
    );
  }
}

class WatchHistoryItem {
  final int vodId;
  final int categoryId;
  final String categoryName;
  final String title;
  final String cover;
  final String coverFallback;
  final int episodeId;
  final String episodeName;
  final int positionMs;
  final int durationMs;
  final int watchedAtMs;
  final Map<String, int> episodeProgress;

  const WatchHistoryItem({
    required this.vodId,
    required this.categoryId,
    this.categoryName = '',
    required this.title,
    this.cover = '',
    this.coverFallback = '',
    required this.episodeId,
    required this.episodeName,
    required this.positionMs,
    required this.durationMs,
    required this.watchedAtMs,
    this.episodeProgress = const {},
  });

  String get key => '${vodId}_$categoryId';

  double get progressRatio {
    if (durationMs <= 0) return 0.0;
    return (positionMs / durationMs).clamp(0.0, 1.0);
  }

  int get progressPercent => (progressRatio * 100).round().clamp(0, 100);

  bool get isFinished => durationMs > 0 && progressRatio >= 0.95;

  WatchHistoryItem copyWith({
    String? categoryName,
    String? title,
    String? cover,
    String? coverFallback,
    int? episodeId,
    String? episodeName,
    int? positionMs,
    int? durationMs,
    int? watchedAtMs,
    Map<String, int>? episodeProgress,
  }) {
    return WatchHistoryItem(
      vodId: vodId,
      categoryId: categoryId,
      categoryName: categoryName ?? this.categoryName,
      title: title ?? this.title,
      cover: cover ?? this.cover,
      coverFallback: coverFallback ?? this.coverFallback,
      episodeId: episodeId ?? this.episodeId,
      episodeName: episodeName ?? this.episodeName,
      positionMs: positionMs ?? this.positionMs,
      durationMs: durationMs ?? this.durationMs,
      watchedAtMs: watchedAtMs ?? this.watchedAtMs,
      episodeProgress: episodeProgress ?? this.episodeProgress,
    );
  }

  Map<String, dynamic> toJson() => {
        'vodId': vodId,
        'categoryId': categoryId,
        'categoryName': categoryName,
        'title': title,
        'cover': cover,
        'coverFallback': coverFallback,
        'episodeId': episodeId,
        'episodeName': episodeName,
        'positionMs': positionMs,
        'durationMs': durationMs,
        'watchedAtMs': watchedAtMs,
        'episodeProgress': episodeProgress,
      };

  factory WatchHistoryItem.fromJson(Map<String, dynamic> j) {
    final rawProg = j['episodeProgress'];
    final progMap = <String, int>{};
    if (rawProg is Map) {
      for (final e in rawProg.entries) {
        final v = (e.value as num?)?.toInt();
        if (v != null && v >= 0) {
          progMap[e.key.toString()] = v;
        }
      }
    }
    return WatchHistoryItem(
      vodId: (j['vodId'] as num?)?.toInt() ?? 0,
      categoryId: (j['categoryId'] as num?)?.toInt() ?? 0,
      categoryName: j['categoryName']?.toString() ?? '',
      title: j['title']?.toString() ?? '',
      cover: j['cover']?.toString() ?? '',
      coverFallback: j['coverFallback']?.toString() ?? '',
      episodeId: (j['episodeId'] as num?)?.toInt() ?? 0,
      episodeName: j['episodeName']?.toString() ?? '正片',
      positionMs: (j['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
      watchedAtMs: (j['watchedAtMs'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
      episodeProgress: progMap,
    );
  }
}

/// 跨三端（Windows / Android / iOS）播放器持久化偏好：
/// 首次安装默认关闭重负载画质增强（60帧插帧 / Anime4K 超分），
/// 用户一旦在画质面板修改，立即持久化并成为后续默认配置。
class PlayerPreferences {
  final bool interpolationEnabled;
  final InterpolationMode interpolationMode;
  final Anime4kMode anime4kMode;
  final int doubleTapStepSec;
  final bool allowBackgroundAudio;

  const PlayerPreferences({
    this.interpolationEnabled = false,
    this.interpolationMode = InterpolationMode.oversample,
    this.anime4kMode = Anime4kMode.off,
    this.doubleTapStepSec = 5,
    this.allowBackgroundAudio = false,
  });

  PlayerPreferences copyWith({
    bool? interpolationEnabled,
    InterpolationMode? interpolationMode,
    Anime4kMode? anime4kMode,
    int? doubleTapStepSec,
    bool? allowBackgroundAudio,
  }) {
    return PlayerPreferences(
      interpolationEnabled: interpolationEnabled ?? this.interpolationEnabled,
      interpolationMode: interpolationMode ?? this.interpolationMode,
      anime4kMode: anime4kMode ?? this.anime4kMode,
      doubleTapStepSec: doubleTapStepSec ?? this.doubleTapStepSec,
      allowBackgroundAudio: allowBackgroundAudio ?? this.allowBackgroundAudio,
    );
  }

  Map<String, dynamic> toJson() => {
        'interpolationEnabled': interpolationEnabled,
        'interpolationMode': interpolationMode.name,
        'anime4kMode': anime4kMode.name,
        'doubleTapStepSec': doubleTapStepSec,
        'allowBackgroundAudio': allowBackgroundAudio,
      };

  factory PlayerPreferences.fromJson(Map<String, dynamic> j) {
    final rawInterpMode = j['interpolationMode']?.toString();
    final interpMode = InterpolationMode.values.firstWhere(
      (e) => e.name == rawInterpMode,
      orElse: () => InterpolationMode.oversample,
    );
    final rawA4k = j['anime4kMode']?.toString();
    final a4kMode = Anime4kMode.values.firstWhere(
      (e) => e.name == rawA4k,
      orElse: () => Anime4kMode.off,
    );
    final rawStep = (j['doubleTapStepSec'] as num?)?.toInt() ?? 5;
    const validSteps = [5, 10, 15, 30];
    final step = validSteps.contains(rawStep) ? rawStep : 5;
    return PlayerPreferences(
      interpolationEnabled: j['interpolationEnabled'] == true,
      interpolationMode: interpMode,
      anime4kMode: a4kMode,
      doubleTapStepSec: step,
      allowBackgroundAudio: j['allowBackgroundAudio'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlayerPreferences &&
          other.interpolationEnabled == interpolationEnabled &&
          other.interpolationMode == interpolationMode &&
          other.anime4kMode == anime4kMode &&
          other.doubleTapStepSec == doubleTapStepSec &&
          other.allowBackgroundAudio == allowBackgroundAudio;

  @override
  int get hashCode => Object.hash(
        interpolationEnabled,
        interpolationMode,
        anime4kMode,
        doubleTapStepSec,
        allowBackgroundAudio,
      );
}
