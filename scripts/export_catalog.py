#!/usr/bin/env python3
"""One-time, development-machine-only export of playlist metadata. No media downloads."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import tempfile

PLAYLIST = "PLD6SPjEPomaustGSgYNsn3V62BTQeH85X"
URL = "https://www.youtube.com/playlist?list=" + PLAYLIST
COUNT = 1033
TARGET = Path(__file__).resolve().parents[1] / "BebrisEnglish" / "catalog.json"
ANCHORS = {1: "Hp9wUEDasY4", 9: "nPXmJZx60K0", 10: "EJEKg2lkjW4", 11: "oo6HUQd7fnE", 12: "arCOcpSlsNE", 13: "g54X7P-QMQ8"}

def convert(data):
    if data.get("id") != PLAYLIST:
        raise ValueError("Wrong playlist ID")
    entries = data.get("entries")
    if not isinstance(entries, list) or len(entries) != COUNT:
        raise ValueError(f"Expected {COUNT} videos, received {len(entries) if isinstance(entries, list) else 0}")
    out = []
    for index, entry in enumerate(entries, 1):
        if not isinstance(entry, dict):
            raise ValueError(f"Missing video at {index}")
        if entry.get("playlist_index", index) != index:
            raise ValueError(f"Unexpected position at {index}")
        video_id, title = entry.get("id"), entry.get("title")
        if not isinstance(video_id, str) or not re.fullmatch(r"[A-Za-z0-9_-]{11}", video_id):
            raise ValueError(f"Invalid ID at {index}")
        if not isinstance(title, str) or not title.strip() or title.strip().lower() in {"[private video]", "[deleted video]", "private video", "deleted video"}:
            raise ValueError(f"Missing or unavailable title at {index}")
        if index in ANCHORS and ANCHORS[index] != video_id:
            raise ValueError(f"Playlist ordering changed at {index}")
        seconds = entry.get("duration")
        out.append(dict(index=index, title=title.strip(), videoID=video_id,
                        seconds=int(seconds) if isinstance(seconds, (int, float)) and seconds > 0 else None))
    return out

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, help="Use a previously exported yt-dlp JSON instead of network")
    args = parser.parse_args()
    if args.input:
        data = json.loads(args.input.read_text(encoding="utf-8"))
    else:
        result = subprocess.run(["yt-dlp", "--ignore-config", "--flat-playlist", "--skip-download",
                                 "--dump-single-json", "--no-warnings", "--", URL],
                                check=True, stdout=subprocess.PIPE, text=True, encoding="utf-8")
        data = json.loads(result.stdout)
    rows = convert(data)
    if TARGET.exists():
        previous = json.loads(TARGET.read_text(encoding="utf-8"))
        for old, new in zip(previous, rows):
            if old.get("videoID") and old["videoID"] != new["videoID"]:
                raise ValueError(f"Previously recorded video moved at position {new['index']}; refusing to remap progress")
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=TARGET.parent, delete=False) as temp:
        path = Path(temp.name)
        json.dump(rows, temp, ensure_ascii=False, indent=2)
        temp.write("\n")
    path.replace(TARGET)
    print(f"Saved {len(rows)} videos to {TARGET}")

if __name__ == "__main__":
    main()
