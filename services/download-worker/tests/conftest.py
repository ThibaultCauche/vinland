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

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import navidrome_auth
import navidrome_fake


@pytest.fixture
def navidrome(monkeypatch):
    """Faux Navidrome demarre pour le test, cache d'authentification vide."""
    httpd, url = navidrome_fake.start()
    monkeypatch.setenv("NAVIDROME_URL", url)
    navidrome_auth.clear_cache()
    yield navidrome_fake
    httpd.shutdown()
    navidrome_auth.clear_cache()
