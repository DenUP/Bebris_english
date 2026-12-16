import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import subprocess
import threading
import time
from urllib.request import urlopen, Request
from urllib.error import HTTPError
import audio_bridge as bridge


class BridgeTests(unittest.TestCase):
    def test_complete_catalog(self):
        self.assertEqual(len(bridge.catalog_ids()), 1033)
        self.assertIn("EJEKg2lkjW4", bridge.catalog_ids())

    def test_sources(self):
        urls = list(bridge.candidates("EJEKg2lkjW4", ["vk", "youtube"]))
        self.assertEqual(len(urls), 2)
        self.assertTrue(urls[0].startswith("https://vk.com/video-"))
        self.assertEqual(list(bridge.candidates("oo6HUQd7fnE", ["vk"])), [])

    def test_cache_and_allowlist(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            video = "EJEKg2lkjW4"
            target = cache / (video + ".mp3")
            target.write_bytes(b"test audio")
            with patch.object(bridge.subprocess, "run") as run:
                self.assertEqual(bridge.get_audio(video, {video}, cache, ["youtube"]), target)
                with self.assertRaises(ValueError):
                    bridge.get_audio("../bad", {video}, cache, ["youtube"])
                run.assert_not_called()

    def test_fallback_and_atomic_output(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            video = "EJEKg2lkjW4"
            def fake_run(args, **kwargs):
                if args[-1].startswith("https://vk.com/"):
                    raise subprocess.CalledProcessError(1, args)
                output = Path(args[args.index("-o") + 1].replace("%(ext)s", "mp3"))
                output.write_bytes(b"test audio")
            with patch.object(bridge.subprocess, "run", side_effect=fake_run) as run:
                self.assertEqual(bridge.get_audio(video, {video}, cache, ["vk", "youtube"]).read_bytes(), b"test audio")
                self.assertEqual(run.call_count, 2)

    def test_video_cache_and_allowlist(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            video = "EJEKg2lkjW4"
            target = cache / (video + ".video.mp4")
            target.write_bytes(b"test picture")
            with patch.object(bridge.subprocess, "run") as run:
                self.assertEqual(bridge.get_video(video, {video}, cache, ["youtube"]), target)
                with self.assertRaises(ValueError):
                    bridge.get_video("../bad", {video}, cache, ["youtube"])
                run.assert_not_called()

    def test_video_uses_audio_source_and_strips_audio(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            video = "EJEKg2lkjW4"
            url = "https://www.youtube.com/watch?v=" + video
            (cache / (video + ".source")).write_text(url)
            def fake_run(args, **kwargs):
                if args[0] == "yt-dlp":
                    self.assertEqual(args[-1], url)
                    Path(args[args.index("-o") + 1].replace("%(ext)s", "webm")).write_bytes(b"source")
                else:
                    self.assertIn("-an", args)
                    self.assertIn("libx264", args)
                    Path(args[-1]).write_bytes(b"picture")
            with patch.object(bridge.subprocess, "check_output", return_value="vp9"), patch.object(bridge.subprocess, "run", side_effect=fake_run) as run:
                self.assertEqual(bridge.get_video(video, {video}, cache, ["vk", "youtube"]).read_bytes(), b"picture")
                self.assertEqual(run.call_count, 2)

    def test_video_does_not_switch_known_source(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            video = "EJEKg2lkjW4"
            (cache / (video + ".source")).write_text("https://www.youtube.com/watch?v=" + video)
            with patch.object(bridge.subprocess, "run", side_effect=subprocess.CalledProcessError(1, ["yt-dlp"])) as run:
                with self.assertRaises(RuntimeError):
                    bridge.get_video(video, {video}, cache, ["vk", "youtube"])
                self.assertEqual(run.call_count, 1)

    def test_video_h264_avoids_reencoding(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            video = "EJEKg2lkjW4"
            def fake_run(args, **kwargs):
                if args[0] == "yt-dlp":
                    Path(args[args.index("-o") + 1].replace("%(ext)s", "mp4")).write_bytes(b"source")
                else:
                    self.assertIn("copy", args)
                    self.assertIn("-an", args)
                    self.assertNotIn("libx264", args)
                    Path(args[-1]).write_bytes(b"picture")
            with patch.object(bridge.subprocess, "check_output", return_value="h264"), patch.object(bridge.subprocess, "run", side_effect=fake_run):
                self.assertEqual(bridge.get_video(video, {video}, cache, ["youtube"]).read_bytes(), b"picture")

    def test_health_and_audio_while_video_prepares(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            video = "EJEKg2lkjW4"
            token = "test-token"
            started, release = threading.Event(), threading.Event()
            audio = cache / "audio.mp3"
            picture = cache / "picture.mp4"
            audio.write_bytes(b"audio")
            picture.write_bytes(b"picture")
            def slow_video(*args):
                started.set()
                if not release.wait(5):
                    raise RuntimeError("test timed out")
                return picture
            handler = bridge.make_handler({video}, cache, ["youtube"], token)
            with bridge.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
                thread = threading.Thread(target=server.serve_forever, daemon=True)
                thread.start()
                base = f"http://127.0.0.1:{server.server_port}"
                def request_video():
                    with urlopen(f"{base}/{token}/video/{video}.mp4", timeout=8) as response:
                        response.read()
                try:
                    with patch.object(bridge, "get_video", side_effect=slow_video), patch.object(bridge, "get_audio", return_value=audio):
                        worker = threading.Thread(target=request_video, daemon=True)
                        worker.start()
                        try:
                            self.assertTrue(started.wait(3))
                            with urlopen(f"{base}/{token}/health", timeout=3) as response:
                                self.assertEqual(response.status, 200)
                            with self.assertRaises(HTTPError) as error:
                                urlopen(f"{base}/wrong/health", timeout=3)
                            self.assertEqual(error.exception.code, 404)
                            with urlopen(f"{base}/{token}/audio/{video}.mp3", timeout=3) as response:
                                self.assertEqual(response.read(), b"audio")
                            with self.assertRaises(HTTPError) as error:
                                urlopen(f"{base}/{token}/video/{video}.mp4", timeout=3)
                            self.assertEqual(error.exception.code, 503)
                        finally:
                            release.set()
                            worker.join(8)
                finally:
                    server.shutdown()
                    thread.join(3)

    def test_cloud_health_and_header_auth(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            video = "EJEKg2lkjW4"
            token = "a" * 64
            media = cache / "audio.mp3"
            media.write_bytes(b"audio")
            with patch.object(bridge, "CLOUD", True), patch.object(bridge, "get_audio", return_value=media):
                handler = bridge.make_handler({video}, cache, ["youtube"], token)
                with bridge.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
                    thread = threading.Thread(target=server.serve_forever, daemon=True)
                    thread.start()
                    base = f"http://127.0.0.1:{server.server_port}"
                    try:
                        with urlopen(base + "/healthz", timeout=3) as response:
                            self.assertEqual(response.status, 200)
                        for path in ("/health", f"/{token}/health"):
                            with self.assertRaises(HTTPError) as error:
                                urlopen(base + path, timeout=3)
                            self.assertEqual(error.exception.code, 404)
                        headers = {"Authorization": "Bearer " + token}
                        with urlopen(Request(base + "/health", headers=headers), timeout=3) as response:
                            self.assertEqual(response.status, 200)
                        with urlopen(Request(base + f"/audio/{video}.mp3", headers=headers), timeout=3) as response:
                            self.assertEqual(response.read(), b"audio")
                        with self.assertRaises(HTTPError) as error:
                            urlopen(Request(base + "/audio/unknown.mp3", headers=headers), timeout=3)
                        self.assertEqual(error.exception.code, 404)
                    finally:
                        server.shutdown()
                        thread.join(3)
            self.assertFalse(media.exists())

    def test_cloud_prepare_poll_then_download(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            video = "EJEKg2lkjW4"
            token = "b" * 64
            media = cache / (video + ".mp3")
            started, release = threading.Event(), threading.Event()
            def slow_audio(*args):
                started.set()
                if not release.wait(5):
                    raise RuntimeError("test timed out")
                media.write_bytes(b"audio")
                return media
            with patch.object(bridge, "CLOUD", True), patch.object(bridge, "get_audio", side_effect=slow_audio) as run:
                handler = bridge.make_handler({video}, cache, ["youtube"], token)
                with bridge.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
                    thread = threading.Thread(target=server.serve_forever, daemon=True)
                    thread.start()
                    base = f"http://127.0.0.1:{server.server_port}"
                    headers = {"Authorization": "Bearer " + token}
                    endpoint = base + f"/prepare/audio/{video}.mp3"
                    try:
                        with urlopen(Request(endpoint, headers=headers), timeout=2) as response:
                            self.assertEqual(response.status, 202)
                        self.assertTrue(started.wait(2))
                        with urlopen(Request(endpoint, headers=headers), timeout=2) as response:
                            self.assertEqual(response.status, 202)
                        self.assertEqual(run.call_count, 1)
                        release.set()
                        for _ in range(50):
                            with urlopen(Request(endpoint, headers=headers), timeout=2) as response:
                                if response.status == 200:
                                    break
                            time.sleep(0.02)
                        else:
                            self.fail("Preparation never completed")
                        with urlopen(Request(base + f"/audio/{video}.mp3", headers=headers), timeout=2) as response:
                            self.assertEqual(response.read(), b"audio")
                    finally:
                        release.set()
                        server.shutdown()
                        thread.join(3)

    def test_boosty_pilot_mapping_and_formats(self):
        video = "oo6HUQd7fnE"
        url = bridge.BOOSTY[video]
        self.assertIn(video, bridge.catalog_ids())
        with patch.object(bridge, "CLOUD", True):
            self.assertEqual(list(bridge.candidates(video, ["boosty", "vk", "youtube"])), [url])
            self.assertEqual(list(bridge.candidates("EJEKg2lkjW4", ["boosty", "vk"])), [bridge.BOOSTY["EJEKg2lkjW4"]])
            self.assertEqual(list(bridge.candidates("jMCOyUgKhqU", ["boosty"])), [bridge.BOOSTY["jMCOyUgKhqU"]])
            self.assertEqual(list(bridge.candidates("OHIMU1eRgrI", ["boosty"])), [])
        self.assertEqual(bridge.audio_format(url), "low/lowest/tiny")
        self.assertEqual(bridge.video_format(url), "low/medium/lowest")

    def test_boosty_audio_uses_named_format(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            video = "oo6HUQd7fnE"
            def fake_run(args, **kwargs):
                if args[0] == "yt-dlp":
                    self.assertEqual(args[args.index("-f") + 1], "low/lowest/tiny")
                    self.assertEqual(args[-1], bridge.BOOSTY[video])
                    Path(args[args.index("-o") + 1].replace("%(ext)s", "mp4")).write_bytes(b"video")
                else:
                    self.assertEqual(args[0], "ffmpeg")
                    self.assertEqual(args[args.index("-c:a") + 1], "copy")
                    Path(args[-1]).write_bytes(b"audio")
            with patch.object(bridge, "CLOUD", True), patch.object(bridge, "MEDIA_SOURCE", "extractor"), patch.object(bridge.subprocess, "run", side_effect=fake_run) as run, patch.object(bridge.subprocess, "check_output", side_effect=["2095.9", "aac", "2095.9"]):
                result = bridge.get_audio(video, {video}, cache, ["boosty", "youtube"])
                self.assertEqual(result.suffix, ".m4a")
                self.assertEqual(result.read_bytes(), b"audio")
                self.assertEqual(bridge.get_audio(video, {video}, cache, ["boosty", "youtube"]), result)
                self.assertEqual(run.call_count, 2)

    def test_cloud_m4a_response(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            video = "oo6HUQd7fnE"
            token = "c" * 64
            media = cache / (video + ".m4a")
            media.write_bytes(b"audio")
            with patch.object(bridge, "CLOUD", True), patch.object(bridge, "get_audio", return_value=media):
                handler = bridge.make_handler({video}, cache, ["boosty"], token)
                with bridge.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
                    thread = threading.Thread(target=server.serve_forever, daemon=True)
                    thread.start()
                    try:
                        url = f"http://127.0.0.1:{server.server_port}/audio/{video}.mp3"
                        with urlopen(Request(url, headers={"Authorization": "Bearer " + token}), timeout=3) as response:
                            self.assertEqual(response.headers.get_content_type(), "audio/mp4")
                            self.assertIn(video + ".m4a", response.headers["Content-Disposition"])
                            self.assertEqual(response.read(), b"audio")
                    finally:
                        server.shutdown()
                        thread.join(3)

    def test_expanded_boosty_catalog(self):
        self.assertEqual(len(bridge.BOOSTY_POSTS), 202)
        self.assertEqual(len(bridge.BOOSTY), 202)
        self.assertEqual(len(set(bridge.BOOSTY.values())), 177)
        self.assertEqual(len(set(bridge.BOOSTY) - bridge.BOOSTY_PRIVATE_ONLY), 177)
        self.assertEqual(len(bridge.BOOSTY_PRIVATE_ONLY), 25)
        self.assertEqual(len(bridge.BOOSTY_VIDEO_IDS), 50)
        self.assertTrue(bridge.valid_boosty_catalog(bridge.catalog_ids()))
        catalog = {row["videoID"]: row for row in json.loads((bridge.ROOT / "BebrisEnglish" / "catalog.json").read_text())}
        for row in bridge.BOOSTY_POSTS:
            self.assertEqual(catalog[row["videoID"]]["seconds"], row["seconds"])
            self.assertEqual(catalog[row["videoID"]]["index"], row["index"])
            self.assertLess(row["index"], 552)
            self.assertRegex(row["url"], r"^https://boosty\.to/englishplaylists/posts/[0-9a-f-]{36}$")
        self.assertIn("arCOcpSlsNE", bridge.BOOSTY)
        self.assertIn("g54X7P-QMQ8", bridge.BOOSTY)
        self.assertIn("3rBR7sKA4Eo", bridge.BOOSTY)
        self.assertIn("3rBR7sKA4Eo", bridge.BOOSTY_PRIVATE_ONLY)
        self.assertIn("b34X_3Nb-cE", bridge.BOOSTY_PRIVATE_ONLY)

    def test_all_verified_shared_posts_have_separate_practice_records(self):
        expected = {str(n) + ".1" for n in (1, 2, 3, 4, 6, 7, 8, 9, 10, 14, 15, 16, 17, 20, 26, 28, 33, 49, 50, 51, 52, 53, 54, 55, 56)}
        rows = {r["number"]: r for r in bridge.BOOSTY_POSTS}
        self.assertEqual({r["number"] for r in bridge.BOOSTY_POSTS if r.get("privateOnly")}, expected)
        seen = set()
        for practice_number in expected:
            practice = rows[practice_number]
            theory = rows[practice_number.removesuffix(".1")]
            self.assertEqual(practice["index"], theory["index"] + 1)
            self.assertEqual(practice["url"], theory["url"])
            self.assertNotEqual(practice["boostyVideoID"], theory["boostyVideoID"])
            for row in (theory, practice):
                self.assertEqual(row["match"], "verified_video_metadata")
                media_id = row["boostyVideoID"]
                self.assertNotIn(media_id, seen)
                seen.add(media_id)
                options, template, base = bridge.boosty_download_selection(row["videoID"], row["url"], Path("tmp"))
                self.assertEqual(options, ["--yes-playlist", "--match-filter", "id = " + media_id])
                self.assertEqual(Path(template).name, "source.%(id)s.%(ext)s")
                self.assertEqual(base, "source." + media_id)
        self.assertEqual(len(seen), 50)

    def test_multi_video_post_identity_and_audio_video(self):
        for lesson, media_id, seconds in (
            ("g54X7P-QMQ8", "2a988347-a9bb-4f5b-af60-3ae4c0d345af", "1807"),
            ("3rBR7sKA4Eo", "057b9483-5f2c-4d89-8a06-39a290a9b7e1", "1721"),
            ("006VR_z3iYc", "8cd79a4f-1ac0-4f43-a3f1-56cb6a7b13a6", "1336"),
            ("b34X_3Nb-cE", "87dd6f0c-aaf5-4d29-8c63-4820a2fa1510", "1380"),
        ):
            with self.subTest(lesson=lesson), tempfile.TemporaryDirectory() as tmp:
                cache = Path(tmp)
                def fake_run(args, **kwargs):
                    if args[0] == "yt-dlp":
                        self.assertIn("--yes-playlist", args)
                        self.assertNotIn("--no-playlist", args)
                        self.assertEqual(args[args.index("--match-filter") + 1], "id = " + media_id)
                        self.assertEqual(args[-1], bridge.BOOSTY[lesson])
                        template = args[args.index("-o") + 1]
                        self.assertIn("%(id)s", template)
                        Path(template.replace("%(id)s", media_id).replace("%(ext)s", "mp4")).write_bytes(b"video")
                    else:
                        self.assertIn("copy", args)
                        Path(args[-1]).write_bytes(b"media")
                with patch.object(bridge, "CLOUD", True), patch.object(bridge, "MEDIA_SOURCE", "extractor"), patch.object(bridge.subprocess, "run", side_effect=fake_run) as run, patch.object(bridge.subprocess, "check_output", side_effect=[seconds, "aac", seconds, seconds, "h264", seconds]):
                    self.assertEqual(bridge.get_audio(lesson, {lesson}, cache, ["boosty"]).suffix, ".m4a")
                    self.assertEqual(bridge.get_video(lesson, {lesson}, cache, ["boosty"]).name, lesson + ".video.mp4")
                    self.assertEqual(run.call_count, 4)

    def test_multi_video_rejects_wrong_entry_even_with_matching_duration(self):
        lesson = "3rBR7sKA4Eo"
        wrong = bridge.BOOSTY_VIDEO_IDS["g54X7P-QMQ8"]
        for getter in (bridge.get_audio, bridge.get_video):
            with tempfile.TemporaryDirectory() as tmp:
                cache = Path(tmp)
                def fake_run(args, **kwargs):
                    self.assertEqual(args[0], "yt-dlp")
                    template = args[args.index("-o") + 1]
                    Path(template.replace("%(id)s", wrong).replace("%(ext)s", "mp4")).write_bytes(b"wrong")
                with patch.object(bridge, "CLOUD", True), patch.object(bridge, "MEDIA_SOURCE", "extractor"), patch.object(bridge.subprocess, "run", side_effect=fake_run), patch.object(bridge.subprocess, "check_output") as probe:
                    with self.assertRaises(RuntimeError):
                        getter(lesson, {lesson}, cache, ["boosty"])
                    probe.assert_not_called()
                    self.assertEqual(list(cache.iterdir()), [])

    def test_shared_post_requires_distinct_media_ids(self):
        ids = bridge.catalog_ids()
        practice = "3rBR7sKA4Eo"
        theory = "g54X7P-QMQ8"
        for replacement in (None, bridge.BOOSTY_VIDEO_IDS[theory], "bad-id"):
            with self.subTest(replacement=replacement):
                values = dict(bridge.BOOSTY_VIDEO_IDS)
                if replacement is None:
                    values.pop(practice)
                else:
                    values[practice] = replacement
                with patch.object(bridge, "BOOSTY_VIDEO_IDS", values):
                    self.assertFalse(bridge.valid_boosty_catalog(ids))

    def test_boosty_duration_guard(self):
        for value in ("2095.9", "2096"):
            with patch.object(bridge.subprocess, "check_output", return_value=value):
                bridge.validate_boosty_duration("oo6HUQd7fnE", Path("test.mp4"))
        for value in ("2093", "0", "nan", "inf"):
            with patch.object(bridge.subprocess, "check_output", return_value=value):
                with self.assertRaises(RuntimeError):
                    bridge.validate_boosty_duration("oo6HUQd7fnE", Path("test.mp4"))

    def test_public_beta_limits_and_private_access(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            video = "oo6HUQd7fnE"
            token = "z" * 64
            media = cache / (video + ".m4a")
            def make(*args):
                media.write_bytes(b"audio")
                return media
            with patch.object(bridge, "CLOUD", True), patch.object(bridge, "PUBLIC", True), patch.object(bridge, "MEDIA_SOURCE", "extractor"), patch.object(bridge, "PUBLIC_JOBS", 1), patch.object(bridge, "PUBLIC_BYTES", 5), patch.object(bridge, "get_audio", side_effect=make):
                handler = bridge.make_handler({video, "EJEKg2lkjW4", "jMCOyUgKhqU"} | bridge.BOOSTY_PRIVATE_ONLY, cache, ["boosty"], token)
                with bridge.ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
                    thread = threading.Thread(target=server.serve_forever, daemon=True)
                    thread.start()
                    base = f"http://127.0.0.1:{server.server_port}"
                    def code(path, expected):
                        try:
                            with urlopen(base + path, timeout=3) as response:
                                self.assertEqual(response.status, expected)
                        except HTTPError as error:
                            self.assertEqual(error.code, expected)
                    try:
                        code("/public/health", 200)
                        code("/health", 404)
                        code("/public/prepare/audio/jMCOyUgKhqU.mp3", 404)
                        for lesson in bridge.BOOSTY_PRIVATE_ONLY:
                            code("/public/prepare/audio/" + lesson + ".mp3", 404)
                            code("/public/video/" + lesson + ".mp4", 404)
                        code("/public/audio/" + video + ".mp3", 409)
                        code("/public/prepare/audio/" + video + ".mp3", 202)
                        for _ in range(50):
                            with urlopen(base + "/public/prepare/audio/" + video + ".mp3", timeout=3) as response:
                                if response.status == 200:
                                    break
                            time.sleep(.02)
                        else:
                            self.fail("Preparation failed")
                        code("/public/prepare/audio/EJEKg2lkjW4.mp3", 429)
                        with urlopen(base + "/public/audio/" + video + ".mp3", timeout=3) as response:
                            self.assertEqual(response.read(), b"audio")
                        code("/public/audio/" + video + ".mp3", 429)
                        with urlopen(Request(base + "/health", headers={"Authorization": "Bearer " + token}), timeout=3) as response:
                            self.assertEqual(response.status, 200)
                        with patch.object(bridge, "PUBLIC", False):
                            code("/public/health", 404)
                    finally:
                        server.shutdown()
                        thread.join(3)


if __name__ == "__main__":
    unittest.main()
