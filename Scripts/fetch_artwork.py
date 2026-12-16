#!/usr/bin/env python3
"""Tải ảnh bìa cho các bài đi kèm app (Resources/Songs) từ YouTube Music.

  python3 Scripts/fetch_artwork.py [--limit N]

Dùng đúng API mà app dùng (InnerTube search, lọc "chỉ bài hát"), lấy ảnh lớn nhất
của kết quả đầu tiên rồi lưu thành Resources/Songs/Artwork/<tên tệp>.jpg.
Bài nào không tìm được thì bỏ qua (app hiện nốt nhạc).
"""
import json
import os
import ssl
import sys
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SONGS = os.path.join(ROOT, "Resources", "Songs")
ART = os.path.join(SONGS, "Artwork")
SEED = os.path.join(SONGS, "seed.json")

UA = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
      "(KHTML, like Gecko) Version/18.4 Safari/605.1.15")
FILTER = "EgWKAQIIAWoKEAkQBRAKEAMQBA=="
CTX = {"client": {"clientName": "WEB_REMIX", "clientVersion": "1.20241023.01.00", "hl": "en", "gl": "NP"}}

CTXSSL = ssl.create_default_context()


def post(url, body):
    req = urllib.request.Request(
        url, data=json.dumps(body).encode(), method="POST",
        headers={"Content-Type": "application/json", "User-Agent": UA,
                 "Origin": "https://music.youtube.com", "X-YouTube-Client-Name": "67",
                 "X-YouTube-Client-Version": "1.20241023.01.00"})
    with urllib.request.urlopen(req, timeout=25, context=CTXSSL) as r:
        return json.loads(r.read())


def walk(o, key, out):
    if isinstance(o, dict):
        if key in o and isinstance(o[key], dict):
            out.append(o[key])
        for v in o.values():
            walk(v, key, out)
    elif isinstance(o, list):
        for v in o:
            walk(v, key, out)
    return out


def best_thumb(item):
    best, size = None, 0
    for th in walk(item, "thumbnail", []):
        for t in th.get("thumbnails", []):
            w = t.get("width", 0) or 0
            if w >= size and t.get("url"):
                best, size = t["url"], w
    return best


def cover_for(title, artist):
    q = f"{artist} {title}".strip()
    try:
        obj = post("https://music.youtube.com/youtubei/v1/search?prettyPrint=false",
                   {"context": CTX, "query": q, "params": FILTER})
    except urllib.error.HTTPError as e:
        if e.code in (429, 403):
            time.sleep(5)
        return None
    except Exception:
        return None
    rows = walk(obj, "musicResponsiveListItemRenderer", [])
    for r in rows:
        thumb = best_thumb(r)
        if thumb:
            # Ảnh vuông, cạnh 544 — đủ nét cho danh sách và trang đang phát.
            if "=w" in thumb:
                import re
                thumb = re.sub(r"=w\d+-h\d+", "=w544-h544", thumb)
            elif "/hqdefault" in thumb or "/sddefault" in thumb or "/mqdefault" in thumb:
                import re
                thumb = re.sub(r"/(hq|sd|mq|default)default\.jpg", "/hqdefault.jpg", thumb)
            return thumb
    return None


def download(url, dest):
    try:
        req = urllib.request.Request(url, headers={"User-Agent": UA})
        with urllib.request.urlopen(req, timeout=25, context=CTXSSL) as r:
            data = r.read()
        if len(data) < 2000:
            return False
        with open(dest, "wb") as f:
            f.write(data)
        return True
    except Exception:
        return False


def main():
    limit = None
    if "--limit" in sys.argv:
        limit = int(sys.argv[sys.argv.index("--limit") + 1])
    os.makedirs(ART, exist_ok=True)
    seed = json.load(open(SEED, encoding="utf-8"))
    todo = [s for s in seed if not os.path.exists(os.path.join(ART, os.path.splitext(s["file"])[0] + ".jpg"))]
    if limit:
        todo = todo[:limit]
    print(f"cần ảnh bìa: {len(todo)}/{len(seed)}")

    ok = fail = 0
    lock_ts = [0.0]

    def work(item):
        nonlocal ok, fail
        stem = os.path.splitext(item["file"])[0]
        dest = os.path.join(ART, stem + ".jpg")
        url = cover_for(item["title"], item["artist"])
        if url and download(url, dest):
            ok += 1
            if ok % 25 == 0:
                print(f"  {ok} ảnh…", flush=True)
        else:
            fail += 1

    with ThreadPoolExecutor(max_workers=5) as pool:
        list(pool.map(work, todo))
    print(f"✓ {ok} ảnh bìa · {fail} bài không tìm được")


if __name__ == "__main__":
    main()
