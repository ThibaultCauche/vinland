"""Rend les modules du service (server.py, lidarr.py...) importables depuis
tests/ et isole les tests du vrai NAS : cle factice, bibliotheque dans un
dossier temporaire."""

import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
os.environ.setdefault("DOWNLOAD_WORKER_API_KEY", "test")
os.environ.setdefault("MUSIC_DIR", tempfile.mkdtemp(prefix="vinland-music-"))
