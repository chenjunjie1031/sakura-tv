package com.sakuratv.anime.network

import com.sakuratv.anime.model.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import org.jsoup.Jsoup
import org.jsoup.nodes.Element
import java.net.URLEncoder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 樱花动漫全站 API 仓库（全量直连，覆盖全部 11 套接口）。
 */
object YhdmtvRepository {
    private const val BASE = SiteConstants.BASE_URL

    @Volatile
    private var cachedTicket: String = ""

    @Volatile
    private var cachedTicketAt: Long = 0L

    @Volatile
    private var cachedIyk: IykRuntime? = null

    private val guardWarmed = AtomicBoolean(false)

    private data class CacheEntry<T>(val data: T, val at: Long)

    private val detailCache = ConcurrentHashMap<String, CacheEntry<AnimeDetail>>()
    private val topicDetailCache = ConcurrentHashMap<String, CacheEntry<TopicDetail>>()
    private val newsDetailCache = ConcurrentHashMap<Int, CacheEntry<NewsDetail>>()

    /**
     * 后台静默预热：提前完成一次 /_guard/auto.js PoW 过盾与播放票据获取，
     * 让用户首次点击番剧进入详情/播放页时无需等待过盾解算。
     */
    suspend fun prewarmGuardAsync(sampleVodId: Int, sampleCategoryId: Int) = withContext(Dispatchers.IO) {
        if (!guardWarmed.compareAndSet(false, true)) return@withContext
        runCatching {
            val (code, html) = httpGet("/p/$sampleVodId/$sampleCategoryId/0")
            if (code == 200) {
                IykRuntime.fromHtml(html)?.let { cachedIyk = it }
            }
            fetchPlayTicket(false)
        }.onFailure {
            guardWarmed.set(false)
        }
    }

    private fun absUrl(url: String?): String {
        val raw = url?.trim().orEmpty()
        if (raw.isEmpty()) return ""
        return when {
            raw.startsWith("http://") || raw.startsWith("https://") -> raw
            raw.startsWith("//") -> "https:$raw"
            raw.startsWith("/") -> "$BASE$raw"
            else -> "$BASE/$raw"
        }
    }

    private fun coverFallback(url: String): String {
        return url.replace(
            Regex("""(/cover/[an]?\d+-)(?!f{8}|0{8})[0-9a-f]{8}(\.jpg)"""),
            "$1ffffffff$2",
        )
    }

    private fun parseIds(href: String): Triple<Int?, Int?, Int?> {
        Regex("""/p/(\d+)/(\d+)/(\d+)""").find(href)?.let { m ->
            return Triple(m.groupValues[1].toInt(), m.groupValues[2].toInt(), m.groupValues[3].toInt())
        }
        Regex("""/v/(\d+)/(\d+)""").find(href)?.let { m ->
            return Triple(m.groupValues[1].toInt(), m.groupValues[2].toInt(), null)
        }
        return Triple(null, null, null)
    }

    private fun httpGet(pathOrUrl: String, accept: String? = null, referer: String? = null): Pair<Int, String> {
        val fullUrl = if (pathOrUrl.startsWith("http")) pathOrUrl else "$BASE$pathOrUrl"
        val builder = Request.Builder().url(fullUrl)
        if (accept != null) builder.header("Accept", accept)
        if (referer != null) builder.header("Referer", referer)
        HttpClients.siteClient.newCall(builder.build()).execute().use { resp ->
            return resp.code to (resp.body?.string().orEmpty())
        }
    }

    private fun parsePosterCards(root: Element): List<AnimeCard> {
        val list = mutableListOf<AnimeCard>()
        val anchors = root.select("a.module-poster-item")
        for (a in anchors) {
            val href = a.attr("href")
            val (vid, cid, _) = parseIds(href)
            if (vid == null || cid == null) continue
            val img = a.selectFirst("img")
            val rawCover = img?.attr("data-original")?.takeIf { it.isNotBlank() }
                ?: img?.attr("src").orEmpty()
            val cover = absUrl(rawCover)
            val altTitle = img?.attr("alt")?.trim().orEmpty()
            val titleRaw = a.selectFirst(".module-poster-item-title")?.text()?.trim().orEmpty()
            val title = altTitle.ifBlank { titleRaw }
            val subtitle = if (altTitle.isNotBlank() && titleRaw.startsWith(altTitle)) {
                titleRaw.removePrefix(altTitle).trim()
            } else ""
            val note = a.selectFirst(".module-item-note")?.text()?.trim().orEmpty()
            list += AnimeCard(
                id = vid,
                categoryId = cid,
                categoryName = SiteConstants.CATEGORY_MAP[cid].orEmpty(),
                title = title,
                subtitle = subtitle,
                note = note,
                cover = cover,
                coverFallback = coverFallback(cover),
            )
        }
        return list
    }

    // -------------------------------------------------------------------------
    // 1. 首页 GET /
    // -------------------------------------------------------------------------
    suspend fun getHome(): HomeData = withContext(Dispatchers.IO) {
        val (code, html) = httpGet("/")
        require(code == 200) { "首页加载失败: HTTP $code" }
        val doc = Jsoup.parse(html, BASE)

        val banners = mutableListOf<BannerItem>()
        for (slide in doc.select(".swiper-big .swiper-slide")) {
            val playHref = slide.selectFirst("a[href^=/p/]")?.attr("href").orEmpty()
            val (vid, cid, _) = parseIds(playHref)
            if (vid == null || cid == null) continue
            val bgEl = slide.selectFirst("[data-bg]") ?: slide.selectFirst(".banner")
            val bgUrl = bgEl?.attr("data-bg")?.takeIf { it.isNotBlank() }
                ?: Regex("""url\(([^)]+)\)""").find(bgEl?.attr("style").orEmpty())
                    ?.groupValues?.get(1)?.trim('\'', '"').orEmpty()
            val kind = slide.selectFirst(".om-hero-kind")?.text()?.trim().orEmpty()
                .ifBlank { SiteConstants.CATEGORY_MAP[cid].orEmpty() }
            val title = slide.selectFirst(".om-hero-title a")?.text()?.trim().orEmpty()
            val note = slide.selectFirst(".om-hero-title span")?.text()?.trim()?.trimStart('·', ' ').orEmpty()
            val desc = slide.selectFirst(".om-hero-desc")?.text()?.trim().orEmpty()
            banners += BannerItem(
                id = vid,
                categoryId = cid,
                categoryName = kind,
                title = title,
                note = note,
                desc = desc,
                imageUrl = absUrl(bgUrl),
            )
        }

        val hotKeywords = doc.select(".search-tag a")
            .map { it.text().trim() }
            .filter { it.isNotEmpty() }
            .distinct()

        val sections = mutableListOf<HomeSection>()
        for (mod in doc.select(".module")) {
            val secTitle = mod.selectFirst(".module-title")?.text()?.trim().orEmpty()
            if (secTitle.isBlank() || secTitle == "继续观看") continue
            val cards = parsePosterCards(mod)
            if (cards.isEmpty()) continue
            val moreHref = mod.selectFirst("a[href^=/vod/1/]")?.attr("href").orEmpty()
            val moreCatId = Regex("""/vod/1/(\d+)/""").find(moreHref)?.groupValues?.get(1)?.toIntOrNull()
            sections += HomeSection(
                title = secTitle,
                categoryId = moreCatId,
                items = cards,
            )
        }

        HomeData(banners = banners, hotKeywords = hotKeywords, sections = sections)
    }

    // -------------------------------------------------------------------------
    // 2. 今日更新 GET /vod/todayup/{page}
    // -------------------------------------------------------------------------
    suspend fun getTodayUpdates(page: Int = 1): PagedAnimeResult = withContext(Dispatchers.IO) {
        val (code, html) = httpGet("/vod/todayup/$page")
        require(code == 200) { "今日更新加载失败: HTTP $code" }
        val doc = Jsoup.parse(html, BASE)
        val items = parsePosterCards(doc)
        val pages = Regex("""href="/vod/todayup/(\d+)"""").findAll(html).map { it.groupValues[1].toInt() }.toList()
        PagedAnimeResult(page = page, totalPages = pages.maxOrNull() ?: page, total = items.size, items = items)
    }

    // -------------------------------------------------------------------------
    // 3. 分类/年份筛选 GET /vod/{page}/{catId}/0/{yearId}/0/0/0/0
    // -------------------------------------------------------------------------
    suspend fun getVodList(categoryId: Int, yearId: Int = 0, page: Int = 1): PagedAnimeResult = withContext(Dispatchers.IO) {
        val (code, html) = httpGet("/vod/$page/$categoryId/0/$yearId/0/0/0/0")
        require(code == 200) { "片库加载失败: HTTP $code" }
        val doc = Jsoup.parse(html, BASE)
        val items = parsePosterCards(doc)
        val lastPage = Regex("""href="/vod/(\d+)/\d+/[^"]*"[^>]*title="尾页"""").find(html)
            ?.groupValues?.get(1)?.toIntOrNull()
            ?: Regex("""href="/vod/(\d+)/$categoryId/0/$yearId/0/0/0/0"""").findAll(html)
                .map { it.groupValues[1].toInt() }.maxOrNull()
            ?: page
        PagedAnimeResult(page = page, totalPages = lastPage, total = items.size, items = items)
    }

    // -------------------------------------------------------------------------
    // 4. 原生 JSON 搜索 GET /om-search/api?q={keyword}&page={page}
    // -------------------------------------------------------------------------
    suspend fun search(keyword: String, page: Int = 1): PagedAnimeResult = withContext(Dispatchers.IO) {
        val encoded = URLEncoder.encode(keyword.trim(), "UTF-8")
        val (code, body) = httpGet("/om-search/api?q=$encoded&page=$page", accept = "application/json")
        require(code == 200) { "搜索失败: HTTP $code" }
        val obj = JSONObject(body)
        val hits = obj.optJSONArray("hits") ?: JSONArray()
        val items = mutableListOf<AnimeCard>()
        for (i in 0 until hits.length()) {
            val h = hits.getJSONObject(i)
            val vid = h.optInt("id")
            val cid = h.optInt("cat", 1)
            val pic = absUrl(h.optString("pic"))
            items += AnimeCard(
                id = vid,
                categoryId = cid,
                categoryName = h.optString("cat_name", SiteConstants.CATEGORY_MAP[cid].orEmpty()),
                title = h.optString("title"),
                note = h.optString("note"),
                cover = pic,
                coverFallback = coverFallback(pic),
                year = h.optString("year"),
                region = h.optString("region"),
                intro = h.optString("intro"),
            )
        }
        val total = obj.optInt("total", items.size)
        val size = obj.optInt("size", 20).coerceAtLeast(1)
        PagedAnimeResult(
            page = obj.optInt("page", page),
            totalPages = (total + size - 1) / size,
            total = total,
            elapsedMs = if (obj.has("ms")) obj.optInt("ms") else null,
            items = items,
        )
    }

    // -------------------------------------------------------------------------
    // 5. 动漫详情与全线路选集 GET /v/{vodId}/{categoryId}（自动过盾）
    // -------------------------------------------------------------------------
    suspend fun getDetail(vodId: Int, categoryId: Int, forceRefresh: Boolean = false): AnimeDetail = withContext(Dispatchers.IO) {
        val key = "${vodId}_$categoryId"
        if (!forceRefresh) {
            detailCache[key]?.let { entry ->
                if (System.currentTimeMillis() - entry.at < 10 * 60_000L) {
                    return@withContext entry.data
                }
            }
        }
        val (code, html) = httpGet("/v/$vodId/$categoryId")
        require(code == 200) { "详情加载失败: HTTP $code" }
        val doc = Jsoup.parse(html, BASE)

        // JSON-LD 补充字段
        var ldYear = ""
        var ldDesc = ""
        for (s in doc.select("script[type=application/ld+json]")) {
            runCatching {
                val obj = JSONObject(s.data())
                val t = obj.optString("@type")
                if (t == "TVSeries" || t == "Movie") {
                    ldYear = obj.optString("datePublished")
                    ldDesc = obj.optString("description")
                }
            }
        }

        val title = doc.selectFirst(".module-info-heading h1")?.text()?.trim().orEmpty()
        val posterImg = doc.selectFirst(".module-info-poster img")
        val cover = absUrl(
            posterImg?.attr("data-original")?.takeIf { it.isNotBlank() } ?: posterImg?.attr("src").orEmpty(),
        )
        val tags = doc.select(".module-info-tag-link").map { it.text().trim() }.filter { it.isNotEmpty() }
        val desc = doc.selectFirst(".module-info-introduction-content")?.text()?.trim().orEmpty().ifBlank { ldDesc }

        val meta = mutableMapOf<String, String>()
        for (item in doc.select(".module-info-item")) {
            val k = item.selectFirst(".module-info-item-title")?.text()?.trim()?.trimEnd('：', ':').orEmpty()
            val v = item.selectFirst(".module-info-item-content")?.text()?.trim().orEmpty()
            if (k.isNotEmpty()) meta[k] = v
        }

        val tabNames = doc.select(".module-tab-item")
            .map { it.text().trim().replace(Regex("""\s+\d+$"""), "").trim() }
            .filter { it.isNotEmpty() && it != "选择播放源" }

        val lines = mutableListOf<PlayLineGroup>()
        val listContainers = doc.select(".module-play-list-content")
        listContainers.forEachIndexed { idx, box ->
            val eps = mutableListOf<EpisodeItem>()
            for (a in box.select("a.module-play-list-link")) {
                val (_, _, epId) = parseIds(a.attr("href"))
                if (epId != null) {
                    eps += EpisodeItem(episodeId = epId, name = a.text().trim())
                }
            }
            if (eps.isNotEmpty()) {
                // 站内默认倒序，翻转为正序（第01集 -> 最新集）
                lines += PlayLineGroup(
                    lineIndex = idx,
                    lineName = tabNames.getOrElse(idx) { "线路${idx + 1}" },
                    episodes = eps.reversed(),
                )
            }
        }

        val related = doc.select(".module").lastOrNull { mod ->
            val t = mod.selectFirst(".module-title")?.text().orEmpty()
            t.contains("相关") || t.contains("推荐") || t.contains("猜你喜欢")
        }?.let { parsePosterCards(it) }.orEmpty()

        val result = AnimeDetail(
            id = vodId,
            categoryId = categoryId,
            categoryName = SiteConstants.CATEGORY_MAP[categoryId].orEmpty(),
            title = title,
            cover = cover,
            coverFallback = coverFallback(cover),
            year = ldYear.ifBlank { tags.getOrNull(0).orEmpty() },
            region = tags.getOrNull(1).orEmpty(),
            director = meta["导演"].orEmpty().trim().trimEnd('/', ' '),
            actors = meta["主演"].orEmpty().trim().trimEnd('/', ' '),
            statusNote = meta["更新"].orEmpty(),
            doubanScore = meta["豆瓣"].orEmpty(),
            description = desc,
            playLines = lines,
            related = related,
        )
        detailCache[key] = CacheEntry(result, System.currentTimeMillis())
        result
    }

    // -------------------------------------------------------------------------
    // 6 & 7 & 8. 播放票据 + 过滤蜜罐 + 解析全部真实 m3u8 播放源
    // -------------------------------------------------------------------------
    private fun fetchPlayTicket(forceRefresh: Boolean = false): String {
        val now = System.currentTimeMillis()
        if (!forceRefresh && cachedTicket.isNotEmpty() && (now - cachedTicketAt) < 480_000L) {
            return cachedTicket
        }
        val (code, body) = httpGet("/openapi/playline/0", accept = "application/json")
        require(code == 200) { "获取播放票据失败: HTTP $code" }
        val t = JSONObject(body).optString("t")
        cachedTicket = t
        cachedTicketAt = now
        return t
    }

    private fun resolveSinglePlayline(
        src: JSONObject,
        xAny: Any?,
        dayNumber: Int,
        refererPath: String,
        iyk: IykRuntime?,
    ): PlayStreamSource? {
        val sid = src.optInt("id")
        val sSig = src.optString("s")
        val label = src.optString("label", "高清线路")
        val quality = src.optInt("q", 1080)

        fun buildUrl(pt: String): String {
            val params = mutableListOf<String>()
            if (pt.isNotEmpty()) params += "pt=${URLEncoder.encode(pt, "UTF-8")}"
            if (sSig.isNotEmpty() && xAny != null) {
                val xKey = if (xAny is Number) "x" else "e"
                params += "$xKey=${URLEncoder.encode(xAny.toString(), "UTF-8")}"
                params += "s=${URLEncoder.encode(sSig, "UTF-8")}"
                params += "d=${iyk?.d ?: dayNumber}"
            }
            return "/openapi/playline/$sid" + if (params.isNotEmpty()) "?${params.joinToString("&")}" else ""
        }

        val ref = "$BASE$refererPath"
        var ticket = fetchPlayTicket(false)
        var (code, body) = httpGet(buildUrl(ticket), accept = "application/json", referer = ref)
        if (code == 428) {
            ticket = fetchPlayTicket(true)
            val retry = httpGet(buildUrl(ticket), accept = "application/json", referer = ref)
            code = retry.first
            body = retry.second
        }
        if (code != 200) return null

        val j = runCatching { JSONObject(body) }.getOrNull() ?: return null
        val data = j.optJSONObject("data")
        val info = j.optJSONObject("info")
        val enc = data?.optString("enc").orEmpty()
        var encrypted = false
        val url = when {
            enc.isNotEmpty() && iyk != null -> {
                encrypted = true
                iyk.dec(enc, sSig, sid)
            }
            !data?.optString("url").isNullOrBlank() -> data!!.optString("url")
            !info?.optString("file").isNullOrBlank() -> info!!.optString("file")
            else -> ""
        }
        if (!url.startsWith("http")) return null

        return PlayStreamSource(
            sourceId = sid,
            label = label,
            quality = quality,
            tag = info?.optString("tag").orEmpty(),
            url = url,
            encrypted = encrypted,
        )
    }

    suspend fun resolvePlaySources(
        vodId: Int,
        categoryId: Int,
        episodeId: Int = 0,
    ): ResolvedEpisodePlay = withContext(Dispatchers.IO) {
        val refererPath = "/p/$vodId/$categoryId/$episodeId"
        var playerJson: JSONObject? = null

        // 若已有当日 __iyk 且指定了具体集数，优先走轻量 ?iy_episode=1 原生 JSON 切集接口
        if (episodeId != 0 && cachedIyk != null) {
            val (code, body) = httpGet("$refererPath?iy_episode=1", accept = "application/json")
            if (code == 200 && body.trimStart().startsWith("{")) {
                val root = runCatching { JSONObject(body) }.getOrNull()
                val p = root?.optJSONObject("player")
                if (p != null && p.optInt("d") == cachedIyk?.d) {
                    playerJson = p
                }
            }
        }

        // 首次进入播放页或跨天，拉取完整播放页提取 Iyplayer + 当日 window.__iyk
        if (playerJson == null) {
            val (code, html) = httpGet(refererPath)
            require(code == 200) { "播放页加载失败: HTTP $code" }
            val confStr = Regex("""var\s+Iyplayer\s*=\s*(\{.*?\});""", RegexOption.DOT_MATCHES_ALL)
                .find(html)?.groupValues?.get(1)
                ?: error("播放页未找到 Iyplayer 配置")
            playerJson = JSONObject(confStr)
            IykRuntime.fromHtml(html)?.let { cachedIyk = it }
        }

        val p = playerJson!!
        val iyk = cachedIyk
        val dayNum = p.optInt("d")
        val xAny = if (p.has("x") && !p.isNull("x")) p.get("x") else null
        val sourcesArr = p.optJSONArray("sources") ?: JSONArray()

        // 先预热一次播放票据，随后并发解析全部真源（速度提升 4~5 倍）
        runCatching { fetchPlayTicket(false) }

        val validSources = mutableListOf<JSONObject>()
        var skipped = 0
        for (i in 0 until sourcesArr.length()) {
            val src = sourcesArr.getJSONObject(i)
            val sSig = src.optString("s")
            if (xAny != null && sSig.isNotEmpty() && iyk != null && !iyk.ok(sSig)) {
                skipped++
                continue
            }
            validSources += src
        }

        val resolved = coroutineScope {
            validSources.map { src ->
                async(Dispatchers.IO) {
                    runCatching { resolveSinglePlayline(src, xAny, dayNum, refererPath, iyk) }.getOrNull()
                }
            }.awaitAll().filterNotNull()
        }

        // 并发极速预探测每条 m3u8 的真实可用性（200 且含 #EXTM3U），
        // 把最快响应的活源自动排到最前、把 403/404 死源沉底，彻底避免首次起播撞死源报错！
        val prioritized = if (resolved.size > 1) {
            val probeClient = HttpClients.mediaClient.newBuilder()
                .connectTimeout(2500, java.util.concurrent.TimeUnit.MILLISECONDS)
                .readTimeout(2500, java.util.concurrent.TimeUnit.MILLISECONDS)
                .build()
            coroutineScope {
                resolved.mapIndexed { origIdx, item ->
                    async(Dispatchers.IO) {
                        val t0 = System.currentTimeMillis()
                        val alive = runCatching {
                            val req = Request.Builder().url(item.url).build()
                            probeClient.newCall(req).execute().use { r ->
                                if (r.code !in 200..299) return@use false
                                val head = r.body?.source()?.let { src ->
                                    src.request(256)
                                    src.buffer.clone().readUtf8(minOf(256L, src.buffer.size))
                                }.orEmpty()
                                head.contains("#EXTM3U") || !item.url.contains(".m3u8", ignoreCase = true)
                            }
                        }.getOrDefault(false)
                        Triple(item, alive, if (alive) (System.currentTimeMillis() - t0) else (10_000L + origIdx))
                    }
                }.awaitAll()
                    .sortedWith(compareByDescending<Triple<PlayStreamSource, Boolean, Long>> { it.second }.thenBy { it.third })
                    .map { it.first }
            }
        } else {
            resolved
        }

        ResolvedEpisodePlay(
            vodId = vodId,
            categoryId = categoryId,
            episodeId = p.optInt("id", episodeId),
            episodeName = p.optString("name", "正片"),
            nextEpisodeId = p.optInt("next", 0).takeIf { it > 0 },
            skippedHoneypots = skipped,
            sources = prioritized,
        )
    }

    // -------------------------------------------------------------------------
    // 9. 热榜 GET /rank/1/0
    // -------------------------------------------------------------------------
    suspend fun getRank(type: Int = 1, sub: Int = 0): List<RankItem> = withContext(Dispatchers.IO) {
        val (code, html) = httpGet("/rank/$type/$sub")
        require(code == 200) { "热榜加载失败: HTTP $code" }
        val doc = Jsoup.parse(html, BASE)
        val items = mutableListOf<RankItem>()
        doc.select(".module-card-item.module-item").forEachIndexed { idx, card ->
            val href = card.selectFirst("a[href^=/p/]")?.attr("href").orEmpty()
            val (vid, cid, _) = parseIds(href)
            if (vid == null || cid == null) return@forEachIndexed
            val img = card.selectFirst("img")
            val cover = absUrl(
                img?.attr("data-original")?.takeIf { it.isNotBlank() } ?: img?.attr("src").orEmpty(),
            )
            val rankText = card.selectFirst(".module-item-top")?.text()?.trim().orEmpty()
            val metaText = card.select(".module-info-item-content").joinToString(" · ") { it.text().trim() }
            items += RankItem(
                rank = rankText.toIntOrNull() ?: (idx + 1),
                id = vid,
                categoryId = cid,
                categoryName = card.selectFirst(".module-card-item-class")?.text()?.trim().orEmpty()
                    .ifBlank { SiteConstants.CATEGORY_MAP[cid].orEmpty() },
                title = card.selectFirst(".module-card-item-title strong")?.text()?.trim().orEmpty(),
                note = card.selectFirst(".module-item-note")?.text()?.trim().orEmpty(),
                cover = cover,
                coverFallback = coverFallback(cover),
                heatReason = card.selectFirst(".om-rank-why")?.text()?.trim().orEmpty(),
                metaSummary = metaText,
            )
        }
        items
    }

    // -------------------------------------------------------------------------
    // 10. 专题列表 GET /topic/{page} & 专题详情 GET /topic/detail/{tid}/{page}
    // -------------------------------------------------------------------------
    suspend fun getTopics(page: Int = 1): List<TopicItem> = withContext(Dispatchers.IO) {
        val (code, html) = httpGet("/topic/$page")
        require(code == 200) { "专题列表加载失败: HTTP $code" }
        val doc = Jsoup.parse(html, BASE)
        val seen = HashSet<Int>()
        val result = mutableListOf<TopicItem>()
        for (a in doc.select("a[href^=/topic/detail/]")) {
            val href = a.attr("href")
            val tid = Regex("""/topic/detail/(\d+)/""").find(href)?.groupValues?.get(1)?.toIntOrNull() ?: continue
            if (!seen.add(tid)) continue
            val img = a.selectFirst("img")
            val cover = absUrl(img?.attr("data-original")?.takeIf { it.isNotBlank() } ?: img?.attr("src").orEmpty())
            val fullText = a.text().trim()
            val count = Regex("""(\d+)\s*部作品""").find(fullText)?.groupValues?.get(1)?.toIntOrNull()
            val parts = fullText.split(" ", limit = 2)
            val title = parts.getOrNull(0).orEmpty()
            val desc = parts.getOrNull(1).orEmpty().replace(Regex("""\s*\d+\s*部作品$"""), "").trim()
            if (title.isNotEmpty()) {
                result += TopicItem(id = tid, title = title, description = desc, workCount = count, cover = cover)
            }
        }
        result
    }

    suspend fun getTopicDetail(topicId: Int, page: Int = 1, forceRefresh: Boolean = false): TopicDetail = withContext(Dispatchers.IO) {
        val key = "${topicId}_$page"
        if (!forceRefresh) {
            topicDetailCache[key]?.let { entry ->
                if (System.currentTimeMillis() - entry.at < 10 * 60_000L) return@withContext entry.data
            }
        }
        val (code, html) = httpGet("/topic/detail/$topicId/$page")
        require(code == 200) { "专题详情加载失败: HTTP $code" }
        val doc = Jsoup.parse(html, BASE)
        val title = doc.selectFirst("h1")?.text()?.trim().orEmpty()
        val desc = doc.selectFirst("meta[name=description]")?.attr("content").orEmpty()
        val items = parsePosterCards(doc)
        val pages = Regex("""href="/topic/detail/$topicId/(\d+)"""").findAll(html)
            .map { it.groupValues[1].toInt() }.toList()
        val res = TopicDetail(
            id = topicId,
            title = title,
            description = desc,
            page = page,
            totalPages = pages.maxOrNull() ?: page,
            items = items,
        )
        topicDetailCache[key] = CacheEntry(res, System.currentTimeMillis())
        res
    }

    // -------------------------------------------------------------------------
    // 11. 资讯列表 GET /news/0/{page} & 资讯详情 GET /newsdetail/{nid}
    // -------------------------------------------------------------------------
    suspend fun getNewsList(catId: Int = 0, page: Int = 1): List<NewsItem> = withContext(Dispatchers.IO) {
        val (code, html) = httpGet("/news/$catId/$page")
        require(code == 200) { "资讯加载失败: HTTP $code" }
        val doc = Jsoup.parse(html, BASE)
        val map = LinkedHashMap<Int, NewsItem>()
        for (a in doc.select("a[href^=/newsdetail/]")) {
            val nid = Regex("""/newsdetail/(\d+)""").find(a.attr("href"))?.groupValues?.get(1)?.toIntOrNull() ?: continue
            val cur = map.getOrPut(nid) { NewsItem(nid, "", null, "", "") }
            val txt = a.text().trim()
            val img = a.selectFirst("img")
            val cover = absUrl(img?.attr("data-original")?.takeIf { it.isNotBlank() } ?: img?.attr("src").orEmpty())
            val views = Regex("""(\d+)\s*阅读""").find(txt)?.groupValues?.get(1)?.toIntOrNull()
            val pub = Regex("""(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2})""").find(txt)?.groupValues?.get(1)
            val newTitle = if (txt.isNotEmpty() && views == null && pub == null && txt.length > cur.title.length) txt else cur.title
            map[nid] = cur.copy(
                title = newTitle,
                views = views ?: cur.views,
                publishedAt = pub ?: cur.publishedAt,
                cover = cover.ifBlank { cur.cover },
            )
        }
        map.values.filter { it.title.isNotBlank() }
    }

    suspend fun getNewsDetail(newsId: Int, forceRefresh: Boolean = false): NewsDetail = withContext(Dispatchers.IO) {
        if (!forceRefresh) {
            newsDetailCache[newsId]?.let { entry ->
                if (System.currentTimeMillis() - entry.at < 10 * 60_000L) return@withContext entry.data
            }
        }
        val (code, html) = httpGet("/newsdetail/$newsId")
        require(code == 200) { "资讯详情加载失败: HTTP $code" }
        val doc = Jsoup.parse(html, BASE)
        val title = doc.selectFirst("h1")?.text()?.trim().orEmpty()
        val pub = Regex("""(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2})""").find(html)?.groupValues?.get(1).orEmpty()
        val art = doc.selectFirst(".mo-word-info") ?: doc.body()
        val paragraphs = art.select("p, h2, h3").map { it.text().trim() }.filter { it.length > 4 }.distinct()
        val seen = HashSet<Int>()
        val mentioned = mutableListOf<AnimeCard>()
        for (a in art.select("a[href^=/v/]")) {
            val (vid, cid, _) = parseIds(a.attr("href"))
            if (vid == null || cid == null || !seen.add(vid)) continue
            val img = a.selectFirst("img")
            val cover = absUrl(img?.attr("src"))
            val vTitle = img?.attr("alt")?.takeIf { it.isNotBlank() } ?: a.text().trim()
            mentioned += AnimeCard(
                id = vid,
                categoryId = cid,
                categoryName = SiteConstants.CATEGORY_MAP[cid].orEmpty(),
                title = vTitle,
                cover = cover,
                coverFallback = coverFallback(cover),
            )
        }
        val res = NewsDetail(id = newsId, title = title, publishedAt = pub, paragraphs = paragraphs, mentionedVods = mentioned)
        newsDetailCache[newsId] = CacheEntry(res, System.currentTimeMillis())
        res
    }
}
