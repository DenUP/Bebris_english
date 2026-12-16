#!/usr/bin/env python3
"""Private, allowlisted lesson audio bridge. Only use sources you may download."""
import argparse
import hmac
import json
import math
import os
from pathlib import Path
import re
import secrets
import shutil
import socket
import subprocess
import tempfile
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Lock, BoundedSemaphore, Thread
from urllib.parse import urlsplit
from drive_media import fetch_media, DriveMediaError

ROOT = Path(__file__).resolve().parents[1]
CACHE = Path(os.environ.get("BEBRIS_CACHE_DIR", str(Path.home() / ".cache" / "bebris-english")))
CLOUD = os.environ.get("BEBRIS_CLOUD") == "1"
CLOUD_LIMIT = 128 * 1024 * 1024
MEDIA_SOURCE = os.environ.get("BEBRIS_MEDIA_SOURCE", "extractor")
PUBLIC = os.environ.get("BEBRIS_PUBLIC_BETA") == "1"
PUBLIC_JOBS = 12
PUBLIC_BYTES = 256 * 1024 * 1024
PUBLIC_REQUESTS = 3000


def from_private_drive(video_id, kind, target):
    filename = video_id + (".mp3" if kind == "audio" else ".video.mp4")
    print(f"{kind} {video_id}: reading private Drive", flush=True)
    try:
        return fetch_media(filename, target, os.environ.get("BEBRIS_DRIVE_FOLDER_ID", ""),
                           os.environ.get("BEBRIS_DRIVE_SERVICE_ACCOUNT_JSON", ""), CLOUD_LIMIT)
    except DriveMediaError as exc:
        print(f"{kind} {video_id}: {exc}", flush=True)
        raise

def extractor_options():
    # Bound source sizes; the cloud container uses Node for supported JS execution.
    return ["--max-filesize", "128M", "--js-runtimes", "node"] if CLOUD else []
VIDEO_ID = re.compile(r"[A-Za-z0-9_-]{11}")
# Only an explicitly matched mirror is used. Never guess VK IDs.
VK = {"EJEKg2lkjW4": "https://vk.com/video-227037029_456239110"}
# Only explicitly matched open publications/recordings are candidates.
BOOSTY_POSTS = json.loads((ROOT / "BebrisEnglish" / "boosty_catalog.json").read_text(encoding="utf-8"))
BOOSTY = {row["videoID"]: row["url"] for row in BOOSTY_POSTS}
BOOSTY_SECONDS = {row["videoID"]: row["seconds"] for row in BOOSTY_POSTS}
# Shared posts need a stable media identity, not merely a post URL or title.
BOOSTY_VIDEO_IDS = {row["videoID"]: row["boostyVideoID"] for row in BOOSTY_POSTS if "boostyVideoID" in row}
BOOSTY_PRIVATE_ONLY = {row["videoID"] for row in BOOSTY_POSTS if row.get("privateOnly") is True}
BOOSTY_MEDIA_ID = re.compile(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}")


def boosty_download_selection(video_id, url, directory):
    """Filter multi-video posts by the verified Boosty ID; fail closed if absent."""
    media_id = BOOSTY_VIDEO_IDS.get(video_id) if BOOSTY.get(video_id) == url else None
    if media_id is None:
        return ["--no-playlist"], str(directory / "source.%(ext)s"), "source"
    # The output filename independently confirms the selected entry's identity.
    return (["--yes-playlist", "--match-filter", f"id = {media_id}"],
            str(directory / "source.%(id)s.%(ext)s"), "source." + media_id)


def valid_boosty_catalog(ids):
    if len(BOOSTY_POSTS) != len(BOOSTY) or not set(BOOSTY).issubset(ids):
        return False
    if any(not isinstance(value, str) or not BOOSTY_MEDIA_ID.fullmatch(value)
           for value in BOOSTY_VIDEO_IDS.values()):
        return False
    groups = {}
    for video_id, url in BOOSTY.items():
        groups.setdefault(url, []).append(BOOSTY_VIDEO_IDS.get(video_id))
    # A shared post must specify a different exact media ID for every lesson.
    return all(len(group) == 1 or (None not in group and len(set(group)) == len(group))
               for group in groups.values())


def validate_boosty_duration(video_id, file):
    """Reject candidate recordings with an inconsistent timeline."""
    expected = BOOSTY_SECONDS[video_id]
    actual = float(subprocess.check_output([
        "ffprobe", "-v", "error", "-show_entries", "format=duration",
        "-of", "default=nw=1:nk=1", str(file)
    ], text=True, timeout=15).strip())
    if not math.isfinite(actual) or actual <= 0 or abs(actual - expected) > 2:
        print(f"Boosty {video_id}: duration mismatch: {actual} vs {expected}", flush=True)
        raise RuntimeError("Source duration does not match the catalog")
    print(f"Boosty {video_id}: duration verified {actual:.2f} s (expected {expected})", flush=True)


def boosty_url(url):
    return url in BOOSTY.values()


def audio_format(url):
    # Boosty's extractor reports named MP4 formats without codec/height metadata.
    return "low/lowest/tiny" if boosty_url(url) else "bestaudio/best"


def video_format(url):
    if boosty_url(url):
        return "low/medium/lowest"
    return ("bv*[height<=720][vcodec^=avc1]/b[height<=720][vcodec^=avc1]" if CLOUD else "bv*[height<=720][vcodec^=avc1]/bv*[height<=720]/b[height<=720]")


def catalog_ids(path=ROOT / "BebrisEnglish" / "catalog.json"):
    rows = json.loads(path.read_text(encoding="utf-8"))
    ids = {x["videoID"] for x in rows if isinstance(x.get("videoID"), str) and VIDEO_ID.fullmatch(x["videoID"])}
    if len(rows) != 1033 or len(ids) != 1033:
        raise ValueError("Expected complete catalog with 1033 unique video IDs")
    return ids


def candidates(video_id, sources):
    # In the cloud test, don't retry the already rejected YouTube source.
    if CLOUD and "boosty" in sources and video_id in BOOSTY:
        yield BOOSTY[video_id]
        return
    for source in sources:
        if source == "boosty" and video_id in BOOSTY:
            yield BOOSTY[video_id]
        if source == "vk" and video_id in VK:
            yield VK[video_id]
        if source == "youtube":
            yield "https://www.youtube.com/watch?v=" + video_id


def prepare_boosty_audio(video_id, url, cache):
    """Separate the download and processing stages; copy native audio if possible."""
    with tempfile.TemporaryDirectory(dir=cache) as tmp:
        directory = Path(tmp)
        stage = "download"
        try:
            print(f"audio {video_id}: downloading source MP4", flush=True)
            selection, template, source_base = boosty_download_selection(video_id, url, directory)
            subprocess.run([
                "yt-dlp", "--ignore-config", *selection, "--no-progress",
                *extractor_options(), "--socket-timeout", "15", "--retries", "1",
                "--fragment-retries", "1", "-f", audio_format(url),
                "-o", template, "--", url
            ], check=True, timeout=180, stdout=subprocess.DEVNULL)
            inputs = list(directory.glob(source_base + ".mp4"))
            if len(inputs) != 1 or not 0 < inputs[0].stat().st_size <= CLOUD_LIMIT:
                raise RuntimeError("Missing or oversized source MP4")
            source = inputs[0]
            print(f"audio {video_id}: source downloaded, {source.stat().st_size} bytes", flush=True)
            stage = "probe"
            validate_boosty_duration(video_id, source)
            codec = subprocess.check_output([
                "ffprobe", "-v", "error", "-select_streams", "a:0",
                "-show_entries", "stream=codec_name", "-of", "default=nw=1:nk=1", str(source)
            ], text=True, timeout=15).strip()
            if not codec:
                raise RuntimeError("No audio stream")
            stage = "audio processing"
            # AAC is natively playable on iOS. Avoid expensive lossy re-encoding.
            suffix = ".m4a" if codec == "aac" else ".mp3"
            copy = codec in ("aac", "mp3")
            encoding = ["-c:a", "copy"] if copy else ["-c:a", "libmp3lame", "-b:a", "64k"]
            output = directory / ("audio" + suffix)
            flags = ["-movflags", "+faststart"] if suffix == ".m4a" else []
            print(f"audio {video_id}: codec={codec}, operation={'copy' if copy else 'encode'}", flush=True)
            subprocess.run([
                "ffmpeg", "-nostdin", "-v", "error", "-y", "-threads", "1",
                "-i", str(source), "-map", "0:a:0", "-vn", "-sn", "-dn",
                *encoding, *flags, str(output)
            ], check=True, timeout=180, stdout=subprocess.DEVNULL)
            if not output.is_file() or not 0 < output.stat().st_size <= CLOUD_LIMIT:
                raise RuntimeError("Missing or oversized audio")
            validate_boosty_duration(video_id, output)
            target = cache / (video_id + suffix)
            output.replace(target)
            (cache / (video_id + ".source")).write_text(url, encoding="utf-8")
            print(f"audio {video_id}: {suffix} ready, {target.stat().st_size} bytes", flush=True)
            return target
        except (subprocess.SubprocessError, OSError, RuntimeError, ValueError) as exc:
            print(f"audio {video_id}: stage={stage}: {type(exc).__name__}", flush=True)
            raise RuntimeError("Boosty media preparation failed at " + stage) from None


def get_audio(video_id, ids, cache, sources):
    if video_id not in ids or not VIDEO_ID.fullmatch(video_id):
        raise ValueError("Unknown lesson")
    target = cache / (video_id + ".mp3")
    if target.is_file() and target.stat().st_size > 0:
        return target
    if CLOUD and MEDIA_SOURCE == "drive":
        return from_private_drive(video_id, "audio", target)
    if "boosty" in sources and video_id in BOOSTY and (CLOUD or video_id in BOOSTY_VIDEO_IDS):
        m4a = cache / (video_id + ".m4a")
        if m4a.is_file() and 0 < m4a.stat().st_size <= CLOUD_LIMIT:
            return m4a
        return prepare_boosty_audio(video_id, BOOSTY[video_id], cache)
    for url in candidates(video_id, sources):
        source = urlsplit(url).hostname
        print(f'audio {video_id}: starting {source}', flush=True)
        try:
            with tempfile.TemporaryDirectory(dir=cache) as tmp:
                output = Path(tmp) / "lesson.mp3"
                # No credentials, DRM bypass, playlist expansion, or arbitrary URL input.
                subprocess.run([
                    "yt-dlp", "--ignore-config", "--no-playlist", "--no-progress", *extractor_options(),
                    "--socket-timeout", "15", "--retries", "1", "--fragment-retries", "1",
                    "-f", audio_format(url), "-x", "--audio-format", "mp3",
                    "--audio-quality", "64K", "-o", str(Path(tmp) / "lesson.%(ext)s"),
                    "--", url
                ], check=True, timeout=180, stdout=subprocess.DEVNULL)
                if output.is_file() and 0 < output.stat().st_size and (not CLOUD or output.stat().st_size <= CLOUD_LIMIT):
                    output.replace(target)
                    (cache / (video_id + ".source")).write_text(url, encoding="utf-8")
                    return target
        except (subprocess.SubprocessError, OSError) as exc:
            print(f"audio {video_id}: {source}: {type(exc).__name__}", flush=True)
            continue
    raise RuntimeError("No accessible authorized audio source")


def get_video(video_id, ids, cache, sources):
    """Prepare a silent H.264 picture, using the audio's source when recorded."""
    if video_id not in ids or not VIDEO_ID.fullmatch(video_id):
        raise ValueError("Unknown lesson")
    target = cache / (video_id + ".video.mp4")
    if target.is_file() and target.stat().st_size > 0:
        return target
    if CLOUD and MEDIA_SOURCE == "drive":
        return from_private_drive(video_id, "video", target)
    allowed = list(candidates(video_id, sources))
    source_file = cache / (video_id + ".source")
    if source_file.is_file():
        source = source_file.read_text(encoding="utf-8").strip()
        allowed = [source] if source in allowed else []
    for url in allowed:
        source = urlsplit(url).hostname
        print(f"video {video_id}: starting {source}", flush=True)
        try:
            with tempfile.TemporaryDirectory(dir=cache) as tmp:
                directory = Path(tmp)
                selection, template, source_base = boosty_download_selection(video_id, url, directory)
                subprocess.run([
                    "yt-dlp", "--ignore-config", *selection, "--no-progress", *extractor_options(),
                    "--socket-timeout", "15", "--retries", "1", "--fragment-retries", "1",
                    "-f", video_format(url),
                    "-o", template, "--", url
                ], check=True, timeout=300, stdout=subprocess.DEVNULL)
                pattern = source_base + (".mp4" if source_base != "source" else ".*")
                inputs = [p for p in directory.glob(pattern) if p.is_file()]
                if len(inputs) != 1:
                    continue
                output = directory / "picture.mp4"
                if boosty_url(url):
                    validate_boosty_duration(video_id, inputs[0])
                codec = subprocess.check_output([
                    "ffprobe", "-v", "error", "-select_streams", "v:0",
                    "-show_entries", "stream=codec_name", "-of", "default=nw=1:nk=1", str(inputs[0])
                ], text=True, timeout=15).strip()
                if CLOUD and codec != "h264":
                    continue  # Avoid expensive software transcoding on the free cloud instance.
                encoding = ["-c:v", "copy"] if codec == "h264" else [
                    "-c:v", "libx264", "-preset", "fast", "-crf", "24", "-pix_fmt", "yuv420p"
                ]
                subprocess.run([
                    "ffmpeg", "-nostdin", "-v", "error", "-y", "-i", str(inputs[0]),
                    "-map", "0:v:0", "-an", "-sn", "-dn", *encoding,
                    "-movflags", "+faststart", str(output)
                ], check=True, timeout=420, stdout=subprocess.DEVNULL)
                if output.is_file() and 0 < output.stat().st_size and (not CLOUD or output.stat().st_size <= CLOUD_LIMIT):
                    if boosty_url(url):
                        validate_boosty_duration(video_id, output)
                    output.replace(target)
                    return target
        except (subprocess.SubprocessError, OSError, RuntimeError, ValueError) as exc:
            print(f"video {video_id}: {source}: {type(exc).__name__}", flush=True)
            continue
    raise RuntimeError("No accessible authorized matching video source")


def make_handler(ids, cache, sources, token):
    lock = Lock()
    active = set()
    audio_slots = BoundedSemaphore(1 if CLOUD else 2)
    video_slots = BoundedSemaphore(1)
    # Separate preparation from transfer. Keep at most one prepared file per
    # media type for 10 minutes, so unattended jobs cannot fill the free disk.
    prepared = {}
    failed = {}
    public_budget = {"day": -1, "jobs": 0, "bytes": 0, "requests": 0}

    def budget_take(key, amount, limit):
        # Called with lock held. Process-local UTC-day guard, not billing control.
        day = int(time.time() // 86400)
        if day != public_budget["day"]:
            public_budget.update(day=day, jobs=0, bytes=0, requests=0)
        if public_budget[key] + amount > limit:
            return False
        public_budget[key] += amount
        return True

    def prepare(job, slots):
        kind, video_id = job
        media = None
        try:
            media = get_video(video_id, ids, cache, sources) if kind == "video" else get_audio(video_id, ids, cache, sources)
            print(f"{kind} {video_id}: prepared {media.stat().st_size} bytes", flush=True)
            with lock:
                for old, (path, _) in list(prepared.items()):
                    if old[0] == kind and old != job and old not in active:
                        path.unlink(missing_ok=True)
                        prepared.pop(old, None)
                prepared[job] = (media, time.monotonic())
        except Exception as exc:
            print(f"{kind} {video_id}: preparation failed: {type(exc).__name__}", flush=True)
            with lock:
                failed[job] = time.monotonic()
        finally:
            with lock:
                active.discard(job)
                slots.release()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            # The request path contains the secret; do not log it.
            pass

        def do_GET(self):
            request_path = urlsplit(self.path).path
            if request_path == "/healthz":
                self.send_response(200)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            public = CLOUD and request_path.startswith("/public/")
            if public:
                if not PUBLIC or MEDIA_SOURCE != "extractor" or list(sources) != ["boosty"]:
                    self.send_error(404)
                    return
                with lock:
                    admitted = budget_take("requests", 1, PUBLIC_REQUESTS)
                if not admitted:
                    self.send_error(429, "Public beta request limit")
                    return
                self.connection.settimeout(30)
                path = ["", token] + request_path.split("/")[2:]
            else:
                path = request_path.split("/")
            if CLOUD and not public:
                # The public URL never contains the secret. Only an Authorization
                # header is accepted in cloud mode; local legacy routes remain.
                if not hmac.compare_digest(self.headers.get("Authorization", ""), "Bearer " + token):
                    self.send_error(404)
                    return
                path = ["", token] + path[1:]
            if len(path) == 3 and hmac.compare_digest(path[1], token) and path[2] == "health":
                self.send_response(200)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            polling = CLOUD and len(path) == 5 and path[2] == "prepare"
            if polling:
                path = path[:2] + path[3:]
            if len(path) != 4 or not hmac.compare_digest(path[1], token) or path[2] not in ("audio", "video"):
                self.send_error(404)
                return
            name = path[3]
            is_video = path[2] == "video"
            suffix = ".mp4" if is_video else ".mp3"
            video_id = name.removesuffix(suffix)
            if not name.endswith(suffix) or video_id not in ids:
                self.send_error(404)
                return
            if public and (video_id not in BOOSTY or video_id in BOOSTY_PRIVATE_ONLY):
                self.send_error(404, "Lesson not available in public catalog")
                return
            job = (path[2], video_id)
            slots = video_slots if is_video else audio_slots
            if polling:
                with lock:
                    now = time.monotonic()
                    for old, (path, timestamp) in list(prepared.items()):
                        if old not in active and now - timestamp > 600:
                            path.unlink(missing_ok=True)
                            prepared.pop(old, None)
                    for old, timestamp in list(failed.items()):
                        if now - timestamp > 30:
                            failed.pop(old, None)
                    if job in active:
                        status = 202
                    elif job in prepared and prepared[job][0].is_file():
                        status = 200
                    elif job in failed:
                        status = 502
                    elif not slots.acquire(blocking=False):
                        status = 503
                    elif public and not budget_take("jobs", 1, PUBLIC_JOBS):
                        slots.release()
                        status = 429
                    else:
                        active.add(job)
                        Thread(target=prepare, args=(job, slots), daemon=True).start()
                        status = 202
                self.send_response(status)
                self.send_header("Content-Length", "0")
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                return
            with lock:
                if public and (job not in prepared or not prepared[job][0].is_file()):
                    self.send_error(409, "Prepare the lesson first")
                    return
                if job in active or not slots.acquire(blocking=False):
                    self.send_error(503, "Source busy; retry later")
                    return
                active.add(job)
            media = None
            try:
                try:
                    if public:
                        media = prepared[job][0]
                        with lock:
                            allowed = budget_take("bytes", media.stat().st_size, PUBLIC_BYTES)
                        if not allowed:
                            self.send_error(429, "Public beta transfer limit")
                            return
                    else:
                        media = get_video(video_id, ids, cache, sources) if is_video else get_audio(video_id, ids, cache, sources)
                except (ValueError, RuntimeError, OSError):
                    self.send_error(502, "Audio source unavailable")
                    return
                self.send_response(200)
                actual_suffix = ".m4a" if not is_video and media.suffix.lower() == ".m4a" else suffix
                mime = "video/mp4" if is_video else ("audio/mp4" if actual_suffix == ".m4a" else "audio/mpeg")
                self.send_header("Content-Type", mime)
                self.send_header("Content-Length", str(media.stat().st_size))
                self.send_header("Content-Disposition", 'attachment; filename="' + video_id + actual_suffix + '"')
                self.send_header("Cache-Control", "private, no-store")
                self.end_headers()
                with media.open("rb") as stream:
                    shutil.copyfileobj(stream, self.wfile)
            except (BrokenPipeError, ConnectionResetError, TimeoutError):
                pass
            finally:
                if CLOUD and not public and media is not None:
                    try:
                        media.unlink(missing_ok=True)
                    except OSError:
                        pass
                with lock:
                    if not public:
                        prepared.pop(job, None)
                    active.discard(job)
                    slots.release()

    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=int(os.environ.get("PORT", "8765")))
    parser.add_argument("--bind", default="0.0.0.0", help="Use 127.0.0.1 behind a private HTTPS proxy")
    parser.add_argument("--sources", nargs="+", choices=["boosty", "vk", "youtube"], default=["boosty"] if CLOUD else ["vk", "youtube"])
    args = parser.parse_args()
    if CLOUD and MEDIA_SOURCE not in ("drive", "extractor"):
        parser.error("Unknown BEBRIS_MEDIA_SOURCE")
    if CLOUD and MEDIA_SOURCE == "drive" and (
        not os.environ.get("BEBRIS_DRIVE_FOLDER_ID") or not os.environ.get("BEBRIS_DRIVE_SERVICE_ACCOUNT_JSON")
    ):
        parser.error("Private Drive configuration is incomplete")
    for tool in ("yt-dlp", "ffmpeg", "ffprobe"):
        if not shutil.which(tool):
            parser.error(f"Install {tool} first")
    ids = catalog_ids()
    if not valid_boosty_catalog(ids):
        parser.error("Invalid Boosty catalog")
    CACHE.mkdir(mode=0o700, parents=True, exist_ok=True)
    if CLOUD:
        token = os.environ.get("BEBRIS_BRIDGE_TOKEN", "").strip()
    else:
        token_file = CACHE / "bridge-token"
        if not token_file.exists():
            fd = os.open(token_file, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
            with os.fdopen(fd, "w") as stream:
                stream.write(secrets.token_urlsafe(24))
        token = token_file.read_text().strip()
    if not re.fullmatch(r"[A-Za-z0-9_-]{32,}", token):
        raise ValueError("Missing or invalid bridge token (32+ URL-safe characters)")
    try:
        local_name = subprocess.check_output(["scutil", "--get", "LocalHostName"], text=True).strip() + ".local"
    except (OSError, subprocess.SubprocessError):
        local_name = socket.gethostname()
    with ThreadingHTTPServer((args.bind, args.port), make_handler(ids, CACHE, args.sources, token)) as http:
        if CLOUD:
            print(f"Bebris bridge listening on port {args.port}; private HTTPS access via hosting proxy.", flush=True)
        else:
            print("Copy this private address into the iPhone app (same trusted Wi-Fi):", flush=True)
            print(f"http://{local_name}:{args.port}/{token}", flush=True)
            print("Keep this terminal open while downloading. Ctrl+C stops the server.", flush=True)
            print("Use only sources you are allowed to download. Do not expose this HTTP port to the internet.", flush=True)
        try:
            http.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
