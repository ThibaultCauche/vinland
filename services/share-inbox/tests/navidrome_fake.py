"""Faux Navidrome pour les tests d'authentification (getUser, tokenInfo).

Comptes : alice (admin, mot de passe "a", cle d'API "cle-alice") et bob
(pas admin, mot de passe "b")."""

from __future__ import annotations

import hashlib
import json
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

USERS = {"alice": ("a", True), "bob": ("b", False)}
API_KEYS = {"cle-alice": "alice"}


def token(password: str, salt: str) -> str:
    return hashlib.md5((password + salt).encode()).hexdigest()


def subsonic_headers(user: str, password: str, salt: str = "sel123") -> dict:
    return {
        "X-Subsonic-User": user,
        "X-Subsonic-Token": token(password, salt),
        "X-Subsonic-Salt": salt,
    }


class _Handler(BaseHTTPRequestHandler):
    calls = 0

    def _who(self, q: dict) -> str | None:
        if "apiKey" in q:
            return API_KEYS.get(q["apiKey"])
        user = q.get("u")
        if user not in USERS:
            return None
        if q.get("t") != token(USERS[user][0], q.get("s", "")):
            return None
        return user

    def do_GET(self):
        type(self).calls += 1
        parsed = urllib.parse.urlsplit(self.path)
        q = dict(urllib.parse.parse_qsl(parsed.query))
        who = self._who(q)
        if who is None:
            resp = {
                "status": "failed",
                "error": {"code": 40, "message": "Wrong username or password"},
            }
        elif parsed.path.endswith("/getUser.view"):
            resp = {
                "status": "ok",
                "user": {"username": who, "adminRole": USERS[who][1]},
            }
        elif parsed.path.endswith("/tokenInfo.view"):
            resp = {"status": "ok", "tokenInfo": {"username": who}}
        else:
            resp = {"status": "ok"}
        body = json.dumps({"subsonic-response": resp}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, format, *args):
        pass


def start() -> tuple[ThreadingHTTPServer, str]:
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), _Handler)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    return httpd, f"http://127.0.0.1:{httpd.server_address[1]}"
