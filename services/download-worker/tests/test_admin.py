"""Espace admin : reserve aux admins, comptes admin proteges, ecoutes
totalisees par jour."""

from __future__ import annotations

import json
import threading
import urllib.error
import urllib.request
from datetime import UTC, datetime, timedelta
from http.server import ThreadingHTTPServer
from typing import ClassVar

import batches
import navidrome_auth
import navidrome_fake
import pytest
import server
import stats


class _Navidrome(navidrome_fake._Handler):
    users: ClassVar[dict[str, dict]] = {}
    logins = 0

    def _json(self, status: int, payload) -> None:
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _user(self) -> dict | None:
        assert self.headers["X-ND-Authorization"] == "Bearer jeton"
        return self.users.get(self.path.rsplit("/", 1)[-1])

    def do_GET(self):
        if self.path == "/api/user":
            self._json(200, list(self.users.values()))
        elif self.path.startswith("/api/user/"):
            user = self._user()
            self._json(200 if user else 404, user or {})
        elif self.path == "/api/library":
            self._json(200, [{"totalSongs": 3, "totalSize": 10}, {"totalSongs": 4}])
        else:
            super().do_GET()

    def do_POST(self):
        self.rfile.read(int(self.headers["Content-Length"]))
        type(self).logins += 1
        self._json(200, {"token": "jeton", "isAdmin": True})

    def do_PUT(self):
        user = self._user()
        user.update(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
        self._json(200, user)

    def do_DELETE(self):
        self._user()
        del self.users[self.path.rsplit("/", 1)[-1]]
        self._json(200, {})


def _serve(handler):
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(
        target=httpd.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True
    ).start()
    return httpd, f"http://127.0.0.1:{httpd.server_address[1]}"


@pytest.fixture
def call(monkeypatch, tmp_path):
    monkeypatch.setattr(
        _Navidrome,
        "users",
        {
            "u1": {"id": "u1", "userName": "Alice", "isAdmin": True},
            "u2": {"id": "u2", "userName": "Bob", "isAdmin": False},
        },
    )
    navidrome, navidrome_url = _serve(_Navidrome)
    monkeypatch.setenv("NAVIDROME_URL", navidrome_url)
    monkeypatch.setenv("NAVIDROME_USER", "alice")
    monkeypatch.setenv("NAVIDROME_PASSWORD", "a")
    monkeypatch.setenv("MUSIC_DIR", str(tmp_path))
    navidrome_auth.clear_cache()
    worker, url = _serve(server.Handler)

    def request(method, path, body=None, headers=None):
        req = urllib.request.Request(
            url + path,
            data=None if body is None else json.dumps(body).encode(),
            method=method,
            headers=ALICE if headers is None else headers,
        )
        try:
            with urllib.request.urlopen(req, timeout=5) as resp:
                return resp.status, json.loads(resp.read())
        except urllib.error.HTTPError as err:
            return err.code, json.loads(err.read())

    yield request
    worker.shutdown()
    navidrome.shutdown()
    navidrome_auth.clear_cache()


ALICE = navidrome_fake.subsonic_headers("alice", "a")
BOB = navidrome_fake.subsonic_headers("bob", "b")


def _play(days_ago=0, **changes) -> dict:
    day = (datetime.now(UTC) - timedelta(days=days_ago)).date().isoformat()
    return {
        "id": "t1",
        "title": "Harder",
        "artist": "Daft Punk",
        "seconds": 200,
        "day": day,
        "hour": 21,
        **changes,
    }


ADMIN_ROUTES = [
    ("GET", "/admin/overview"),
    ("GET", "/admin/users"),
    ("GET", "/admin/users/u2/activity"),
    ("DELETE", "/admin/users/u2"),
    ("GET", "/admin/downloads"),
    ("GET", "/admin/server"),
    ("POST", "/admin/scan"),
    ("POST", "/admin/announcement"),
    ("DELETE", "/admin/announcement"),
]


@pytest.mark.parametrize(("method", "path"), ADMIN_ROUTES)
def test_tout_est_reserve_aux_admins(call, method, path):
    body = {} if method == "POST" else None
    assert call(method, path, body, BOB)[0] == 403
    assert call(method, path, body, {})[0] == 401
    assert call(method, path, body, {"X-Api-Key": "test"})[0] == 403
    assert "u2" in _Navidrome.users


def test_les_ecoutes_sont_totalisees(call):
    assert call("POST", "/plays", {"plays": [_play(), _play()]}, BOB)[0] == 200
    call("POST", "/plays", {"plays": [_play(id="t2", title="Alive", hour=8)]}, ALICE)
    call("POST", "/plays", {"plays": [_play(days_ago=20)]}, BOB)

    status, week = call("GET", "/admin/overview?days=7")
    assert status == 200
    assert week["totals"] == {
        "plays": 3,
        "seconds": 600,
        "downloads": 0,
        "listeners": 2,
    }
    assert len(week["per_day"]) == 7
    assert week["per_day"][-1]["plays"] == 3
    assert week["per_hour"][21] == 2
    assert [t["title"] for t in week["top_tracks"]] == ["Harder", "Alive"]
    assert week["top_artists"] == [{"name": "Daft Punk", "plays": 3}]
    assert call("GET", "/admin/overview?days=30")[1]["totals"]["plays"] == 4


def test_pas_de_comparaison_sans_mesure_sur_toute_la_periode_d_avant(call):
    call("POST", "/plays", {"plays": [_play(), _play(days_ago=8)]}, BOB)
    assert call("GET", "/admin/overview?days=7")[1]["previous"] is None
    call("POST", "/plays", {"plays": [_play(days_ago=30)]}, BOB)
    assert call("GET", "/admin/overview?days=7")[1]["previous"]["plays"] == 1


def test_l_admin_voit_ce_que_chacun_ecoute(call):
    call("POST", "/plays", {"plays": [_play(), _play()]}, BOB)
    call("POST", "/plays", {"plays": [_play(id="t2", title="Alive")]}, ALICE)
    status, bob = call("GET", "/admin/users/u2/activity?days=7")
    assert status == 200
    assert (bob["plays"], bob["seconds"]) == (2, 400)
    assert [(t["title"], t["plays"]) for t in bob["top_tracks"]] == [("Harder", 2)]
    assert bob["top_artists"] == [{"name": "Daft Punk", "plays": 2}]
    assert bob["per_day"][-1]["plays"] == 2
    assert call("GET", "/admin/users/inconnu/activity")[0] == 404


@pytest.mark.parametrize(
    "bad",
    [
        {"day": "2020-01-01"},
        {"day": "2999-01-01"},
        {"day": "hier"},
        {"day": "2026-13-45"},
        {"hour": 24},
        {"hour": "9"},
        {"title": ""},
        {"id": None},
    ],
)
def test_une_ecoute_illisible_est_ignoree_sans_perdre_les_autres(call, bad):
    status, body = call("POST", "/plays", {"plays": [_play(**bad), _play()]}, BOB)
    assert (status, body["counted"]) == (200, 1)


def test_les_ecoutes_exigent_un_compte(call):
    body = {"plays": [_play()]}
    assert call("POST", "/plays", body, {})[0] == 401
    assert call("POST", "/plays", body, {"X-Api-Key": "test"})[0] == 403
    assert call("POST", "/plays", {"plays": [_play()] * 101}, BOB)[0] == 400


def test_la_liste_des_comptes_porte_leur_activite(call):
    call("POST", "/plays", {"plays": [_play()]}, BOB)
    stats.record_download_request("bob")
    users = {u["username"]: u for u in call("GET", "/admin/users")[1]["users"]}
    assert users["Alice"]["is_admin"] is True
    assert users["Alice"]["plays"] == 0
    bob = users["Bob"]
    assert (bob["plays"], bob["seconds"], bob["downloads"]) == (1, 200, 1)


def test_parcourir_l_espace_admin_ne_reconnecte_pas_a_chaque_page(call, monkeypatch):
    # Le vrai Navidrome repond 429 apres 5 connexions en 20 secondes.
    monkeypatch.setattr(_Navidrome, "logins", 0)
    for _ in range(4):
        assert call("GET", "/admin/users")[0] == 200
        assert call("GET", "/admin/server")[0] == 200
    assert _Navidrome.logins == 1


def test_supprimer_un_compte_efface_ses_totaux(call):
    call("POST", "/plays", {"plays": [_play()]}, BOB)
    assert call("DELETE", "/admin/users/u2")[0] == 200
    assert "u2" not in _Navidrome.users
    assert stats.per_user(30) == {}
    assert stats.user_activity("bob", 30)["top_tracks"] == []


def test_un_compte_admin_est_intouchable(call):
    assert call("DELETE", "/admin/users/u1")[0] == 403
    assert "u1" in _Navidrome.users


def test_compte_inconnu(call):
    assert call("DELETE", "/admin/users/inconnu")[0] == 404
    assert call("DELETE", "/admin/users/..%2Flibrary")[0] == 404


def test_l_etat_du_serveur_additionne_les_bibliotheques(call):
    status, state = call("GET", "/admin/server")
    assert status == 200
    assert state["library"]["songs"] == 7
    assert state["disk"]["total"] > 0


def test_l_etat_reste_lisible_si_le_compte_du_nas_manque(call, monkeypatch):
    call("GET", "/admin/server")  # identite d'alice en cache
    monkeypatch.delenv("NAVIDROME_PASSWORD")
    status, state = call("GET", "/admin/server")
    assert status == 200
    assert state["error"] == "not_configured"
    assert state["disk"]["free"] > 0


def test_une_annonce_est_vue_par_tous_puis_retiree(call):
    assert call("GET", "/announcement", headers=BOB)[1] == {"announcement": None}
    assert call("POST", "/admin/announcement", {"text": "  "})[0] == 400
    assert call("POST", "/admin/announcement", {"text": "x" * 501})[0] == 400
    call("POST", "/admin/announcement", {"text": "Coupure à 22 h"})
    seen = call("GET", "/announcement", headers=BOB)[1]["announcement"]
    assert seen["text"] == "Coupure à 22 h"
    assert call("DELETE", "/admin/announcement")[0] == 200
    assert call("GET", "/announcement", headers=BOB)[1] == {"announcement": None}


def test_une_serie_est_comptee_et_s_arrete_avec_le_compte(call, monkeypatch):
    monkeypatch.setattr(batches, "_batches", None)
    tracks = [{"artist": "Air", "title": t} for t in ("La femme", "Alpha")]
    assert call("POST", "/batches", {"tracks": tracks}, BOB)[0] == 202
    # Renvoyer la meme liste ne compte pas deux fois.
    call("POST", "/batches", {"tracks": tracks}, BOB)
    assert stats.per_user(1)["bob"]["downloads"] == 2
    waiting = call("GET", "/admin/downloads")[1]["batches"]
    assert waiting == {"waiting": 2, "paused": None}
    call("DELETE", "/admin/users/u2")
    assert call("GET", "/admin/downloads")[1]["batches"]["waiting"] == 0


def test_un_titre_de_serie_rate_apparait_dans_les_demandes(call, monkeypatch):
    def fail(job_id, *_):
        server._jobs[job_id].update(status="failed", error="introuvable")

    monkeypatch.setattr(server, "_run_job", fail)
    monkeypatch.setattr(server, "_jobs", {})
    monkeypatch.setattr(server, "_resolve_song_id", lambda *_: None)
    assert server._download_for_batch("Air", "Alpha", None) is False
    [failed] = call("GET", "/admin/downloads")[1]["recent"]
    assert (failed["title"], failed["error"]) == ("Alpha", "introuvable")


def test_un_telechargement_rate_reste_visible_sans_le_nom_du_demandeur(
    call, monkeypatch
):
    def crash(*_):
        raise RuntimeError("disque plein")

    monkeypatch.setattr(server, "_run_job", crash)
    monkeypatch.setattr(server, "_jobs", {})
    monkeypatch.setattr(server, "_job_owner", {})
    status, created = call(
        "POST", "/downloads", {"artist": "Daft Punk", "title": "Harder"}, BOB
    )
    assert status == 202
    for thread in threading.enumerate():
        if thread._target is server._run_job_and_record:
            thread.join(5)
    body = call("GET", "/admin/downloads")[1]
    assert body["active"] == []
    [failed] = body["recent"]
    assert failed["id"] == created["job_id"]
    assert (failed["status"], failed["error"]) == ("failed", "disque plein")
    assert "bob" not in json.dumps(body).lower()
    assert stats.per_user(1)["bob"]["downloads"] == 1
