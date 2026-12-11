"""Rend server.py importable depuis tests/ et isole les tests : donnees dans
un dossier temporaire, faux Navidrome."""

import os
import sys
import tempfile
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
sys.path.insert(0, str(Path(__file__).resolve().parent))
os.environ.setdefault("SHARE_INBOX_API_KEY", "test")
os.environ.setdefault("SHARES_DIR", tempfile.mkdtemp(prefix="vinland-shares-"))

import navidrome_auth
import navidrome_fake


@pytest.fixture
def navidrome(monkeypatch):
    httpd, url = navidrome_fake.start()
    monkeypatch.setenv("NAVIDROME_URL", url)
    navidrome_auth.clear_cache()
    yield navidrome_fake
    httpd.shutdown()
    navidrome_auth.clear_cache()
