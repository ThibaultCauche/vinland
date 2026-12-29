"""Telechargement en serie : la liste entiere part d'un coup, survit a un
redemarrage, et une panne ne la vide pas."""

from __future__ import annotations

import threading

import batches
import pytest
import server


def _track(title: str, artist: str = "A") -> dict:
    return {"artist": artist, "title": title, "album": ""}


def _restart() -> None:
    batches._batches = None
    batches._paused = None
    batches._consecutive_failures = 0
    batches._last_owner = ""


@pytest.fixture(autouse=True)
def fresh(monkeypatch, tmp_path):
    monkeypatch.setenv("MUSIC_DIR", str(tmp_path))
    monkeypatch.setenv("BATCH_MIN_FREE_GB", "0")
    _restart()
    yield
    _restart()


def _drain(download) -> None:
    for _ in range(100):
        if batches.step(download) is None:
            return
    raise AssertionError("la file ne se vide pas")


def test_toute_la_liste_est_telechargee_sans_doublon():
    batches.add("lea", [_track("1"), _track("2"), _track("1")])
    seen = []
    _drain(lambda artist, title, album: seen.append((artist, title, album)) or True)
    assert seen == [("A", "1", None), ("A", "2", None)]
    status = batches.status("lea")
    assert (status["total"], status["done"], status["remaining"]) == (2, 2, 0)


def test_un_redemarrage_reprend_la_ou_on_en_etait():
    batches.add("lea", [_track("1"), _track("2"), _track("3")])
    batches.step(lambda *_: True)
    _restart()
    seen = []
    _drain(lambda _artist, title, _album: seen.append(title) or True)
    assert seen == ["2", "3"]
    assert batches.status("lea")["done"] == 3


def test_un_titre_introuvable_est_retente_puis_signale():
    batches.add("lea", [_track("absent"), _track("2")])
    seen = []

    def download(_artist, title, _album):
        seen.append(title)
        if title == "absent":
            raise RuntimeError("introuvable")
        return True

    _drain(download)
    assert seen == ["absent", "2", "absent"]
    status = batches.status("lea")
    assert status["failed"] == [_track("absent")]
    assert (status["total"], status["done"], status["remaining"]) == (2, 1, 0)

    # Relancer « Tout télécharger » lui redonne sa chance.
    batches.add("lea", [_track("absent")])
    assert batches.status("lea")["remaining"] == 1


def test_une_panne_met_en_pause_sans_vider_la_liste():
    batches.add("lea", [_track(str(i)) for i in range(20)])
    waits = [batches.step(lambda *_: False) for _ in range(5)]
    assert waits == [0, 0, 0, 0, batches.PAUSE_SECONDS]
    status = batches.status("lea")
    assert status["paused"] == "too_many_failures"
    assert status["remaining"] == 20
    assert status["failed"] == []


def test_disque_presque_plein_rien_n_est_telecharge(monkeypatch):
    monkeypatch.setenv("BATCH_MIN_FREE_GB", "100000000")
    batches.add("lea", [_track("1")])
    assert batches.step(lambda *_: pytest.fail("telecharge")) == batches.PAUSE_SECONDS
    assert batches.status("lea")["paused"] == "disk_full"


def test_chaque_compte_a_son_tour():
    batches.add("lea", [_track(f"l{i}") for i in range(3)])
    batches.add("tom", [_track("t0")])
    seen = []
    _drain(lambda _artist, title, _album: seen.append(title) or True)
    assert seen == ["l0", "t0", "l1", "l2"]


def test_arreter_pendant_un_telechargement():
    batches.add("lea", [_track("1"), _track("2")])

    def download(*_):
        batches.cancel("lea")
        return True

    batches.step(download)
    assert batches.step(download) is None
    assert batches.status("lea")["total"] == 0


def test_un_titre_deja_sur_le_nas_n_est_pas_retelecharge(monkeypatch):
    monkeypatch.setattr(server, "_resolve_song_id", lambda _a, _t: "deja-la")
    monkeypatch.setattr(server, "_run_job", lambda *_: pytest.fail("telecharge"))
    assert server._download_for_batch("A", "1", None) is True


def test_les_fichiers_d_un_autre_telechargement_ne_sont_pas_pris(monkeypatch, tmp_path):
    """Deux telechargements en meme temps : chacun ne touche qu'aux siens."""
    kept = {}

    def spotdl(_query, template):
        mine = server.Path(template).parent
        mine.mkdir(parents=True)
        (mine / "1.mp3").write_bytes(b"x")
        other = server._music_dir() / "Autre" / "Album"
        other.mkdir(parents=True)
        (other / "2.mp3").write_bytes(b"x")
        return server.subprocess.CompletedProcess([], 0, "", "")

    monkeypatch.setattr(server, "_run_spotdl", spotdl)
    monkeypatch.setattr(server, "_download_semaphore", threading.Semaphore(1))
    monkeypatch.setattr(
        server, "_finish_job_success", lambda _j, files, source: kept.update(f=files)
    )
    job = server._register_job("A", "1", None, None, None)
    server._run_job(job, "A", "1", None)
    assert [server.Path(f).name for f in kept["f"]] == ["1.mp3"]


@pytest.mark.parametrize("raw", [None, "x", [{}] * (batches.MAX_TRACKS + 1)])
def test_liste_invalide(raw):
    with pytest.raises(ValueError, match="tracks"):
        batches.clean(raw)


def test_les_lignes_sans_artiste_ou_titre_sont_ignorees():
    raw = [{"title": "x"}, 3, {"artist": " A ", "title": "1", "album": None}]
    assert batches.clean(raw) == [_track("1")]
