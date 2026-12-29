"""Creation de compte par invitation : seul un admin invite, un lien sert une
fois, et un refus de Navidrome ne gache pas l'invitation."""

from __future__ import annotations

import json
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import ClassVar

import invitations
import navidrome_auth
import navidrome_fake
import pytest
import server

SERVER_URL = "https://nas.exemple.ts.net"


class _AdminNavidrome(navidrome_fake._Handler):
    """Le faux Navidrome, plus l'API de son interface web."""

    users: ClassVar[list[dict]] = []
    admin = True

    def _json(self, status: int, payload) -> None:
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path.startswith("/api/user"):
            assert self.headers["X-ND-Authorization"] == "Bearer jeton"
            self._json(200, self.users)
            return
        super().do_GET()

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.path == "/auth/login":
            if body != {"username": "alice", "password": "a"}:
                self._json(401, {"error": "Invalid username or password"})
                return
            self._json(200, {"token": "jeton", "isAdmin": self.admin})
            return
        assert self.headers["X-ND-Authorization"] == "Bearer jeton"
        self.users.append(body)
        self._json(200, {"id": "nouveau"})


def _serve(handler: type[BaseHTTPRequestHandler]):
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    return httpd, f"http://127.0.0.1:{httpd.server_address[1]}"


@pytest.fixture
def base_url(monkeypatch, tmp_path):
    monkeypatch.setattr(_AdminNavidrome, "users", [{"userName": "Alice"}])
    monkeypatch.setattr(_AdminNavidrome, "admin", True)
    navidrome, navidrome_url = _serve(_AdminNavidrome)
    monkeypatch.setenv("NAVIDROME_URL", navidrome_url)
    monkeypatch.setenv("NAVIDROME_USER", "alice")
    monkeypatch.setenv("NAVIDROME_PASSWORD", "a")
    monkeypatch.setenv("MUSIC_DIR", str(tmp_path))
    navidrome_auth.clear_cache()
    worker, url = _serve(server.Handler)
    yield url
    worker.shutdown()
    navidrome.shutdown()
    navidrome_auth.clear_cache()


def _call(method: str, url: str, body=None, headers=None):
    req = urllib.request.Request(
        url,
        data=None if body is None else json.dumps(body).encode(),
        method=method,
        headers={"Content-Type": "application/json", **(headers or {})},
    )
    try:
        with urllib.request.urlopen(req, timeout=5) as resp:
            return resp.status, resp.read().decode()
    except urllib.error.HTTPError as err:
        return err.code, err.read().decode()


ALICE = navidrome_fake.subsonic_headers("alice", "a")
BOB = navidrome_fake.subsonic_headers("bob", "b")


def _invite(base_url: str) -> dict:
    status, body = _call(
        "POST",
        f"{base_url}/invitations",
        {"server_url": SERVER_URL, "label": "Léa"},
        ALICE,
    )
    assert status == 201
    return json.loads(body)


def _accept(base_url: str, code: str, username="lea", password="motdepasse"):
    return _call(
        "POST",
        f"{base_url}/invite/{code}",
        {"username": username, "password": password},
    )


def test_un_invite_cree_son_compte_sans_droits_d_admin(base_url):
    status, body = _accept(base_url, _invite(base_url)["code"])
    assert status == 201
    assert json.loads(body) == {"username": "lea", "server_url": SERVER_URL}
    created = _AdminNavidrome.users[-1]
    assert created["userName"] == "lea"
    assert created["password"] == "motdepasse"
    assert created["isAdmin"] is False


def test_un_lien_ne_sert_qu_une_fois(base_url):
    code = _invite(base_url)["code"]
    assert _accept(base_url, code)[0] == 201
    assert _accept(base_url, code, username="autre")[0] == 404
    assert len(_AdminNavidrome.users) == 2


def test_seul_un_admin_peut_inviter_voir_et_annuler(base_url):
    created = _invite(base_url)
    for headers in (BOB, {}, {"X-Api-Key": "test"}):
        expected = 401 if not headers else 403
        body = {"server_url": SERVER_URL}
        url = f"{base_url}/invitations"
        assert _call("POST", url, body, headers)[0] == expected
        assert _call("GET", url, headers=headers)[0] == expected
        one = f"{url}/{created['id']}"
        assert _call("DELETE", one, headers=headers)[0] == expected


def test_une_invitation_annulee_ne_marche_plus(base_url):
    created = _invite(base_url)
    url = f"{base_url}/invitations/{created['id']}"
    assert _call("DELETE", url, headers=ALICE)[0] == 200
    assert _accept(base_url, created["code"])[0] == 404


def test_une_invitation_expire(base_url, monkeypatch):
    code = _invite(base_url)["code"]
    later = time.time() + invitations.INVITATION_DAYS * 86400 + 1
    monkeypatch.setattr(invitations.time, "time", lambda: later)
    assert _accept(base_url, code)[0] == 404


def test_un_nom_deja_pris_laisse_reessayer_avec_un_autre(base_url):
    code = _invite(base_url)["code"]
    status, body = _accept(base_url, code, username="ALICE")
    assert status == 409
    assert json.loads(body)["code"] == "username_taken"
    assert _accept(base_url, code, username="lea")[0] == 201


@pytest.mark.parametrize(
    ("username", "password"),
    [("lé a", "motdepasse"), ("ab", "motdepasse"), ("lea", "court")],
)
def test_nom_ou_mot_de_passe_invalide(base_url, username, password):
    code = _invite(base_url)["code"]
    assert _accept(base_url, code, username, password)[0] == 400
    assert len(_AdminNavidrome.users) == 1


def test_sans_compte_admin_sur_le_nas_l_invitation_reste_valable(base_url, monkeypatch):
    code = _invite(base_url)["code"]
    monkeypatch.setattr(_AdminNavidrome, "admin", False)
    assert _accept(base_url, code)[0] == 503
    monkeypatch.setattr(_AdminNavidrome, "admin", True)
    assert _accept(base_url, code)[0] == 201


def test_deux_envois_simultanes_ne_creent_qu_un_compte(base_url):
    code = _invite(base_url)["code"]
    results: list[int] = []
    threads = [
        threading.Thread(
            target=lambda n=n: results.append(_accept(base_url, code, f"lea{n}")[0])
        )
        for n in range(6)
    ]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert results.count(201) == 1
    assert len(_AdminNavidrome.users) == 2


def test_la_page_ouvre_l_app_et_ne_consomme_pas_l_invitation(base_url):
    code = _invite(base_url)["code"]
    status, page = _call("GET", f"{base_url}/invite/{code}")
    assert status == 200
    assert f"vinland://invitation?code={code}" in page
    assert "alice" in page
    assert _call("GET", f"{base_url}/invite/{code}/info")[0] == 200
    assert _accept(base_url, code)[0] == 201
    assert _call("GET", f"{base_url}/invite/{code}")[0] == 404


def test_un_code_bidon_n_est_pas_recopie_dans_la_page(base_url):
    status, page = _call("GET", f"{base_url}/invite/%3Cscript%3E")
    assert status == 404
    assert "script" not in page


def test_ni_le_code_ni_le_mot_de_passe_ne_sont_gardes(base_url, tmp_path, capfd):
    code = _invite(base_url)["code"]
    _call("GET", f"{base_url}/invite/{code}")
    assert code not in (tmp_path / ".vinland" / "invitations.json").read_text()
    assert _accept(base_url, code)[0] == 201
    out = capfd.readouterr()
    assert code not in out.out + out.err
    assert "motdepasse" not in out.out + out.err
