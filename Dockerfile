FROM node:22-bookworm-slim AS node
FROM python:3.12-slim-bookworm
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 BEBRIS_CLOUD=1 BEBRIS_CACHE_DIR=/tmp/bebris-cache
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg ca-certificates && rm -rf /var/lib/apt/lists/*
COPY --from=node /usr/local/bin/node /usr/local/bin/node
RUN pip install --no-cache-dir "yt-dlp[default]" google-auth requests
WORKDIR /app
COPY scripts/audio_bridge.py scripts/audio_bridge.py
COPY scripts/drive_media.py scripts/drive_media.py
COPY BebrisEnglish/catalog.json BebrisEnglish/catalog.json
COPY BebrisEnglish/boosty_catalog.json BebrisEnglish/boosty_catalog.json
COPY scripts/test_audio_bridge.py scripts/test_audio_bridge.py
COPY scripts/test_drive_media.py scripts/test_drive_media.py
RUN BEBRIS_CLOUD=0 python -m unittest discover -s scripts -p 'test_*.py'
RUN useradd --create-home --uid 10001 bebris && mkdir -p /tmp/bebris-cache && chown bebris:bebris /tmp/bebris-cache
USER bebris
EXPOSE 10000
CMD ["python", "scripts/audio_bridge.py"]
