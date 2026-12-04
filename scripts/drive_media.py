"""Read-only retrieval of authorized, pre-prepared media from one private Drive folder."""
import json
import re
import tempfile
import time
from pathlib import Path

DRIVE_API = "https://www.googleapis.com/drive/v3"
SAFE_ID = re.compile(r"[A-Za-z0-9_-]+")
MEDIA_NAME = re.compile(r"[A-Za-z0-9_-]{11}(?:\.mp3|\.video\.mp4)")


class DriveMediaError(RuntimeError):
    pass


def fetch_media(filename, destination, folder_id, credentials_json, limit):
    if not SAFE_ID.fullmatch(folder_id or "") or not MEDIA_NAME.fullmatch(filename):
        raise DriveMediaError("Invalid Drive folder or media name")
    if not credentials_json:
        raise DriveMediaError("Drive credentials not configured")
    try:
        from google.oauth2 import service_account
        from google.auth.transport.requests import AuthorizedSession
        credentials = service_account.Credentials.from_service_account_info(
            json.loads(credentials_json),
            scopes=["https://www.googleapis.com/auth/drive.readonly"],
        )
        with AuthorizedSession(credentials) as session:
            return fetch_with_session(session, filename, destination, folder_id, limit)
    except DriveMediaError:
        raise
    except Exception as exc:
        # Never expose credentials, access tokens, or request details in logs.
        raise DriveMediaError("Drive request failed: " + type(exc).__name__) from None


def fetch_with_session(session, filename, destination, folder_id, limit):
    if not SAFE_ID.fullmatch(folder_id or "") or not MEDIA_NAME.fullmatch(filename):
        raise DriveMediaError("Invalid Drive folder or media name")
    params = {
        "q": f"'{folder_id}' in parents and name = '{filename}' and trashed = false",
        "fields": "nextPageToken,files(id,name,size,mimeType)",
        "pageSize": 100,
    }
    matches = []
    for _ in range(10):
        with session.get(DRIVE_API + "/files", params=params, timeout=(10, 20)) as response:
            if response.status_code != 200:
                raise DriveMediaError(f"Drive list HTTP {response.status_code}")
            result = response.json()
        matches.extend(result.get("files", []))
        if len(matches) > 1:
            raise DriveMediaError("Duplicate media filenames in Drive folder")
        page = result.get("nextPageToken")
        if not page:
            break
        params["pageToken"] = page
    else:
        raise DriveMediaError("Unexpected Drive listing pagination")
    if len(matches) != 1:
        raise DriveMediaError("Media not found in private Drive folder")
    row = matches[0]
    file_id = row.get("id", "")
    if not SAFE_ID.fullmatch(file_id) or row.get("name") != filename:
        raise DriveMediaError("Unexpected Drive file metadata")
    mime = "audio/mpeg" if filename.endswith(".mp3") else "video/mp4"
    if row.get("mimeType") not in (mime, "application/octet-stream"):
        raise DriveMediaError("Unexpected Drive file type")
    try:
        size = int(row.get("size", "0"))
    except (ValueError, TypeError):
        raise DriveMediaError("Invalid Drive file size") from None
    if not 0 < size <= limit:
        raise DriveMediaError("Drive file exceeds limit or is empty")
    destination = Path(destination)
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        staged = Path(tmp) / filename
        total = 0
        deadline = time.monotonic() + 180
        with session.get(DRIVE_API + "/files/" + file_id, params={"alt": "media"},
                         stream=True, timeout=(10, 20)) as response:
            if response.status_code != 200:
                raise DriveMediaError(f"Drive download HTTP {response.status_code}")
            with staged.open("wb") as file:
                for chunk in response.iter_content(chunk_size=65536):
                    if time.monotonic() > deadline:
                        raise DriveMediaError("Drive transfer timed out")
                    total += len(chunk)
                    if total > size or total > limit:
                        raise DriveMediaError("Unexpected Drive download size")
                    file.write(chunk)
        if total != size:
            raise DriveMediaError("Incomplete Drive file")
        staged.replace(destination)
    return destination
