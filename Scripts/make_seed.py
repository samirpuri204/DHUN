#!/usr/bin/env python3
"""Sinh Resources/Songs/seed.json từ thư mục nhạc có sẵn.

  python3 Scripts/make_seed.py /đường/dẫn/thư-mục-nhạc

Mỗi mục: {"title", "artist", "duration", "file"} — dùng để nạp sẵn thư viện
khi mở app lần đầu (bài nằm sẵn trong gói cài, không cần tải về).
Thời lượng đọc bằng `afinfo` của macOS.
"""
import json
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Resources", "Songs", "seed.json")
AUDIO = (".mp3", ".m4a", ".aac", ".wav", ".aiff", ".flac")


def duration(path: str) -> float:
    try:
        out = subprocess.run(["afinfo", path], capture_output=True, text=True, timeout=30).stdout
    except Exception:
        return 0.0
    for line in out.splitlines():
        if "estimated duration" in line:
            try:
                return round(float(line.split(":")[1].split("sec")[0].strip()), 2)
            except Exception:
                return 0.0
    return 0.0


def split_name(stem: str):
    if " - " in stem:
        artist, title = stem.split(" - ", 1)
        return title.strip(), artist.strip()
    return stem.strip(), "Unknown"


def main():
    src = sys.argv[1] if len(sys.argv) > 1 else None
    if not src or not os.path.isdir(src):
        sys.exit("Cần đường dẫn thư mục nhạc")
    files = sorted(f for f in os.listdir(src) if os.path.splitext(f)[1].lower() in AUDIO)
    with ThreadPoolExecutor(max_workers=12) as pool:
        durations = list(pool.map(lambda f: duration(os.path.join(src, f)), files))
    items = []
    for f, d in zip(files, durations):
        title, artist = split_name(os.path.splitext(f)[0])
        items.append({"title": title, "artist": artist, "duration": d, "file": f})
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as fh:
        json.dump(items, fh, ensure_ascii=False, indent=1)
    total = sum(i["duration"] for i in items)
    print(f"✓ {len(items)} bài · {total/3600:.1f} giờ · {OUT}")
    print(f"  thiếu thời lượng: {sum(1 for i in items if i['duration'] <= 0)}")


if __name__ == "__main__":
    main()
