#!/usr/bin/env python3
"""Configure a private iOS build once and test the deployed bridge without logging its secret."""
import argparse
import getpass
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request
import urllib.error
import json

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / "Config" / "Private.xcconfig"
BASE = "https://bebris-english-bridge.onrender.com"
TOKEN_PATTERN = r"[A-Za-z0-9_-]{32,}"

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None

def request(path, token, timeout):
    opener = urllib.request.build_opener(NoRedirect())
    return opener.open(urllib.request.Request(BASE + path, headers={"Authorization": "Bearer " + token}), timeout=timeout)

def configure():
    token = getpass.getpass("BEBRIS_BRIDGE_TOKEN (Render → Environment): ").strip()
    if not re.fullmatch(TOKEN_PATTERN, token):
        raise ValueError("Invalid token format.")
    CONFIG.parent.mkdir(parents=True, exist_ok=True)
    fd, name = tempfile.mkstemp(prefix=".cloud-", dir=CONFIG.parent)
    try:
        with os.fdopen(fd, "w") as file:
            file.write("BEBRIS_BRIDGE_TOKEN = " + token + "\n")
        os.replace(name, CONFIG)
    finally:
        if os.path.exists(name):
            os.unlink(name)
    print("Local Xcode configuration saved. Do not share or commit it.", flush=True)
    return token

def saved_token():
    match = re.fullmatch(r"BEBRIS_BRIDGE_TOKEN = (" + TOKEN_PATTERN + r")\s*", CONFIG.read_text())
    if not match:
        raise ValueError("Local configuration is missing or invalid.")
    return match.group(1)

def verify(token, position, health_only):
    print("Connecting to Render (cold start possible)...", flush=True)
    with request("/health", token, 110) as response:
        print("Authenticated health:", response.status, flush=True)
    if health_only:
        return
    entries = json.loads((ROOT / "BebrisEnglish" / "catalog.json").read_text())
    if not 1 <= position <= len(entries):
        raise ValueError("Video position out of range.")
    video_id = entries[position-1]["videoID"]
    if not re.fullmatch(r"[A-Za-z0-9_-]{11}", video_id):
        raise ValueError("Invalid catalog video ID.")
    print("Requesting audio for video", position, "(may take a few minutes)...", flush=True)
    deadline = time.monotonic() + 420
    while time.monotonic() < deadline:
        try:
            with request("/prepare/audio/" + video_id + ".mp3", token, 25) as response:
                status = response.status
        except urllib.error.HTTPError as error:
            if error.code != 503:
                raise
            status = 503
        if status == 200:
            print("Server preparation complete.", flush=True)
            break
        if status not in (202, 503):
            raise ValueError(f"Unexpected preparation status {status}")
        print(f"Preparation status: {status}", flush=True)
        time.sleep(4)
    else:
        raise TimeoutError("Server preparation deadline exceeded")
    with tempfile.TemporaryDirectory() as directory:
        total = 0
        with request("/audio/" + video_id + ".mp3", token, 100) as response:
            mime = response.headers.get_content_type()
            suffixes = {"audio/mpeg": ".mp3", "audio/mp4": ".m4a"}
            if mime not in suffixes:
                raise ValueError("Response is not supported audio.")
            target = Path(directory) / ("lesson" + suffixes[mime])
            with target.open("wb") as file:
                while chunk := response.read(65536):
                    total += len(chunk)
                    if total > 128 * 1024 * 1024:
                        raise ValueError("Response exceeds size limit.")
                    file.write(chunk)
            expected = response.headers.get("Content-Length")
            if expected is not None and total != int(expected):
                raise ValueError("Incomplete download.")
        if not total:
            raise ValueError("Empty file.")
        if not shutil.which("ffprobe"):
            print(f"Received {total:,} bytes of {mime}; ffprobe unavailable, decoding not verified.")
            return
        probe = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries", "stream=codec_name:format=duration", "-of", "json", str(target)], capture_output=True, text=True, timeout=30, check=True)
        data = json.loads(probe.stdout)
        streams = data.get("streams", [])
        duration = float(data.get("format", {}).get("duration", 0))
        codec = "aac" if mime == "audio/mp4" else "mp3"
        if not streams or streams[0].get("codec_name") != codec or duration <= 0:
            raise ValueError("Invalid audio stream.")
        if abs(duration - entries[position-1]["seconds"]) > 2:
            raise ValueError("Audio duration differs from catalog.")
        print(f"PASS: valid {codec.upper()} ({target.suffix}), {total:,} bytes, duration {duration:.1f} seconds.", flush=True)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--test-only", action="store_true")
    parser.add_argument("--health-only", action="store_true")
    parser.add_argument("--position", type=int, default=10)
    args = parser.parse_args()
    try:
        token = saved_token() if args.test_only else configure()
        verify(token, args.position, args.health_only)
    except urllib.error.HTTPError as error:
        print(f"FAIL: HTTP {error.code}. Check Render logs; no credentials printed.", file=sys.stderr)
        return 1
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"FAIL: {type(error).__name__}. Check network, token configuration or media source.", file=sys.stderr)
        return 1
    return 0

if __name__ == "__main__":
    sys.exit(main())
