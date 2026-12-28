"""
全量接口实测验证脚本：对 yhdmtv_api.py 封装的所有 12 类能力进行端到端真实线上回归测试。
"""

import json
import time
from yhdmtv_api import YhdmtvClient


def main() -> None:
    c = YhdmtvClient()
    t_start = time.time()

    print("1. [HOME] 首页...")
    home = c.get_home()
    assert home["banners"], "banners empty"
    assert home["sections"], "sections empty"
    print(f"   banners={len(home['banners'])}, sections={len(home['sections'])}, hot_kw={home['hot_keywords'][:4]}")

    print("2. [TODAY] 今日更新...")
    today = c.get_today_updates(1)
    assert today["count"] > 0, "today empty"
    print(f"   count={today['count']}, sample={today['items'][0]['title']}")

    print("3. [VOD] 分类筛选（日韩动漫 2026）...")
    vod = c.get_vod_list(category_id=153, year_id=80, page=1)
    assert vod["count"] > 0, "vod empty"
    print(f"   count={vod['count']}, total_pages={vod['total_pages']}, sample={vod['items'][0]['title']}")

    print("4. [SEARCH] 原生 JSON 搜索（凡人修仙传）...")
    sr = c.search("凡人修仙传", page=1)
    assert sr["total"] > 0 and sr["items"], "search empty"
    print(f"   total={sr['total']}, elapsed_ms={sr['elapsed_ms']}, first={sr['items'][0]['title']} (id={sr['items'][0]['id']})")

    print("5. [DETAIL] 详情页 + 自动过盾（赛博朋克：边缘行者第二季 1064772/153）...")
    det = c.get_detail(1064772, 153)
    assert det["title"] and det["play_lines"], "detail empty"
    eps = det["play_lines"][0]["episodes"]
    print(f"   title={det['title']}, lines={len(det['play_lines'])}, ep_count={len(eps)}, ep1={eps[0]}")

    print("6. [PLAY] 播放源一键解析 + 过滤蜜罐 + 提取真实 m3u8...")
    play1 = c.resolve_play_sources(1064772, 153, eps[0]["episode_id"], use_fast_episode_api=False)
    valid_urls = [s for s in play1["sources"] if s.get("url")]
    assert valid_urls, "no playable urls"
    print(f"   ep={play1['episode_name']}, skipped_honeypots={play1['honeypot_skipped_ids']}, resolved={len(valid_urls)}/{len(play1['sources'])}")
    for s in valid_urls:
        print(f"     - [{s['tag']}] {s['label']} (enc={s['encrypted']}): {s['url']}")

    print("7. [EPISODE FAST JSON] 轻量切集接口（第02集）...")
    play2 = c.resolve_play_sources(1064772, 153, eps[1]["episode_id"], use_fast_episode_api=True)
    valid_urls2 = [s for s in play2["sources"] if s.get("url")]
    assert valid_urls2, "fast episode resolve failed"
    print(f"   ep={play2['episode_name']}, prev={play2['previous_url']}, next={play2['next_url']}, urls={len(valid_urls2)}")

    print("8. [RANK] 热榜...")
    rank = c.get_rank(1, 0)
    assert rank["count"] > 0, "rank empty"
    print(f"   count={rank['count']}, top1=#{rank['items'][0]['rank']} {rank['items'][0]['title']} ({rank['items'][0]['heat_reason']})")

    print("9. [TOPIC] 专题列表与详情...")
    topics = c.get_topics(1)
    assert topics["count"] > 0, "topics empty"
    tdet = c.get_topic_detail(topics["items"][0]["id"], 1)
    assert tdet["count"] > 0, "topic detail empty"
    print(f"   topics={topics['count']}, first='{topics['items'][0]['title']}', works_on_p1={tdet['count']}")

    print("10. [NEWS] 资讯列表与详情...")
    news = c.get_news_list(0, 1)
    assert news["count"] > 0, "news empty"
    ndet = c.get_news_detail(news["items"][0]["id"])
    assert ndet["title"] and ndet["paragraphs"], "news detail empty"
    print(f"   news_count={news['count']}, first='{ndet['title']}', paragraphs={len(ndet['paragraphs'])}")

    print("11. [M3U8 CLEAN] 拉取并清洗有效 m3u8 源...")
    # 挑一条 200 可访问的线路验证
    m3u8_ok = False
    for s in valid_urls:
        try:
            cleaned = c.fetch_clean_m3u8(s["url"], strip_ads=True)
            if "#EXTM3U" in cleaned:
                print(f"   OK [{s['tag']}]: len={len(cleaned)} lines={len(cleaned.splitlines())}")
                m3u8_ok = True
                break
        except Exception as e:
            print(f"   skip [{s['tag']}]: {e}")
    assert m3u8_ok, "no m3u8 fetched successfully"

    print(f"\nALL 11 API SUITES PASSED in {time.time() - t_start:.2f}s!")


if __name__ == "__main__":
    main()
