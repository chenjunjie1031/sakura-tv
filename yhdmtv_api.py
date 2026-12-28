"""
樱花动漫 (https://www.yhdmtv.cc/) 全站接口解析 SDK
零第三方依赖（仅使用 Python 标准库），可直接运行或作为 Android 端后端代理 / Kotlin 移植参考。

覆盖能力：
1. 自动过盾：/_guard/auto.js 双 Cookie 校验（guardret RC4 + guardpow SHA-256 PoW），会话内自动复用
2. 每日动态脚本 window.__iyk 通用解析器（不硬编码每日常量，自动适配轮换）
3. 全部业务接口：首页、今日更新、分类筛选、原生 JSON 搜索、动漫详情、播放页配置、原生 JSON 切集、
   播放票据、播放线路真实 m3u8 解析与解密、热榜、专题列表/详情、资讯列表/详情、m3u8 插播广告清理
"""

from __future__ import annotations

import base64
import gzip
import hashlib
import html as html_lib
import json
import re
import ssl
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional, Tuple


BASE_URL = "https://www.yhdmtv.cc"
MIRROR_HOSTS = ["www.yhdmtv.cc", "www.yhdmtv.xyz", "www.yhdmtv.org"]
PERMANENT_HOME = "https://www.yhdmtv.net/"

DEFAULT_UA = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
    "AppleWebKit/537.36 (KHTML, like Gecko) "
    "Chrome/126.0.0.0 Safari/537.36"
)

# 分类 ID 枚举（/vod/{page}/{category_id}/0/{year_id}/0/0/0/0）
CATEGORIES: Dict[int, str] = {
    1: "国产动漫",
    153: "日韩动漫",
    154: "欧美动漫",
    155: "动画电影",
    156: "港台动漫",
    157: "海外动漫",
    523: "动漫短剧",
    364: "综合",
}

# 年份 ID 枚举（/vod/{page}/{category_id}/0/{year_id}/0/0/0/0）
YEARS: Dict[int, str] = {
    0: "全部",
    80: "2026",
    72: "2025",
    2: "2024",
    3: "2023",
    4: "2022",
    5: "2021",
    6: "2020",
    7: "2019",
    8: "2018",
    9: "2017",
    10: "2016",
    11: "2015",
    12: "2014",
    13: "2013",
    14: "2012",
    15: "2011",
    16: "2010",
    81: "更早",
}


# =============================================================================
# 工具函数：文本清理、URL 补全、封面兜底
# =============================================================================

def strip_tags(raw: str) -> str:
    if not raw:
        return ""
    text = re.sub(r"<script[^>]*>.*?</script>", " ", raw, flags=re.S | re.I)
    text = re.sub(r"<style[^>]*>.*?</style>", " ", text, flags=re.S | re.I)
    text = re.sub(r"<[^>]+>", " ", text)
    return re.sub(r"\s+", " ", html_lib.unescape(text)).strip()


def abs_url(url: str, base_url: str = BASE_URL) -> str:
    if not url:
        return ""
    url = html_lib.unescape(url.strip())
    if url.startswith(("http://", "https://")):
        return url
    if url.startswith("//"):
        return "https:" + url
    return urllib.parse.urljoin(base_url.rstrip("/") + "/", url)


def cover_fallback_url(cover_url: str) -> str:
    """
    站点封面图兜底规则（源自页面内联脚本）：
    当 /cover/{id}-{8位hex}.jpg 返回 404 时，替换为 /cover/{id}-ffffffff.jpg
    """
    return re.sub(
        r"(/cover/[an]?\d+-)(?!f{8}|0{8})[0-9a-f]{8}(\.jpg)",
        r"\1ffffffff\2",
        cover_url,
    )


def parse_vod_ids_from_path(path: str) -> Tuple[Optional[int], Optional[int], Optional[int]]:
    """
    从 /p/{vod_id}/{cat_id}/{ep_id} 或 /v/{vod_id}/{cat_id} 提取数字 ID。
    返回 (vod_id, cat_id, ep_id)
    """
    m = re.search(r"/p/(\d+)/(\d+)/(\d+)", path or "")
    if m:
        return int(m.group(1)), int(m.group(2)), int(m.group(3))
    m = re.search(r"/v/(\d+)/(\d+)", path or "")
    if m:
        return int(m.group(1)), int(m.group(2)), None
    return None, None, None


# =============================================================================
# 反爬盾解算：/_guard/auto.js (guardret RC4 + guardpow SHA-256 PoW)
# =============================================================================

def _rc4(data: str, key: str) -> bytes:
    s = list(range(256))
    j = 0
    kb = [ord(c) for c in key]
    kl = len(kb)
    for i in range(256):
        j = (j + s[i] + kb[i % kl]) & 0xFF
        s[i], s[j] = s[j], s[i]
    i = j = 0
    out = bytearray()
    for ch in data:
        i = (i + 1) & 0xFF
        j = (j + s[i]) & 0xFF
        s[i], s[j] = s[j], s[i]
        out.append(ord(ch) ^ s[(s[i] + s[j]) & 0xFF])
    return bytes(out)


def compute_guardret(guard_cookie: str) -> str:
    """
    还原 /_guard/auto.js 中的 computeGuardret(guard):
      key = guard[0:8]
      num = int(guard[12:], 10)
      guardret = base64(rc4(str(num * 2 + 16), key))
    """
    key = guard_cookie[:8]
    num = int(guard_cookie[12:], 10)
    return base64.b64encode(_rc4(str(num * 2 + 16), key)).decode("ascii")


def solve_guardpow(seed: str, challenge: str, bits: int, max_nonce: int = 50_000_000) -> int:
    """
    还原 /_guard/auto.js 中的 PoW 算力验证（bits-v2）：
      target_bits = 15 + bits
      寻找最小非负整数 nonce，使 sha256(seed + challenge + str(nonce)) 前导 0 比特数 >= target_bits
    """
    target_bits = 15 + bits
    prefix = (seed + challenge).encode("utf-8")
    full_zero_bytes = target_bits // 8
    rem_bits = target_bits % 8
    mask = ((0xFF << (8 - rem_bits)) & 0xFF) if rem_bits else 0

    nonce = 0
    sha256 = hashlib.sha256
    while nonce < max_nonce:
        digest = sha256(prefix + str(nonce).encode("ascii")).digest()
        ok = True
        for i in range(full_zero_bytes):
            if digest[i] != 0:
                ok = False
                break
        if ok and (rem_bits == 0 or (digest[full_zero_bytes] & mask) == 0):
            return nonce
        nonce += 1
    raise RuntimeError(f"PoW 未在 {max_nonce} 次内解出 (target_bits={target_bits})")


# =============================================================================
# 每日动态脚本 window.__iyk 通用解析执行器（免硬编码，免外部依赖）
# =============================================================================

@dataclass
class IykRuntime:
    """
    通用解析并执行播放页内联的 window.__iyk 脚本：
      - d: 北京时间天数编号 floor((ts_ms + 8h) / 86400000)
      - ok(s): 判断 source 是否为真实线路（过滤蜜罐假源）
      - dec(enc, s, sid): 解密 /openapi/playline/{id} 返回的 data.enc 密文直链
    """
    raw_script: str
    d: int
    seed: int = 0
    mix_ops: List[Tuple[str, Any]] = field(default_factory=list)
    ok_shift: int = 0
    ok_mod: int = 1
    ok_rem: int = 0
    dec_shift: int = 0
    native_parsed: bool = False

    @classmethod
    def from_html(cls, play_html: str) -> Optional["IykRuntime"]:
        for m in re.finditer(r"<script[^>]*>(.*?)</script>", play_html, re.S | re.I):
            body = m.group(1).strip()
            if ".__iyk=" in body or ".__iyk =" in body:
                return cls.from_script(body)
        return None

    @classmethod
    def from_script(cls, script: str) -> "IykRuntime":
        d_m = re.search(r"\bd\s*:\s*(\d+)", script)
        d_val = int(d_m.group(1)) if d_m else 0
        rt = cls(raw_script=script, d=d_val)
        rt._try_parse_native()
        return rt

    def _try_parse_native(self) -> None:
        s = self.raw_script
        # 1. 提取 mix(v, q) 函数体（脚本中第一个 function）
        m_mix = re.search(r"function\s+([a-zA-Z0-9_$]+)\s*\(\s*([a-zA-Z0-9_$]+)\s*,\s*([a-zA-Z0-9_$]+)\s*\)\s*\{([^}]+)\}", s)
        # 2. 提取 hash(str) 函数体（第二个 function）
        m_hash = re.search(r"function\s+([a-zA-Z0-9_$]+)\s*\(\s*([a-zA-Z0-9_$]+)\s*\)\s*\{([^}]+)\}", s)
        # 3. 提取 ok / dec 定义
        m_ok = re.search(r"ok\s*:\s*function\s*\([^)]*\)\s*\{return\s+([^}]+)\}", s)
        m_dec = re.search(r"dec\s*:\s*function\s*\([^)]*\)\s*\{([^}]+)\}", s)
        if not (m_mix and m_hash and m_ok and m_dec):
            return

        v_var, q_var, mix_body = m_mix.group(2), m_mix.group(3), m_mix.group(4)
        ops: List[Tuple[str, Any]] = []
        stmts = [st.strip() for st in mix_body.split(";") if st.strip() and not st.strip().startswith("return")]
        for st in stmts:
            # v = (v ^ q) >>> 0
            if re.fullmatch(rf"{re.escape(v_var)}=\({re.escape(v_var)}\^{re.escape(q_var)}\)>>>0", st):
                ops.append(("xor_q", None))
            # v = (v + q) >>> 0
            elif re.fullmatch(rf"{re.escape(v_var)}=\({re.escape(v_var)}\+{re.escape(q_var)}\)>>>0", st):
                ops.append(("add_q", None))
            # v = (v ^ (v >>> N)) >>> 0
            elif m := re.fullmatch(rf"{re.escape(v_var)}=\({re.escape(v_var)}\^\({re.escape(v_var)}>>>(\d+)\)\)>>>0", st):
                ops.append(("xor_ushr", int(m.group(1))))
            # v = (v ^ (v << N)) >>> 0
            elif m := re.fullmatch(rf"{re.escape(v_var)}=\({re.escape(v_var)}\^\({re.escape(v_var)}<<(\d+)\)\)>>>0", st):
                ops.append(("xor_shl", int(m.group(1))))
            # v = ((v << A) | (v >>> B)) >>> 0  (rotl)
            elif m := re.fullmatch(rf"{re.escape(v_var)}=\(\({re.escape(v_var)}<<(\d+)\)\|\({re.escape(v_var)}>>>(\d+)\)\)>>>0", st):
                ops.append(("rotl", (int(m.group(1)), int(m.group(2)))))
            # v = ((v >>> A) | (v << B)) >>> 0  (rotr)
            elif m := re.fullmatch(rf"{re.escape(v_var)}=\(\({re.escape(v_var)}>>>(\d+)\)\|\({re.escape(v_var)}<<(\d+)\)\)>>>0", st):
                ops.append(("rotr", (int(m.group(1)), int(m.group(2)))))
            # v = Math.imul(v, K) >>> 0
            elif m := re.fullmatch(rf"{re.escape(v_var)}=Math\.imul\({re.escape(v_var)},(-?\d+)\)>>>0", st):
                ops.append(("imul", int(m.group(1)) & 0xFFFFFFFF))
            # v = (v + K) >>> 0
            elif m := re.fullmatch(rf"{re.escape(v_var)}=\({re.escape(v_var)}\+(-?\d+)\)>>>0", st):
                ops.append(("add_k", int(m.group(1)) & 0xFFFFFFFF))
            # v = (v ^ K) >>> 0
            elif m := re.fullmatch(rf"{re.escape(v_var)}=\({re.escape(v_var)}\^(-?\d+)\)>>>0", st):
                ops.append(("xor_k", int(m.group(1)) & 0xFFFFFFFF))
            else:
                # 发现未知算子，放弃纯 Python 解析，交由 Node 兜底
                return

        m_seed = re.search(r"var\s+[a-zA-Z0-9_$]+\s*=\s*(\d+)", m_hash.group(3))
        if not m_seed:
            return

        ok_expr = m_ok.group(1).strip()
        m_ok_expr = re.search(r"(?:>>>(\d+)\)?)?\s*%\s*(\d+)\s*===\s*(\d+)", ok_expr)
        if not m_ok_expr:
            return

        dec_body = m_dec.group(1)
        m_dec_shift = re.search(r"\^\(\([a-zA-Z0-9_$]+>>>(\d+)\)&255\)", dec_body)
        if not m_dec_shift:
            if re.search(r"\^\([a-zA-Z0-9_$]+&255\)", dec_body):
                dec_shift = 0
            else:
                return
        else:
            dec_shift = int(m_dec_shift.group(1))

        self.seed = int(m_seed.group(1)) & 0xFFFFFFFF
        self.mix_ops = ops
        self.ok_shift = int(m_ok_expr.group(1)) if m_ok_expr.group(1) else 0
        self.ok_mod = int(m_ok_expr.group(2))
        self.ok_rem = int(m_ok_expr.group(3))
        self.dec_shift = dec_shift
        self.native_parsed = True

    def _mix(self, v: int, q: int) -> int:
        v &= 0xFFFFFFFF
        q &= 0xFFFFFFFF
        for op, arg in self.mix_ops:
            if op == "xor_q":
                v = (v ^ q) & 0xFFFFFFFF
            elif op == "add_q":
                v = (v + q) & 0xFFFFFFFF
            elif op == "xor_ushr":
                v = (v ^ (v >> arg)) & 0xFFFFFFFF
            elif op == "xor_shl":
                v = (v ^ ((v << arg) & 0xFFFFFFFF)) & 0xFFFFFFFF
            elif op == "rotl":
                a, b = arg
                v = (((v << a) & 0xFFFFFFFF) | (v >> b)) & 0xFFFFFFFF
            elif op == "rotr":
                a, b = arg
                v = ((v >> a) | ((v << b) & 0xFFFFFFFF)) & 0xFFFFFFFF
            elif op == "imul":
                v = (v * arg) & 0xFFFFFFFF
            elif op == "add_k":
                v = (v + arg) & 0xFFFFFFFF
            elif op == "xor_k":
                v = (v ^ arg) & 0xFFFFFFFF
        return v

    def _hash(self, text: str) -> int:
        v = self.seed
        for ch in text:
            v = self._mix(v, ord(ch) & 0xFF)
        return v

    def _run_node(self, expr: str) -> Any:
        js = (
            "const window = {};\n"
            + self.raw_script
            + f"\nconsole.log(JSON.stringify({expr}));\n"
        )
        res = subprocess.run(
            ["node", "-e", js],
            capture_output=True,
            text=True,
            timeout=5,
            check=True,
        )
        return json.loads(res.stdout.strip())

    def ok(self, s: str) -> bool:
        if self.native_parsed:
            return ((self._hash(str(s)) >> self.ok_shift) % self.ok_mod) == self.ok_rem
        return bool(self._run_node(f"window.__iyk.ok({json.dumps(str(s))})"))

    def dec(self, enc: str, s: str, sid: Any) -> str:
        if self.native_parsed:
            raw = base64.b64decode(enc)
            v = self._hash(str(s) + str(sid))
            out = bytearray()
            for idx, b in enumerate(raw):
                v = self._mix(v, idx & 0xFF)
                out.append(b ^ ((v >> self.dec_shift) & 0xFF))
            return out.decode("utf-8", errors="replace")
        return str(
            self._run_node(
                f"window.__iyk.dec({json.dumps(enc)}, {json.dumps(str(s))}, {json.dumps(sid)})"
            )
        )


# =============================================================================
# M3U8 插播广告切片清理（还原自 /iyplayer/iyplayer.js stripAds）
# =============================================================================

def strip_m3u8_ads(m3u8_text: str) -> str:
    """
    剔除部分线路（如非凡/部分采集源）在正片中通过 #EXT-X-DISCONTINUITY 插入的 10~60 秒广告切片块。
    支持：
    1. 异目录广告块检测（切片所在目录 != 正片主目录）
    2. 长视频中夹杂的孤立短块检测（两段 >=120s 正片之间夹杂的 10~60s 短块，且每块 <=30s & <=8 片）
    3. 帧率网格偏离检测（正片符合固定 fps 网格而短块偏离）
    安全兜底：如果待删除时长超过总时长 20%，保留原始列表避免误删。
    """
    lines = m3u8_text.splitlines()
    blocks: List[Dict[str, Any]] = [{"from": 0, "to": 0, "segs": []}]
    dur = 0.0
    for i, raw in enumerate(lines):
        l = raw.strip()
        if l.startswith("#EXT-X-DISCONTINUITY") and not l.startswith("#EXT-X-DISCONTINUITY-SEQUENCE"):
            blocks[-1]["to"] = i
            blocks.append({"from": i, "to": 0, "segs": []})
        elif l.startswith("#EXTINF:"):
            try:
                dur = float(l[8:].split(",", 1)[0])
            except ValueError:
                dur = 0.0
        elif l and not l.startswith("#"):
            blocks[-1]["segs"].append({"n": l, "d": dur})
            dur = 0.0
    blocks[-1]["to"] = len(lines)

    all_segs = [seg for b in blocks for seg in b["segs"]]
    total = sum(seg["d"] for seg in all_segs)
    if len(blocks) < 2 or total <= 0:
        return m3u8_text

    def dir_of(n: str) -> str:
        p = n.split("?", 1)[0]
        idx = p.rfind("/")
        return "" if idx < 0 else p[:idx]

    by_dir: Dict[str, float] = {}
    for seg in all_segs:
        d = dir_of(seg["n"])
        by_dir[d] = by_dir.get(d, 0.0) + seg["d"]
    main_dir = max(by_dir.items(), key=lambda x: x[1])[0]

    blen = [sum(seg["d"] for seg in b["segs"]) for b in blocks]
    long_sum = sum(l for l in blen if l >= 120)

    ad_blocks = set()
    # 规则 1：异目录短块（<= 90s 且完全不在主目录）
    for idx, b in enumerate(blocks):
        if idx == 0 or not b["segs"]:
            continue
        if blen[idx] <= 90 and all(dir_of(seg["n"]) != main_dir for seg in b["segs"]):
            ad_blocks.add(idx)

    # 规则 2：长视频中间夹杂的孤立广告短块
    if total >= 600 and long_sum >= total * 0.8:
        for x in range(len(blocks)):
            if not blocks[x]["segs"] or blen[x] < 120:
                continue
            run = []
            run_sum = 0.0
            ok_run = True
            y = x + 1
            while y < len(blocks):
                if not blocks[y]["segs"]:
                    y += 1
                    continue
                if blen[y] >= 120:
                    break
                if blen[y] > 30 or len(blocks[y]["segs"]) > 8:
                    ok_run = False
                    break
                run.append(y)
                run_sum += blen[y]
                y += 1
            if ok_run and run and y < len(blocks) and 10 <= run_sum <= 60:
                ad_blocks.update(run)

    if not ad_blocks:
        return m3u8_text

    removed_dur = sum(blen[idx] for idx in ad_blocks)
    if removed_dur > total * 0.2:
        return m3u8_text

    out_lines: List[str] = []
    for idx, b in enumerate(blocks):
        if idx in ad_blocks:
            continue
        out_lines.extend(lines[b["from"] : b["to"]])
    return "\n".join(out_lines) + "\n"


# =============================================================================
# 主客户端：YhdmtvClient
# =============================================================================

class YhdmtvClient:
    """
    樱花动漫全站接口客户端。
    内部自动维护：
    - guard / guardret / guardpow 会话 Cookie（解一次全程复用，过期自动重解）
    - 播放票据 pt（/openapi/playline/0，缓存 8 分钟，428 自动刷新）
    - 当日 window.__iyk 运行时缓存
    """

    def __init__(self, base_url: str = BASE_URL, timeout: int = 15, user_agent: str = DEFAULT_UA):
        self.base_url = base_url.rstrip("/")
        self.timeout = timeout
        self.user_agent = user_agent
        self.cookies: Dict[str, str] = {}
        self._ticket: str = ""
        self._ticket_at: float = 0.0
        self._iyk: Optional[IykRuntime] = None

        self._ssl_ctx = ssl.create_default_context()
        self._ssl_ctx.check_hostname = False
        self._ssl_ctx.verify_mode = ssl.CERT_NONE

    # -------------------------------------------------------------------------
    # 底层 HTTP 请求与自动过盾
    # -------------------------------------------------------------------------

    def _raw_get(
        self,
        url: str,
        accept: str = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
        referer: Optional[str] = None,
        extra_headers: Optional[Dict[str, str]] = None,
    ) -> Tuple[int, Dict[str, str], str]:
        full_url = url if url.startswith("http") else f"{self.base_url}{url}"
        headers = {
            "User-Agent": self.user_agent,
            "Accept": accept,
            "Accept-Language": "zh-CN,zh;q=0.9",
            "Accept-Encoding": "gzip",
        }
        if referer is not None:
            if referer:
                headers["Referer"] = referer
        else:
            headers["Referer"] = self.base_url + "/"
        if extra_headers:
            headers.update(extra_headers)
        if self.cookies and urllib.parse.urlparse(full_url).netloc == urllib.parse.urlparse(self.base_url).netloc:
            headers["Cookie"] = "; ".join(f"{k}={v}" for k, v in self.cookies.items())

        req = urllib.request.Request(full_url, headers=headers)
        try:
            with urllib.request.urlopen(req, context=self._ssl_ctx, timeout=self.timeout) as resp:
                self._absorb_cookies(resp.headers, full_url)
                raw = resp.read()
                if resp.headers.get("Content-Encoding", "").lower() == "gzip" or raw[:2] == b"\x1f\x8b":
                    raw = gzip.decompress(raw)
                return resp.status, dict(resp.headers), raw.decode("utf-8", errors="replace")
        except urllib.error.HTTPError as e:
            self._absorb_cookies(e.headers, full_url)
            raw = e.read()
            if e.headers.get("Content-Encoding", "").lower() == "gzip" or raw[:2] == b"\x1f\x8b":
                try:
                    raw = gzip.decompress(raw)
                except Exception:
                    pass
            return e.code, dict(e.headers), raw.decode("utf-8", errors="replace")

    def _absorb_cookies(self, headers: Any, url: str) -> None:
        if urllib.parse.urlparse(url).netloc != urllib.parse.urlparse(self.base_url).netloc:
            return
        sc_list = headers.get_all("Set-Cookie") if hasattr(headers, "get_all") else []
        for sc in sc_list or []:
            kv = sc.split(";", 1)[0]
            if "=" in kv:
                k, v = kv.split("=", 1)
                self.cookies[k.strip()] = v.strip()

    def _get(
        self,
        path_or_url: str,
        accept: str = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
        referer: Optional[str] = None,
    ) -> Tuple[int, str]:
        status, _, body = self._raw_get(path_or_url, accept=accept, referer=referer)
        if "/_guard/auto.js" in body and "guard" in self.cookies:
            self.cookies["guardret"] = compute_guardret(self.cookies["guard"])
            m = re.search(r'window\["__ccpow"\]=\{s:"([^"]+)",c:"([^"]*)",b:(\d+)', body)
            if m:
                seed, challenge, bits = m.group(1), m.group(2), int(m.group(3))
                nonce = solve_guardpow(seed, challenge, bits)
                self.cookies["guardpow"] = f"{challenge}.{nonce}" if challenge else str(nonce)
            status, _, body = self._raw_get(path_or_url, accept=accept, referer=referer)
        return status, body

    # -------------------------------------------------------------------------
    # HTML 卡片解析复用工具
    # -------------------------------------------------------------------------

    def _parse_poster_cards(self, html_chunk: str) -> List[Dict[str, Any]]:
        items: List[Dict[str, Any]] = []
        pattern = re.compile(
            r'<a\s+[^>]*href="([^"]+)"[^>]*class="[^"]*module-poster-item[^"]*"[^>]*>(.*?)</a>',
            re.S,
        )
        # 兼容 class 在 href 之前的情况
        if not pattern.search(html_chunk):
            pattern = re.compile(
                r'<a\s+[^>]*class="[^"]*module-poster-item[^"]*"[^>]*href="([^"]+)"[^>]*>(.*?)</a>',
                re.S,
            )
        for m in pattern.finditer(html_chunk):
            href, inner = m.group(1), m.group(2)
            vod_id, cat_id, ep_id = parse_vod_ids_from_path(href)
            if vod_id is None:
                continue
            note_m = re.search(r'class="module-item-note"[^>]*>(.*?)</div>', inner, re.S)
            upd_m = re.search(r'class="om-upd"[^>]*data-t="(\d+)"', inner)
            img_m = re.search(r'data-original="([^"]+)"', inner) or re.search(r'<img[^>]+src="([^"]+)"', inner)
            alt_m = re.search(r'<img[^>]+alt="([^"]*)"', inner)
            title_m = re.search(r'class="module-poster-item-title"[^>]*>(.*?)</div>', inner, re.S)

            title_raw = strip_tags(title_m.group(1)) if title_m else ""
            alt_title = html_lib.unescape(alt_m.group(1)).strip() if alt_m else ""
            title = alt_title or title_raw
            subtitle = title_raw[len(alt_title):].strip() if (alt_title and title_raw.startswith(alt_title)) else ""
            cover = abs_url(img_m.group(1), self.base_url) if img_m else ""
            items.append({
                "id": vod_id,
                "category_id": cat_id,
                "category_name": CATEGORIES.get(cat_id, ""),
                "title": title,
                "subtitle": subtitle,
                "note": strip_tags(note_m.group(1)) if note_m else "",
                "cover": cover,
                "cover_fallback": cover_fallback_url(cover),
                "updated_at": int(upd_m.group(1)) if upd_m else None,
                "play_path": href,
                "detail_path": f"/v/{vod_id}/{cat_id}" if cat_id is not None else "",
            })
        return items

    # -------------------------------------------------------------------------
    # 1. 首页接口 GET /
    # -------------------------------------------------------------------------

    def get_home(self) -> Dict[str, Any]:
        status, html = self._get("/")
        if status != 200:
            raise RuntimeError(f"首页请求失败: HTTP {status}")

        # 1) 顶部轮播 Banner
        banners: List[Dict[str, Any]] = []
        bm = re.search(r'class="swiper swiper-big"(.*?)(?:<div class="module\b|<section\b)', html, re.S)
        if bm:
            for slide in re.findall(r'<div class="swiper-slide">(.*?)</div>\s*</div>\s*</div>', bm.group(1), re.S):
                href_m = re.search(r'<a[^>]+href="(/p/\d+/\d+/\d+)"', slide)
                bg_m = re.search(r'data-bg="([^"]+)"', slide) or re.search(r'background:url\(([^)]+)\)', slide)
                kind_m = re.search(r'class="om-hero-kind"[^>]*>(.*?)</div>', slide, re.S)
                title_m = re.search(r'class="om-hero-title"[^>]*>.*?<a[^>]*>(.*?)</a>(?:<span>(.*?)</span>)?', slide, re.S)
                desc_m = re.search(r'class="om-hero-desc"[^>]*>(.*?)</p>', slide, re.S)
                info_m = re.search(r'class="om-info"[^>]*href="([^"]+)"', slide)
                play_path = href_m.group(1) if href_m else ""
                vod_id, cat_id, _ = parse_vod_ids_from_path(play_path)
                if vod_id is None:
                    continue
                banners.append({
                    "id": vod_id,
                    "category_id": cat_id,
                    "category_name": strip_tags(kind_m.group(1)) if kind_m else CATEGORIES.get(cat_id, ""),
                    "title": strip_tags(title_m.group(1)) if title_m else "",
                    "note": strip_tags(title_m.group(2)).lstrip("· ").strip() if (title_m and title_m.group(2)) else "",
                    "desc": strip_tags(desc_m.group(1)) if desc_m else "",
                    "banner_image": abs_url(bg_m.group(1).strip("'\""), self.base_url) if bg_m else "",
                    "play_path": play_path,
                    "detail_path": info_m.group(1) if info_m else f"/v/{vod_id}/{cat_id}",
                })

        # 2) 搜索热词
        hot_keywords = [
            strip_tags(t)
            for t in re.findall(r'<div class="search-tag">(.*?)</div>', html, re.S)[:1]
            for t in re.findall(r"<a[^>]+>(.*?)</a>", t, re.S)
            if strip_tags(t)
        ]

        # 3) 各模块分区（按 module-title 切分）
        sections: List[Dict[str, Any]] = []
        title_matches = list(re.finditer(r'<h[123][^>]*class="[^"]*module-title[^"]*"[^>]*>(.*?)</h[123]>', html, re.S))
        for idx, tm in enumerate(title_matches):
            sec_title = strip_tags(tm.group(1))
            if sec_title in ("继续观看",):
                continue
            start = tm.end()
            end = title_matches[idx + 1].start() if idx + 1 < len(title_matches) else len(html)
            chunk = html[start:end]
            more_m = re.search(r'<a[^>]+href="([^"]+)"[^>]*>[^<]*(?:更多|查看)', chunk)
            cards = self._parse_poster_cards(chunk)
            if cards:
                sections.append({
                    "title": sec_title,
                    "more_path": more_m.group(1) if more_m else None,
                    "items": cards,
                })

        return {
            "banners": banners,
            "hot_keywords": hot_keywords,
            "categories": [{"id": k, "name": v} for k, v in CATEGORIES.items()],
            "sections": sections,
        }

    # -------------------------------------------------------------------------
    # 2. 今日更新接口 GET /vod/todayup/{page}
    # -------------------------------------------------------------------------

    def get_today_updates(self, page: int = 1) -> Dict[str, Any]:
        status, html = self._get(f"/vod/todayup/{page}")
        if status != 200:
            raise RuntimeError(f"今日更新请求失败: HTTP {status}")
        items = self._parse_poster_cards(html)
        page_nums = [int(n) for n in re.findall(r'href="/vod/todayup/(\d+)"', html)]
        total_pages = max(page_nums) if page_nums else page
        return {
            "page": page,
            "total_pages": total_pages,
            "count": len(items),
            "items": items,
        }

    # -------------------------------------------------------------------------
    # 3. 分类筛选列表 GET /vod/{page}/{category_id}/0/{year_id}/0/0/0/0
    # -------------------------------------------------------------------------

    def get_vod_list(self, category_id: int = 153, year_id: int = 0, page: int = 1) -> Dict[str, Any]:
        path = f"/vod/{page}/{category_id}/0/{year_id}/0/0/0/0"
        status, html = self._get(path)
        if status != 200:
            raise RuntimeError(f"分类列表请求失败: HTTP {status}")

        items = self._parse_poster_cards(html)
        # 尾页提取
        last_m = re.search(r'href="/vod/(\d+)/\d+/[^"]*"[^>]*title="尾页"', html)
        if not last_m:
            nums = [int(n) for n in re.findall(rf'href="/vod/(\d+)/{category_id}/0/{year_id}/0/0/0/0"', html)]
            total_pages = max(nums) if nums else page
        else:
            total_pages = int(last_m.group(1))

        return {
            "page": page,
            "total_pages": total_pages,
            "category_id": category_id,
            "category_name": CATEGORIES.get(category_id, ""),
            "year_id": year_id,
            "year_name": YEARS.get(year_id, ""),
            "count": len(items),
            "items": items,
        }

    # -------------------------------------------------------------------------
    # 4. 原生 JSON 搜索接口 GET /om-search/api?q={keyword}&page={page}
    # -------------------------------------------------------------------------

    def search(self, keyword: str, page: int = 1) -> Dict[str, Any]:
        qs = urllib.parse.urlencode({"q": keyword.strip(), "page": page})
        status, body = self._get(f"/om-search/api?{qs}", accept="application/json")
        if status != 200:
            raise RuntimeError(f"搜索请求失败: HTTP {status}")
        data = json.loads(body)
        hits = []
        for h in data.get("hits", []):
            vid = h.get("id")
            cat = h.get("cat")
            pic = abs_url(h.get("pic", ""), self.base_url)
            hits.append({
                "id": vid,
                "title": h.get("title", ""),
                "category_id": cat,
                "category_name": h.get("cat_name", CATEGORIES.get(cat, "")),
                "note": h.get("note", ""),
                "year": h.get("year", ""),
                "region": h.get("region", ""),
                "intro": h.get("intro", ""),
                "cover": pic,
                "cover_fallback": cover_fallback_url(pic),
                "detail_path": f"/v/{vid}/{cat}",
                "play_path": f"/p/{vid}/{cat}/0",
            })
        total = int(data.get("total", 0))
        size = int(data.get("size", 20)) or 20
        return {
            "keyword": data.get("q", keyword),
            "page": int(data.get("page", page)),
            "size": size,
            "total": total,
            "total_pages": (total + size - 1) // size,
            "loose": bool(data.get("loose", False)),
            "elapsed_ms": data.get("ms"),
            "items": hits,
        }

    # -------------------------------------------------------------------------
    # 5. 动漫详情与全量选集列表 GET /v/{vod_id}/{category_id}（需过盾）
    # -------------------------------------------------------------------------

    def get_detail(self, vod_id: int, category_id: int) -> Dict[str, Any]:
        path = f"/v/{vod_id}/{category_id}"
        status, html = self._get(path)
        if status != 200:
            raise RuntimeError(f"详情页请求失败: HTTP {status}")

        # 优先读取 JSON-LD TVSeries 结构化数据
        ld_tv: Dict[str, Any] = {}
        for m in re.finditer(r'<script[^>]*type="application/ld\+json"[^>]*>(.*?)</script>', html, re.S):
            try:
                obj = json.loads(m.group(1))
                if isinstance(obj, dict) and obj.get("@type") in ("TVSeries", "Movie", "VideoObject"):
                    ld_tv = obj
                    break
            except Exception:
                pass

        h1_m = re.search(r"<h1[^>]*>(.*?)</h1>", html, re.S)
        title = strip_tags(h1_m.group(1)) if h1_m else ld_tv.get("name", "")

        poster_m = re.search(r'class="module-info-poster".*?data-original="([^"]+)"', html, re.S)
        if not poster_m:
            poster_m = re.search(r'class="module-info-poster".*?<img[^>]+src="([^"]+)"', html, re.S)
        cover = abs_url(poster_m.group(1), self.base_url) if poster_m else ""

        tags = [
            strip_tags(t)
            for t in re.findall(r'class="module-info-tag-link"[^>]*>(.*?)</div>\s*</div>', html, re.S)
            if strip_tags(t)
        ]

        desc_m = re.search(r'class="module-info-introduction-content[^"]*"[^>]*>(.*?)</div>', html, re.S)
        description = strip_tags(desc_m.group(1)) if desc_m else ld_tv.get("description", "")

        # 键值对元数据：导演、主演、更新、集数、豆瓣评分等
        meta: Dict[str, str] = {}
        for m in re.finditer(
            r'<div class="module-info-item">\s*<span class="module-info-item-title"[^>]*>(.*?)</span>\s*'
            r'<div class="module-info-item-content"[^>]*>(.*?)</div>\s*</div>',
            html,
            re.S,
        ):
            k = strip_tags(m.group(1)).rstrip("：:")
            v = strip_tags(m.group(2))
            if k:
                meta[k] = v

        # 多播放源标签名与对应选集列表
        tab_names = [
            re.sub(r"\s+\d+$", "", strip_tags(t)).strip()
            for t in re.findall(r'class="[^"]*module-tab-item[^"]*tab-item[^"]*"[^>]*>(.*?)</div>', html, re.S)
        ]
        # 兼容另一种 class 顺序
        if not tab_names:
            tab_names = [
                re.sub(r"\s+\d+$", "", strip_tags(t)).strip()
                for t in re.findall(r'class="[^"]*module-tab-item[^"]*"[^>]*>(.*?)</div>', html, re.S)
                if "选择播放源" not in strip_tags(t)
            ]

        play_lists_html = re.findall(
            r'class="module-play-list-content[^"]*"[^>]*>(.*?)</div>',
            html,
            re.S,
        )
        lines: List[Dict[str, Any]] = []
        for idx, pl_html in enumerate(play_lists_html):
            eps = []
            for href, ep_inner in re.findall(
                r'<a\s+[^>]*href="(/p/\d+/\d+/\d+)"[^>]*class="[^"]*module-play-list-link[^"]*"[^>]*>(.*?)</a>',
                pl_html,
                re.S,
            ):
                _, _, ep_id = parse_vod_ids_from_path(href)
                eps.append({
                    "episode_id": ep_id,
                    "name": strip_tags(ep_inner),
                    "play_path": href,
                })
            # 兼容 class 在 href 之前
            if not eps:
                for ep_inner_pair in re.findall(
                    r'<a\s+[^>]*class="[^"]*module-play-list-link[^"]*"[^>]*href="(/p/\d+/\d+/\d+)"[^>]*>(.*?)</a>',
                    pl_html,
                    re.S,
                ):
                    href, ep_inner = ep_inner_pair
                    _, _, ep_id = parse_vod_ids_from_path(href)
                    eps.append({
                        "episode_id": ep_id,
                        "name": strip_tags(ep_inner),
                        "play_path": href,
                    })
            if eps:
                # 站内默认倒序展示（第10集..第01集），同时保留正序字段方便客户端直接使用
                lines.append({
                    "line_index": idx,
                    "line_name": tab_names[idx] if idx < len(tab_names) else f"线路{idx + 1}",
                    "episode_count": len(eps),
                    "episodes": list(reversed(eps)),
                })

        # 相关推荐
        related: List[Dict[str, Any]] = []
        rel_m = re.search(r"相关推荐|猜你喜欢", html)
        if rel_m:
            related = self._parse_poster_cards(html[rel_m.start() :])

        return {
            "id": vod_id,
            "category_id": category_id,
            "category_name": CATEGORIES.get(category_id, ""),
            "title": title,
            "cover": cover,
            "cover_fallback": cover_fallback_url(cover),
            "year": ld_tv.get("datePublished") or (tags[0] if tags else ""),
            "region": tags[1] if len(tags) > 1 else "",
            "tags": tags,
            "director": meta.get("导演", ""),
            "actors": meta.get("主演", ""),
            "status_note": meta.get("更新", ""),
            "episode_total_text": meta.get("集数", ""),
            "douban_score": meta.get("豆瓣", ""),
            "description": description,
            "meta": meta,
            "play_lines": lines,
            "related": related,
        }

    # -------------------------------------------------------------------------
    # 6. 播放页配置 + 当日 __iyk 脚本提取 GET /p/{vod_id}/{category_id}/{episode_id}
    # -------------------------------------------------------------------------

    def get_play_page(self, vod_id: int, category_id: int, episode_id: int = 0) -> Dict[str, Any]:
        path = f"/p/{vod_id}/{category_id}/{episode_id}"
        status, html = self._get(path)
        if status != 200:
            raise RuntimeError(f"播放页请求失败: HTTP {status}")

        m_conf = re.search(r"var\s+Iyplayer\s*=\s*(\{.*?\});", html, re.S)
        if not m_conf:
            raise RuntimeError("播放页未找到 Iyplayer 配置对象")
        player_conf = json.loads(m_conf.group(1))

        iyk = IykRuntime.from_html(html)
        if iyk:
            self._iyk = iyk

        # 解析页面选集列表
        episodes: List[Dict[str, Any]] = []
        pl_m = re.search(r'class="module-play-list-content[^"]*"[^>]*>(.*?)</div>', html, re.S)
        if pl_m:
            for href, ep_inner in re.findall(
                r'<a\s+[^>]*href="(/p/\d+/\d+/\d+)"[^>]*class="[^"]*module-play-list-link[^"]*"[^>]*>(.*?)</a>',
                pl_m.group(1),
                re.S,
            ):
                _, _, eid = parse_vod_ids_from_path(href)
                episodes.append({"episode_id": eid, "name": strip_tags(ep_inner), "play_path": href})

        return {
            "vod_id": vod_id,
            "category_id": category_id,
            "current_episode_id": player_conf.get("id"),
            "current_episode_name": player_conf.get("name"),
            "next_episode_id": player_conf.get("next"),
            "next_url": player_conf.get("nextUrl"),
            "day_number": player_conf.get("d"),
            "x_token": player_conf.get("x"),
            "version": player_conf.get("version"),
            "iyk_parsed_natively": bool(iyk and iyk.native_parsed),
            "sources": player_conf.get("sources", []),
            "upcoming": player_conf.get("upcoming", []),
            "episodes": list(reversed(episodes)),
        }

    # -------------------------------------------------------------------------
    # 7. 原生 JSON 轻量切集接口 GET /p/{vod_id}/{cat_id}/{ep_id}?iy_episode=1
    # -------------------------------------------------------------------------

    def get_episode_info(self, vod_id: int, category_id: int, episode_id: int) -> Dict[str, Any]:
        """
        同剧集切集专用原生 JSON 接口，无需重复下载 96KB HTML。
        注意：首次需已有 guard Cookie（如果尚未过盾，自动通过一次请求完成过盾）。
        """
        path = f"/p/{vod_id}/{category_id}/{episode_id}?iy_episode=1"
        status, body = self._get(path, accept="application/json")
        if status != 200 or not body.lstrip().startswith("{"):
            # 如果还没拿到当日 __iyk 或 cookie 失效，先访问一次播放页再切集
            self.get_play_page(vod_id, category_id, episode_id)
            status, body = self._get(path, accept="application/json")
        if status != 200:
            raise RuntimeError(f"切集 JSON 接口失败: HTTP {status}")
        return json.loads(body)

    # -------------------------------------------------------------------------
    # 8. 播放票据与真实流地址解析（/openapi/playline/0 & /openapi/playline/{id}）
    # -------------------------------------------------------------------------

    def get_play_ticket(self, force_refresh: bool = False) -> str:
        """
        GET /openapi/playline/0 -> {"t": "..."}
        票据有效期 10 分钟，本地缓存 8 分钟（480 秒）。
        """
        if not force_refresh and self._ticket and (time.time() - self._ticket_at) < 480:
            return self._ticket
        status, body = self._get("/openapi/playline/0", accept="application/json")
        if status != 200:
            raise RuntimeError(f"获取播放票据失败: HTTP {status}")
        data = json.loads(body)
        self._ticket = str(data.get("t", ""))
        self._ticket_at = time.time()
        return self._ticket

    def _fetch_single_playline(
        self,
        source: Dict[str, Any],
        x_token: Any,
        day_number: int,
        referer_path: str,
        iyk: Optional[IykRuntime],
    ) -> Dict[str, Any]:
        sid = source["id"]
        s_sig = source.get("s", "")
        ticket = self.get_play_ticket()

        def build_url(pt: str) -> str:
            params: List[Tuple[str, Any]] = []
            if pt:
                params.append(("pt", pt))
            if s_sig and x_token is not None:
                xk = "x" if isinstance(x_token, int) else "e"
                params.append((xk, x_token))
                params.append(("s", s_sig))
                params.append(("d", iyk.d if iyk else day_number))
            qs = urllib.parse.urlencode(params)
            return f"/openapi/playline/{sid}" + (f"?{qs}" if qs else "")

        ref = f"{self.base_url}{referer_path}"
        status, body = self._get(build_url(ticket), accept="application/json", referer=ref)
        # 428 表示票据过期/拒绝，按 iyplayer.js 逻辑强制刷新一次重试
        if status == 428:
            ticket = self.get_play_ticket(force_refresh=True)
            status, body = self._get(build_url(ticket), accept="application/json", referer=ref)

        result: Dict[str, Any] = {
            "source_id": sid,
            "label": source.get("label", ""),
            "quality": source.get("q", 1080),
            "in_menu": bool(source.get("menu", True)),
            "http_status": status,
            "tag": None,
            "url": None,
            "encrypted": False,
            "error": None,
        }
        if status != 200:
            result["error"] = body[:200]
            return result

        try:
            j = json.loads(body)
        except Exception as e:
            result["error"] = f"JSON 解析失败: {e}"
            return result

        info = j.get("info") or {}
        data = j.get("data") or {}
        result["tag"] = info.get("tag")
        result["episode_name"] = data.get("name") or info.get("name")

        if data.get("enc") and iyk:
            result["encrypted"] = True
            result["url"] = iyk.dec(data["enc"], s_sig, sid)
        elif data.get("url"):
            result["url"] = data["url"]
        elif info.get("file"):
            result["url"] = info["file"]
        else:
            result["error"] = j.get("msg") or "未返回播放地址"
        return result

    def resolve_play_sources(
        self,
        vod_id: int,
        category_id: int,
        episode_id: int = 0,
        use_fast_episode_api: bool = True,
    ) -> Dict[str, Any]:
        """
        一站式解析指定剧集的全部真实可播放流地址（自动过滤蜜罐源、自动解密 enc）。
        - 如果已有当日 __iyk 且 episode_id != 0 且 use_fast_episode_api=True，走轻量 ?iy_episode=1 JSON 接口。
        - 否则先加载一次播放页提取当日 __iyk。
        """
        referer_path = f"/p/{vod_id}/{category_id}/{episode_id}"
        if use_fast_episode_api and episode_id != 0 and self._iyk is not None:
            ep_json = self.get_episode_info(vod_id, category_id, episode_id)
            player = ep_json["player"]
            day_number = player["d"]
            x_token = player.get("x")
            raw_sources = player.get("sources", [])
            ep_name = player.get("name", "")
            real_ep_id = player.get("id", episode_id)
            next_ep_id = player.get("next")
            next_url = player.get("nextUrl")
            prev_url = ep_json.get("previousUrl")
        else:
            page_data = self.get_play_page(vod_id, category_id, episode_id)
            day_number = page_data["day_number"]
            x_token = page_data["x_token"]
            raw_sources = page_data["sources"]
            ep_name = page_data["current_episode_name"]
            real_ep_id = page_data["current_episode_id"]
            next_ep_id = page_data["next_episode_id"]
            next_url = page_data["next_url"]
            prev_url = None

        iyk = self._iyk
        resolved: List[Dict[str, Any]] = []
        honeypot_skipped: List[int] = []

        for src in raw_sources:
            s_sig = src.get("s")
            if x_token and s_sig and iyk and not iyk.ok(s_sig):
                honeypot_skipped.append(src["id"])
                continue
            item = self._fetch_single_playline(src, x_token, day_number, referer_path, iyk)
            resolved.append(item)

        return {
            "vod_id": vod_id,
            "category_id": category_id,
            "episode_id": real_ep_id,
            "episode_name": ep_name,
            "previous_url": prev_url,
            "next_episode_id": next_ep_id,
            "next_url": next_url,
            "honeypot_skipped_ids": honeypot_skipped,
            "sources": resolved,
        }

    # -------------------------------------------------------------------------
    # 9. 热榜接口 GET /rank/{rank_type}/{sub}
    # -------------------------------------------------------------------------

    def get_rank(self, rank_type: int = 1, sub: int = 0) -> Dict[str, Any]:
        status, html = self._get(f"/rank/{rank_type}/{sub}")
        if status != 200:
            raise RuntimeError(f"排行榜请求失败: HTTP {status}")

        items: List[Dict[str, Any]] = []
        blocks = re.split(r'(?=<div class="module-card-item module-item">)', html)
        for blk in blocks[1:]:
            href_m = re.search(r'<a[^>]+href="(/p/\d+/\d+/\d+)"', blk)
            if not href_m:
                continue
            vod_id, cat_id, _ = parse_vod_ids_from_path(href_m.group(1))
            cls_m = re.search(r'class="module-card-item-class"[^>]*>(.*?)</div>', blk, re.S)
            top_m = re.search(r'class="module-item-top[^"]*"[^>]*>(.*?)</div>', blk, re.S)
            note_m = re.search(r'class="module-item-note"[^>]*>(.*?)</div>', blk, re.S)
            img_m = re.search(r'data-original="([^"]+)"', blk) or re.search(r'<img[^>]+src="([^"]+)"', blk)
            title_m = re.search(r'class="module-card-item-title"[^>]*>.*?<strong>(.*?)</strong>', blk, re.S)
            why_m = re.search(r'class="om-rank-why"[^>]*>(.*?)</span>', blk, re.S)
            info_items = [
                strip_tags(x)
                for x in re.findall(r'class="module-info-item-content"[^>]*>(.*?)</div>', blk, re.S)
            ]
            cover = abs_url(img_m.group(1), self.base_url) if img_m else ""
            rank_num_str = strip_tags(top_m.group(1)) if top_m else ""
            items.append({
                "rank": int(rank_num_str) if rank_num_str.isdigit() else len(items) + 1,
                "id": vod_id,
                "category_id": cat_id,
                "category_name": strip_tags(cls_m.group(1)) if cls_m else CATEGORIES.get(cat_id, ""),
                "title": strip_tags(title_m.group(1)) if title_m else "",
                "note": strip_tags(note_m.group(1)) if note_m else "",
                "cover": cover,
                "cover_fallback": cover_fallback_url(cover),
                "heat_reason": strip_tags(why_m.group(1)) if why_m else "",
                "meta_lines": info_items,
                "play_path": href_m.group(1),
                "detail_path": f"/v/{vod_id}/{cat_id}",
            })
        return {"rank_type": rank_type, "sub": sub, "count": len(items), "items": items}

    # -------------------------------------------------------------------------
    # 10. 专题列表 GET /topic/{page} & 专题详情 GET /topic/detail/{topic_id}/{page}
    # -------------------------------------------------------------------------

    def get_topics(self, page: int = 1) -> Dict[str, Any]:
        status, html = self._get(f"/topic/{page}")
        if status != 200:
            raise RuntimeError(f"专题列表请求失败: HTTP {status}")

        topics: List[Dict[str, Any]] = []
        seen = set()
        for m in re.finditer(r'<a[^>]+href="(/topic/detail/(\d+)/\d+)"[^>]*>(.*?)</a>', html, re.S):
            href, tid_s, inner = m.group(1), m.group(2), m.group(3)
            tid = int(tid_s)
            if tid in seen:
                continue
            seen.add(tid)
            img_m = re.search(r'data-original="([^"]+)"', inner) or re.search(r'<img[^>]+src="([^"]+)"', inner)
            cnt_m = re.search(r"(\d+)\s*部作品", inner)
            text = strip_tags(inner)
            parts = text.split(" ", 1)
            title = parts[0] if parts else text
            desc = parts[1] if len(parts) > 1 else ""
            desc = re.sub(r"\s*\d+\s*部作品$", "", desc).strip()
            topics.append({
                "id": tid,
                "title": title,
                "description": desc,
                "work_count": int(cnt_m.group(1)) if cnt_m else None,
                "cover": abs_url(img_m.group(1), self.base_url) if img_m else "",
                "detail_path": href,
            })
        page_nums = [int(n) for n in re.findall(r'href="/topic/(\d+)"', html)]
        return {
            "page": page,
            "total_pages": max(page_nums) if page_nums else page,
            "count": len(topics),
            "items": topics,
        }

    def get_topic_detail(self, topic_id: int, page: int = 1) -> Dict[str, Any]:
        status, html = self._get(f"/topic/detail/{topic_id}/{page}")
        if status != 200:
            raise RuntimeError(f"专题详情请求失败: HTTP {status}")

        h1_m = re.search(r"<h1[^>]*>(.*?)</h1>", html, re.S)
        desc_m = re.search(r'<meta\s+name="description"\s+content="([^"]*)"', html, re.I)
        items = self._parse_poster_cards(html)
        page_nums = [int(n) for n in re.findall(rf'href="/topic/detail/{topic_id}/(\d+)"', html)]
        return {
            "topic_id": topic_id,
            "title": strip_tags(h1_m.group(1)) if h1_m else "",
            "description": html_lib.unescape(desc_m.group(1)) if desc_m else "",
            "page": page,
            "total_pages": max(page_nums) if page_nums else page,
            "count": len(items),
            "items": items,
        }

    # -------------------------------------------------------------------------
    # 11. 资讯列表 GET /news/{cat_id}/{page} & 资讯详情 GET /newsdetail/{news_id}
    # -------------------------------------------------------------------------

    def get_news_list(self, cat_id: int = 0, page: int = 1) -> Dict[str, Any]:
        status, html = self._get(f"/news/{cat_id}/{page}")
        if status != 200:
            raise RuntimeError(f"资讯列表请求失败: HTTP {status}")

        by_id: Dict[int, Dict[str, Any]] = {}
        order: List[int] = []
        for m in re.finditer(r'<a[^>]+href="(/newsdetail/(\d+))"[^>]*>(.*?)</a>', html, re.S):
            href, nid_s, inner = m.group(1), m.group(2), m.group(3)
            nid = int(nid_s)
            if nid not in by_id:
                by_id[nid] = {"id": nid, "title": "", "views": None, "published_at": "", "cover": "", "detail_path": href}
                order.append(nid)
            entry = by_id[nid]
            txt = strip_tags(inner)
            img_m = re.search(r'data-original="([^"]+)"', inner) or re.search(r'<img[^>]+src="([^"]+)"', inner)
            if img_m and not entry["cover"]:
                entry["cover"] = abs_url(img_m.group(1), self.base_url)
            vm = re.search(r"(\d+)\s*阅读", txt)
            dm = re.search(r"(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2})", txt)
            if vm:
                entry["views"] = int(vm.group(1))
            if dm:
                entry["published_at"] = dm.group(1)
            if txt and not vm and not dm and len(txt) > len(entry["title"]):
                entry["title"] = txt

        items = [by_id[nid] for nid in order if by_id[nid]["title"]]
        page_nums = [int(n) for n in re.findall(rf'href="/news/{cat_id}/(\d+)"', html)]
        return {
            "cat_id": cat_id,
            "page": page,
            "total_pages": max(page_nums) if page_nums else page,
            "count": len(items),
            "items": items,
        }

    def get_news_detail(self, news_id: int) -> Dict[str, Any]:
        status, html = self._get(f"/newsdetail/{news_id}")
        if status != 200:
            raise RuntimeError(f"资讯详情请求失败: HTTP {status}")

        h1_m = re.search(r"<h1[^>]*>(.*?)</h1>", html, re.S)
        time_m = re.search(r"(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2})", html)
        # 提取正文段落
        body_html = ""
        m_art = re.search(r'class="[^"]*mo-word-info[^"]*"[^>]*>(.*?)</div>\s*</div>', html, re.S)
        if not m_art and h1_m:
            m_art = re.search(r"<p>.*?</p>(?:\s*(?:<p>.*?</p>|<h[23][^>]*>.*?</h[23]>|<a[^>]*>.*?</a>))*", html[h1_m.end():], re.S)
            if m_art:
                body_html = m_art.group(0)
        elif m_art:
            body_html = m_art.group(1)

        paragraphs = [strip_tags(p) for p in re.findall(r"<(?:p|h[23])[^>]*>(.*?)</(?:p|h[23])>", body_html, re.S)]
        paragraphs = [p for p in paragraphs if p]
        mentioned_vods = []
        seen_v = set()
        for m in re.finditer(r'<a[^>]+href="(/v/(\d+)/(\d+))"[^>]*>(.*?)</a>', body_html, re.S):
            vid, cid = int(m.group(2)), int(m.group(3))
            if vid not in seen_v:
                seen_v.add(vid)
                mentioned_vods.append({"id": vid, "category_id": cid, "title": strip_tags(m.group(4)), "detail_path": m.group(1)})

        return {
            "id": news_id,
            "title": strip_tags(h1_m.group(1)) if h1_m else "",
            "published_at": time_m.group(1) if time_m else "",
            "paragraphs": paragraphs,
            "mentioned_vods": mentioned_vods,
        }

    # -------------------------------------------------------------------------
    # 12. 代理并清洗 M3U8 列表（可选给 ExoPlayer 去掉插播广告）
    # -------------------------------------------------------------------------

    def fetch_clean_m3u8(self, m3u8_url: str, strip_ads: bool = True) -> str:
        status, _, body = self._raw_get(m3u8_url, accept="*/*", referer="")
        if status != 200:
            raise RuntimeError(f"M3U8 拉取失败: HTTP {status}")
        if strip_ads:
            body = strip_m3u8_ads(body)
        # 将相对路径重写为绝对 URL，方便本地代理直接喂给 ExoPlayer
        rewritten: List[str] = []
        for line in body.splitlines():
            s = line.strip()
            if not s:
                continue
            if s.startswith("#"):
                # 处理 #EXT-X-KEY 中的 URI="..."
                if 'URI="' in s:
                    s = re.sub(
                        r'URI="([^"]+)"',
                        lambda m: f'URI="{urllib.parse.urljoin(m3u8_url, m.group(1))}"',
                        s,
                    )
                rewritten.append(s)
            else:
                rewritten.append(urllib.parse.urljoin(m3u8_url, s))
        return "\n".join(rewritten) + "\n"
