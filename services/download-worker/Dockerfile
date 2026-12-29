FROM python:3.12-slim

# spotDL a besoin de ffmpeg pour convertir/tagger l'audio recupere.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ffmpeg \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY server.py admin.py stats.py polls.py batches.py deletion.py invitations.py lidarr.py beets_tagger.py loudness.py navidrome_auth.py ./

ENV MUSIC_DIR=/music
# Sans ca, les print() de server.py restent bufferises et n'apparaissent
# jamais dans `docker logs` tant que le process tourne (seulement a l'arret).
ENV PYTHONUNBUFFERED=1
EXPOSE 8090
CMD ["python", "server.py"]
