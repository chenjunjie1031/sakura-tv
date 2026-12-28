# 樱花动漫（yhdmtv.cc）全站 API 完整解析规范

本文档针对 `https://www.yhdmtv.cc/` 完成全站协议与前端脚本逆向分析，适用于 Android 番剧 App（Kotlin + OkHttp/Retrofit + Media3 ExoPlayer）直接对接，或通过配套的 `server.py` 网关统一暴露 JSON REST API。

---

## 1. 站点基础与高可用域名

从站点 Service Worker（`/iyplayer/sw.js`）提取的官方主备域名配置：

| 用途 | 地址 |
| :--- | :--- |
| 主站域名 | `https://www.yhdmtv.cc` |
| 备用镜像 | `https://www.yhdmtv.xyz`、`https://www.yhdmtv.org` |
| 永久发布页 | `https://www.yhdmtv.net/` |

### 通用请求头建议

```http
User-Agent: Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36
Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8
Accept-Language: zh-CN,zh;q=0.9
Referer: https://www.yhdmtv.cc/
```

> 注意：请求 `/v/*`、`/p/*` 等受保护 HTML 页面时，不要发送 `Accept: */*`（会触发 456 拦截），需带标准浏览器 `Accept`；JSON 接口使用 `Accept: application/json`。

---

## 2. 核心反爬与加密机制（必读）

整站存在 **两套独立保护机制**，都已完整还原为纯算法：

### 2.1 页面级反爬盾：`/_guard/auto.js`（仅作用于 `/v/*` 与 `/p/*`）

首次请求详情页 `/v/{vodId}/{catId}` 或播放页 `/p/{vodId}/{catId}/{epId}` 时，服务器返回 200 状态码，带响应头与挑战 HTML：

```http
Set-Cookie: guard=8be4801cXKsK652081747; path=/;
```

```html
<script>window["__ccpow"]={s:"395f11b9458e",c:"b5e4983d8bf9545d",b:4,t:10};</script>
<script src="/_guard/auto.js"></script>
```

客户端只需算出两个 Cookie 并与 `guard` 一起带回，即可放行；**一次过盾后整个会话可长期复用，后续切集、查详情均无需重复计算**。

1. **`guardret` 计算公式（RC4 + Base64）**：
   - `key = guard.substring(0, 8)`（前 8 字符）
   - `num = guard.substring(12).toLong(10)`（第 12 位起的十进制数）
   - `plaintext = (num * 2 + 16).toString()`
   - `guardret = Base64.encode(RC4(plaintext, key))`
2. **`guardpow` 计算公式（SHA-256 PoW, `bits-v2`）**：
   - `targetBits = 15 + b`（当前站点 `b = 4`，即前导 `19` 个 0 比特，Android/Kotlin 单核约 100~300ms、多线程几十毫秒）
   - 从 `nonce = 0` 开始递增，寻找满足 `leadingZeroBits(SHA256(s + c + nonce)) >= targetBits` 的最小整数
   - `guardpow = if (c.isNotEmpty()) "$c.$nonce" else "$nonce"`
3. **重发请求携带 Cookie**：
   ```http
   Cookie: guard=<guard>; guardret=<guardret>; guardpow=<guardpow>
   ```

### 2.2 播放链路防蜜罐与解密脚本：`window.__iyk`（每日动态轮换）

在任意播放页 `/p/{vodId}/{catId}/{epId}` 的 HTML 中内联两段关键脚本：
1. `var Iyplayer = { ... };` —— 当前剧集的所有线路配置 `sources`、当日编号 `d`（`floor((nowMs + 8h) / 86400000)`）、动态令牌 `x`。
2. `(function(_yk){ ... _yk.__iyk = { d: 20814, ok: function(s){...}, dec: function(enc, s, id){...} }; })(window);`

站长每天自动重新生成一份新的 `window.__iyk`（随机变量名、随机 32 位位运算组合、随机种子、随机乘数与模数）：
- **`__iyk.ok(source.s)`**：校验 `Iyplayer.sources` 中哪些是真源。返回 `false` 的是蜜罐假源（请求 `/openapi/playline/{id}` 会返回 400 `"播放线路数据不存在"`）。
- **`__iyk.dec(data.enc, source.s, source.id)`**：当 `/openapi/playline/{id}` 返回加密字段 `data.enc` 时，用流密码将其解密为真实 `m3u8` 直链。

**Android 端稳定适配方案（二选一）**：
- **方案 A（推荐，零 JS 引擎依赖）**：照搬 [yhdmtv_api.py](file:///e:/code-project/PythonProject/樱花TV/yhdmtv_api.py) 中的 `IykRuntime._try_parse_native()`，用 ~60 行 Kotlin 正则解析出当日 `mix_ops`、`seed`、`ok_shift/mod/rem`、`dec_shift`，纯 JVM 原生执行，每天自动适配无需发版。
- **方案 B**：引入轻量 `quickjs-android`（~300KB），直接把扣出的 `<script>` 丢给 QuickJS 执行 `window.__iyk.ok(s)` 与 `window.__iyk.dec(enc, s, id)`。

---

## 3. 全站接口总览

站点共有 **3 个原生纯 JSON 接口** + **8 个 SSR HTML 解析接口**（所有 SSR 接口均已在 `yhdmtv_api.py` 与 `server.py` 封装为标准 JSON）。

| 模块 | 源站路径 | 响应类型 | 是否需过盾 | `server.py` 网关路径 |
| :--- | :--- | :---: | :---: | :--- |
| 搜索（原生 JSON） | `GET /om-search/api?q={kw}&page={page}` | JSON | 否 | `GET /api/search?q={kw}&page={page}` |
| 获取播放票据 | `GET /openapi/playline/0` | JSON | 否 | （内部自动维护） |
| 获取真实播放流 | `GET /openapi/playline/{sourceId}?pt=...&e=...&s=...&d=...` | JSON | 否 | `GET /api/play?id={vid}&category_id={cid}&episode_id={eid}` |
| 轻量切集（原生 JSON） | `GET /p/{vodId}/{catId}/{epId}?iy_episode=1` | JSON | 是 | `GET /api/episode?id={vid}&category_id={cid}&episode_id={eid}` |
| 首页（Banner/分区/热词） | `GET /` | HTML | 否 | `GET /api/home` |
| 今日更新 | `GET /vod/todayup/{page}` | HTML | 否 | `GET /api/today?page={page}` |
| 分类/年份筛选列表 | `GET /vod/{page}/{catId}/0/{yearId}/0/0/0/0` | HTML | 否 | `GET /api/vod?category_id={cid}&year_id={yid}&page={page}` |
| 动漫详情与全量选集 | `GET /v/{vodId}/{catId}` | HTML + JSON-LD | 是 | `GET /api/detail?id={vid}&category_id={cid}` |
| 播放页（首次拿 `__iyk`） | `GET /p/{vodId}/{catId}/{epId}` | HTML + JS | 是 | `GET /api/play?id={vid}&category_id={cid}&episode_id={eid}` |
| 动漫热榜 | `GET /rank/{type}/{sub}` | HTML | 否 | `GET /api/rank?type=1&sub=0` |
| 专题列表 / 专题详情 | `GET /topic/{page}` / `GET /topic/detail/{tid}/{page}` | HTML | 否 | `GET /api/topics` / `GET /api/topic?id={tid}` |
| 资讯列表 / 资讯详情 | `GET /news/{catId}/{page}` / `GET /newsdetail/{nid}` | HTML | 否 | `GET /api/news` / `GET /api/news/detail?id={nid}` |
| M3U8 去广告代理 | 客户端拉取源 m3u8 后清洗 | M3U8 | 否 | `GET /api/m3u8/clean?url={encoded}` |

---

## 4. 逐接口详细协议

### 4.1 原生搜索接口（强烈推荐直接用）

- **URL**：`GET https://www.yhdmtv.cc/om-search/api?q={keyword}&page={page}`
- **Header**：`Accept: application/json`
- **返回示例**：

```json
{
  "q": "凡人修仙传",
  "page": 1,
  "size": 20,
  "total": 9,
  "loose": false,
  "ms": 5,
  "hits": [
    {
      "id": 1987,
      "title": "凡人修仙传",
      "cat": 1,
      "cat_name": "国产动漫",
      "note": "更新至第206集",
      "year": "2020",
      "region": "大陆",
      "intro": "《凡人修仙传》讲述出身贫寒的少年韩立踏上修仙之路的故事...",
      "pic": "https://snzypic.vip/upload/vod/20230911-1/c487e7609dd0c893b889e9eb1b06be13.jpg"
    }
  ]
}
```

- **跳转规则**：详情页 `/v/{hit.id}/{hit.cat}`，播放第一集 `/p/{hit.id}/{hit.cat}/0`。

---

### 4.2 播放票据与真实流地址解析（核心播放链路）

完整播放一集的标准 4 步流程：

1. **拿剧集配置与当日 `__iyk`**：
   - 首次进入播放页：`GET /p/{vodId}/{catId}/{epId}`（带 guard Cookie），提取 `var Iyplayer = {...};` 和内联 `__iyk` 脚本。
   - 同一天内切换其他集数：直接请求轻量 JSON 接口 `GET /p/{vodId}/{catId}/{epId}?iy_episode=1`（`Accept: application/json`，带 guard Cookie），直接返回：
     ```json
     {
       "player": {
         "d": 20814,
         "id": 22283372,
         "name": "第02集",
         "next": 22283373,
         "nextUrl": "/p/1064772/153/22283373",
         "x": "tqps9e",
         "sources": [
           {"id": 22283372, "label": "蓝光 1080P", "q": 1080, "menu": true, "s": "626ba3080d6e8a8e65c420", "h": "1nr28fa"},
           {"id": 22738280, "label": "蓝光 1080P 备用", "q": 1080, "menu": true, "s": "118a9efcfef0778e3fb00a", "h": "b7v3fk", "k": 583, "p": true}
         ]
       },
       "previousUrl": "/p/1064772/153/22283367",
       "previousName": "第01集",
       "nextUrl": "/p/1064772/153/22283373",
       "nextName": "第03集"
     }
     ```
2. **过滤蜜罐源**：
   遍历 `player.sources`，仅保留 `__iyk.ok(src.s) == true` 的线路。
3. **获取播放票据 `pt`**（缓存 8 分钟，有效期 10 分钟）：
   - `GET https://www.yhdmtv.cc/openapi/playline/0`
   - 响应：`{"t": "17983817974f17dbe334cfcd084ad6c4438ce94c9f034d3e44"}`
4. **换取真实 `m3u8` 播放地址**：
   - `GET https://www.yhdmtv.cc/openapi/playline/{src.id}?pt={t}&{x或e}={player.x}&s={src.s}&d={__iyk.d}`
     - 参数名规则：`player.x` 为数字时用 `x=`，为字符串时用 `e=`。
     - 若返回 `HTTP 428`，强制重新请求 `/openapi/playline/0` 刷新 `pt` 后重试一次。
   - 响应示例：
     ```json
     {
       "code": 0,
       "msg": "ok",
       "data": {
         "id": 22283457,
         "name": "第01集",
         "url": "https://v13.rstu6.com/202610/20/z5hd0Q8pyY27/video/index.m3u8"
       },
       "info": {
         "id": 22283457,
         "videoLineID": 1818514,
         "videoID": 1064772,
         "name": "第01集",
         "sort": 1,
         "file": "https://v13.rstu6.com/202610/20/z5hd0Q8pyY27/video/index.m3u8",
         "tag": "snm3u8"
       }
     }
     ```
   - 密文兼容：若返回 `data.enc` 而不是 `data.url`，调用 `__iyk.dec(data.enc, src.s, src.id)` 还原明文 `m3u8` URL。

### 4.3 常见云盘线路特征与 ExoPlayer 容灾策略

实测多条线路表现如下：

| `info.tag` | 源站域名示例 | 防盗链 | 特性与建议 |
| :--- | :--- | :--- | :--- |
| `snm3u8` | `v13.rstu6.com` | 无 | 1080P 主/子 m3u8，无 Referer 直接秒播 |
| `modum3u8` | `play.modujx17.com` | 无 | 1080P 稳定高速，无 Referer 直接秒播 |
| `hnm3u8` | `hn.bfvvs.com` / `hnts.ymuuy.com:65` | 无 | AES-128 加密 HLS（自带 `enc.key`，ExoPlayer 原生自动解密播放） |
| `lzm3u8` | `v.lzcdn31.com` | 无 | 个别旧/热源偶发 404，需自动切下一条源 |
| `ffm3u8` | `svip.feifei-play.com` | 部分 403/插播广告 | 如遇到 403 自动跳下一条；若可播建议过 `strip_m3u8_ads` 去除 17~26s 插播广告 |

**Android ExoPlayer 最佳实践**：
- 按 `sources` 顺序尝试播放，监听 `Player.Listener.onPlayerError`（403/404/超时）自动切换到下一条有效源，实现与官网一致的无感切源。
- 播放图片与视频切片时均设置 `no-referrer`（不发 `Referer`）兼容性最好。

---

### 4.4 分类与年份枚举表

路由模板：`GET /vod/{page}/{category_id}/0/{year_id}/0/0/0/0`

#### 分类 ID（`category_id`）

| `category_id` | 名称 |
| :---: | :--- |
| `1` | 国产动漫 |
| `153` | 日韩动漫 |
| `154` | 欧美动漫 |
| `155` | 动画电影 |
| `156` | 港台动漫 |
| `157` | 海外动漫 |
| `523` | 动漫短剧 |
| `364` | 综合 |

#### 年份 ID（`year_id`）

| `year_id` | 年份 | `year_id` | 年份 |
| :---: | :--- | :---: | :--- |
| `0` | 全部 | `9` | 2017 |
| `80` | 2026 | `10` | 2016 |
| `72` | 2025 | `11` | 2015 |
| `2` | 2024 | `12` | 2014 |
| `3` | 2023 | `13` | 2013 |
| `4` | 2022 | `14` | 2012 |
| `5` | 2021 | `15` | 2011 |
| `6` | 2020 | `16` | 2010 |
| `7` | 2019 | `81` | 更早 |
| `8` | 2018 | | |

---

### 4.5 其余 SSR 页面 DOM 提取规则

- **首页 `GET /`**：
  - 轮播图：`.swiper-big .swiper-slide`（背景图 `data-bg` 或 `style` 中的 `url(...)`，标题 `.om-hero-title a`，简介 `.om-hero-desc`，播放链接 `.om-play`，详情链接 `.om-info`）
  - 搜索热词：`.search-tag a`
  - 分区模块：按 `.module-title` 切分，卡片选择器 `a.module-poster-item`（`href` 含 `/p/{vodId}/{catId}/0`，封面 `img[data-original]`，更新状态 `.module-item-note`，更新时间戳 `.om-upd[data-t]`）
- **今日更新 `GET /vod/todayup/{page}`**：卡片选择器同首页 `a.module-poster-item`。
- **详情页 `GET /v/{vodId}/{catId}`**（需过盾）：
  - 基础信息：优先解析 `<script type="application/ld+json">` 中的 `TVSeries` + `.module-info-heading h1` + `.module-info-item`（导演、主演、更新、集数、豆瓣）
  - 选集与多线路：标签 `.module-tab-item` 对应每个 `.module-play-list-content`，内含 `a.module-play-list-link`（`href="/p/{vodId}/{catId}/{episodeId}"`，页面默认倒序，解析后 `reverse()` 即为正序第 1 集到最新集）
- **热榜 `GET /rank/1/0`**：卡片 `.module-card-item`，排名 `.module-item-top`，热度说明 `.om-rank-why`。
- **专题 `GET /topic/{page}` / `GET /topic/detail/{topicId}/{page}`**：专题链接 `a[href^="/topic/detail/"]`，详情页番剧列表使用 `a.module-poster-item`。
- **资讯 `GET /news/0/{page}` / `GET /newsdetail/{newsId}`**：条目链接 `a[href^="/newsdetail/"]`，详情正文提取 `<h1>` 与正文段落 `<p>` 及文中推荐作品链接 `/v/{id}/{cat}`。

---

### 4.6 封面图兜底规则（Glide / Coil 必加）

站内部分相对路径封面为 `/cover/{id}-{8位hex}.jpg`：
- 图片请求需不带 `Referer`（`referrerpolicy="no-referrer"`）。
- 如果某张 `/cover/{id}-{hex}.jpg` 返回 404，将其中的 8 位 hex 替换为 `ffffffff`（即 `/cover/{id}-ffffffff.jpg`）重试，即可命中站内兜底封面图。

---

## 5. 快速启动与 Android 接入方式

### 方式一：运行本仓库 Python 网关（推荐毕业设计，省去移动端逆向与维护成本）

```bash
python server.py --host 0.0.0.0 --port 8080
```

Android 端（Retrofit）直接配置 `baseUrl("http://<你的服务器或局域网IP>:8080/")`，调用 `/api/home`、`/api/search`、`/api/vod`、`/api/detail`、`/api/play` 即可拿到结构化 JSON 和可直接播放的 `m3u8` 列表；若需要过滤插播广告，可直接把 `http://<IP>:8080/api/m3u8/clean?url=<URLEncode(m3u8)>` 喂给 ExoPlayer。

### 方式二：纯 Android 端直连（无后端服务器）

1. 用 OkHttp 自定义 `CookieJar` + `Interceptor` 实现第 2.1 节的 `guardret`（RC4）+ `guardpow`（SHA-256 PoW）自动拦截重试。
2. 搜索直接调 `/om-search/api`，列表/首页/详情用 `Jsoup` 按第 4.5 节选择器解析。
3. 播放页按第 2.2 节扣出 `Iyplayer` 与 `__iyk` 脚本，调 `/openapi/playline/0` + `/openapi/playline/{id}` 解出 `m3u8` 喂给 `Media3 ExoPlayer`（带多源失败自动切换）。
