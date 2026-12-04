import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch
from drive_media import fetch_with_session, DriveMediaError
import audio_bridge as bridge


def response(payload=None, chunks=(), status=200):
    result = Mock()
    result.__enter__ = Mock(return_value=result)
    result.__exit__ = Mock(return_value=False)
    result.status_code = status
    result.json.return_value = payload
    result.iter_content.return_value = iter(chunks)
    return result


class DriveMediaTests(unittest.TestCase):
    def setUp(self):
        self.filename = "EJEKg2lkjW4.mp3"
        self.row = {"id": "safe-id", "name": self.filename, "size": "5", "mimeType": "audio/mpeg"}

    def fetch(self, session, target, limit=128):
        return fetch_with_session(session, self.filename, target, "folder-id", limit)

    def test_exact_filename_and_complete_transfer(self):
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / self.filename
            session = Mock()
            session.get.side_effect = [response({"files": [self.row]}), response(chunks=[b"ab", b"cde"])]
            self.assertEqual(self.fetch(session, target), target)
            self.assertEqual(target.read_bytes(), b"abcde")
            self.assertIn("'folder-id' in parents", session.get.call_args_list[0].kwargs["params"]["q"])

    def test_missing_and_duplicate(self):
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / self.filename
            for rows in ([], [self.row, self.row]):
                session = Mock()
                session.get.return_value = response({"files": rows})
                with self.assertRaises(DriveMediaError):
                    self.fetch(session, target)
                self.assertFalse(target.exists())

    def test_over_limit_and_incomplete_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / self.filename
            for chunks, limit in (([b"abc"], 128), ([b"abcdef"], 128), ([b"abcde"], 4)):
                session = Mock()
                session.get.side_effect = [response({"files": [self.row]}), response(chunks=chunks)]
                with self.assertRaises(DriveMediaError):
                    self.fetch(session, target, limit)
                self.assertFalse(target.exists())

    def test_drive_mode_does_not_fall_back_to_extractors(self):
        with tempfile.TemporaryDirectory() as tmp:
            video = "EJEKg2lkjW4"
            cache = Path(tmp)
            with patch.object(bridge, "CLOUD", True), patch.object(bridge, "MEDIA_SOURCE", "drive"), patch.object(bridge, "from_private_drive", side_effect=DriveMediaError("Missing")), patch.object(bridge.subprocess, "run") as run:
                for action in (bridge.get_audio, bridge.get_video):
                    with self.assertRaises(DriveMediaError):
                        action(video, {video}, cache, ["vk", "youtube"])
                run.assert_not_called()


if __name__ == "__main__":
    unittest.main()
