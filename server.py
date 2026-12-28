"""
樱花动漫 Android 后端 RESTful API 服务（零第三方依赖，Python 标准库 ThreadingHTTPServer）

启动命令：
    python server.py --host 0.0.0.0 --port 8080

Android 端（Retrofit / OkHttp）可直接调用：
    GET /api/home
    GET /api/meta
    GET /api/today?page=1
    GET /api/vod?category_id=153&year_id=0&page=1
    GET /api/search?q=凡人修仙传&page=1
    GET /api/detail?id=1064772&category_id=153
    GET /api/play?id=1064772&category_id=153&episode_id=0
    GET /api/episode?id=1064772&category_id=153&episode_id=22283372
    GET /api/rank?type=1&sub=0
    GET /api/topics?page=1
    GET /api/topic?id=20&page=1
    GET /api/news?cat_id=0&page=1
    GET /api/news/detail?id=391407
    GET /api/m3u8/clean?url=<encoded_m3u8_url>
"""

from __future__ import annotations

import argparse
import json
import threading
import traceback
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any, Dict

from yhdmtv_api import CATEGORIES, MIRROR_HOSTS, PERMANENT_HOME, YEARS, YhdmtvClient


# 全局共享客户端实例 + 锁保护过盾与票据刷新
_client_lock = threading.Lock()
_client = YhdmtvClient()


def _qint(qs: Dict[str, list], key: str, default: int = 0) -> int:
    try:
        return int(qs.get(key, [default])[0])
    except (ValueError, TypeError):
        return default


def _qstr(qs: Dict[str, list], key: str, default: str = "") -> str:
    vals = qs.get(key)
    return vals[0] if vals else default


class ApiHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _send_json(self, code: int, payload: Any) -> None:
        raw = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(raw)

    def _send_text(self, code: int, content_type: str, text: str) -> None:
        raw = text.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(raw)

    def do_OPTIONS(self) -> None:
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "*")
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self) -> None:
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path.rstrip("/") or "/"
        qs = urllib.parse.parse_qs(parsed.query)

        try:
            if path in ("/", "/api/meta"):
                self._send_json(200, {
                    "code": 0,
                    "msg": "ok",
                    "data": {
                        "site": _client.base_url,
                        "mirrors": MIRROR_HOSTS,
                        "permanent_home": PERMANENT_HOME,
                        "categories": [{"id": k, "name": v} for k, v in CATEGORIES.items()],
                        "years": [{"id": k, "name": v} for k, v in YEARS.items()],
                        "endpoints": [
                            "/api/home",
                            "/api/today?page=1",
                            "/api/vod?category_id=153&year_id=0&page=1",
                            "/api/search?q=凡人修仙传&page=1",
                            "/api/detail?id=1064772&category_id=153",
                            "/api/play?id=1064772&category_id=153&episode_id=0",
                            "/api/episode?id=1064772&category_id=153&episode_id=22283372",
                            "/api/rank?type=1&sub=0",
                            "/api/topics?page=1",
                            "/api/topic?id=20&page=1",
                            "/api/news?cat_id=0&page=1",
                            "/api/news/detail?id=391407",
                            "/api/m3u8/clean?url=<encoded_m3u8_url>",
                        ],
                    },
                })
                return

            if path == "/api/home":
                data = _client.get_home()
            elif path == "/api/today":
                data = _client.get_today_updates(page=_qint(qs, "page", 1))
            elif path == "/api/vod":
                data = _client.get_vod_list(
                    category_id=_qint(qs, "category_id", 153),
                    year_id=_qint(qs, "year_id", 0),
                    page=_qint(qs, "page", 1),
                )
            elif path == "/api/search":
                q = _qstr(qs, "q") or _qstr(qs, "keyword")
                if not q:
                    self._send_json(400, {"code": 400, "msg": "缺少参数 q"})
                    return
                data = _client.search(keyword=q, page=_qint(qs, "page", 1))
            elif path == "/api/detail":
                vid = _qint(qs, "id")
                cid = _qint(qs, "category_id", 153)
                if not vid:
                    self._send_json(400, {"code": 400, "msg": "缺少参数 id"})
                    return
                with _client_lock:
                    data = _client.get_detail(vod_id=vid, category_id=cid)
            elif path == "/api/play":
                vid = _qint(qs, "id")
                cid = _qint(qs, "category_id", 153)
                eid = _qint(qs, "episode_id", 0)
                if not vid:
                    self._send_json(400, {"code": 400, "msg": "缺少参数 id"})
                    return
                with _client_lock:
                    data = _client.resolve_play_sources(vod_id=vid, category_id=cid, episode_id=eid)
            elif path == "/api/episode":
                vid = _qint(qs, "id")
                cid = _qint(qs, "category_id", 153)
                eid = _qint(qs, "episode_id")
                if not (vid and eid):
                    self._send_json(400, {"code": 400, "msg": "缺少参数 id 或 episode_id"})
                    return
                with _client_lock:
                    data = _client.get_episode_info(vod_id=vid, category_id=cid, episode_id=eid)
            elif path == "/api/rank":
                data = _client.get_rank(rank_type=_qint(qs, "type", 1), sub=_qint(qs, "sub", 0))
            elif path == "/api/topics":
                data = _client.get_topics(page=_qint(qs, "page", 1))
            elif path == "/api/topic":
                tid = _qint(qs, "id")
                if not tid:
                    self._send_json(400, {"code": 400, "msg": "缺少参数 id"})
                    return
                data = _client.get_topic_detail(topic_id=tid, page=_qint(qs, "page", 1))
            elif path == "/api/news":
                data = _client.get_news_list(cat_id=_qint(qs, "cat_id", 0), page=_qint(qs, "page", 1))
            elif path == "/api/news/detail":
                nid = _qint(qs, "id")
                if not nid:
                    self._send_json(400, {"code": 400, "msg": "缺少参数 id"})
                    return
                data = _client.get_news_detail(news_id=nid)
            elif path == "/api/m3u8/clean":
                target = _qstr(qs, "url")
                if not target.startswith(("http://", "https://")):
                    self._send_json(400, {"code": 400, "msg": "缺少合法的 url 参数"})
                    return
                m3u8_text = _client.fetch_clean_m3u8(target, strip_ads=True)
                self._send_text(200, "application/vnd.apple.mpegurl; charset=utf-8", m3u8_text)
                return
            else:
                self._send_json(404, {"code": 404, "msg": f"未知路径: {path}"})
                return

            self._send_json(200, {"code": 0, "msg": "ok", "data": data})
        except Exception as e:
            traceback.print_exc()
            self._send_json(500, {"code": 500, "msg": str(e)})


def main() -> None:
    parser = argparse.ArgumentParser(description="樱花动漫 Android 后端 RESTful API 服务")
    parser.add_argument("--host", default="0.0.0.0", help="监听地址，默认 0.0.0.0")
    parser.add_argument("--port", type=int, default=8080, help="监听端口，默认 8080")
    args = parser.parse_args()

    httpd = ThreadingHTTPServer((args.host, args.port), ApiHandler)
    print(f"YHDMTV API Server listening on http://{args.host}:{args.port}")
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        print("\nShutting down...")
        httpd.server_close()


if __name__ == "__main__":
    main()
