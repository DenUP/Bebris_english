import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import subprocess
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


if __name__ == "__main__":
    unittest.main()
