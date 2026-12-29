"""Telechargement en serie des titres manquants d'un import.

Quelqu'un qui arrive de Spotify peut avoir des centaines de titres absents du
NAS. L'app envoie toute la liste d'un coup et peut se fermer : la file vit
ici, survit a un redemarrage (<MUSIC_DIR>/.vinland/batches.json), et avance un
titre a la fois pour laisser l'autre place aux telechargements demandes un
par un. Plusieurs comptes en meme temps passent chacun leur tour.

Garde-fous : un titre rate est retente une fois en fin de file ; plusieurs
echecs de suite (reseau coupe, YouTube qui bloque) mettent la file en pause ;
rien n'est telecharge quand le disque est presque plein.
"""

from __future__ import annotations

import json
import os
import shutil
import threading
import time
from collections.abc import Callable
from pathlib import Path

MAX_TRACKS = 10_000
MAX_BODY_BYTES = 4 * 1024 * 1024
MAX_FIELD = 300
MAX_TRIES = 2
FAILURES_BEFORE_PAUSE = 5
PAUSE_SECONDS = 30 * 60

_lock = threading.Lock()
_wake = threading.Event()
# compte -> {"total", "done", "failed": [titre], "queue": [titre]}
_batches: dict[str, dict] | None = None
# Pourquoi la file n'avance pas en ce moment, pour l'app.
_paused: str | None = None
_consecutive_failures = 0
_last_owner = ""


def _file() -> Path:
    root = Path(os.environ.get("MUSIC_DIR", "/music")) / ".vinland"
    root.mkdir(parents=True, exist_ok=True)
    return root / "batches.json"


def _load() -> dict[str, dict]:
    global _batches
    if _batches is None:
        f = _file()
        _batches = json.loads(f.read_text(encoding="utf-8")) if f.exists() else {}
    return _batches


def _save() -> None:
    target = _file()
    tmp = target.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(_batches, ensure_ascii=False), encoding="utf-8")
    tmp.replace(target)


def _key(track: dict) -> tuple[str, str]:
    return track["artist"].casefold(), track["title"].casefold()


def _names(track: dict) -> dict:
    return {k: track[k] for k in ("artist", "title", "album")}


def clean(raw) -> list[dict]:
    """Titres valides de la demande. ValueError si ce n'est pas une liste."""
    if not isinstance(raw, list) or len(raw) > MAX_TRACKS:
        raise ValueError(f"'tracks' must be a list of at most {MAX_TRACKS} tracks")
    tracks = []
    for item in raw:
        if not isinstance(item, dict):
            continue
        track = {
            k: str(item.get(k) or "").strip()[:MAX_FIELD]
            for k in ("artist", "title", "album")
        }
        if track["artist"] and track["title"]:
            tracks.append(track)
    return tracks


def _view(batch: dict | None) -> dict:
    if batch is None:
        return {"total": 0, "done": 0, "remaining": 0, "failed": [], "paused": None}
    remaining = len(batch["queue"])
    return {
        "total": batch["total"],
        "done": batch["done"],
        "remaining": remaining,
        "failed": [_names(t) for t in batch["failed"]],
        "paused": _paused if remaining else None,
    }


def add(owner: str, tracks: list[dict]) -> dict:
    """Ajoute des titres a la file du compte. Ceux qui y sont deja sont
    ignores ; ceux qui avaient echoue sont retentes."""
    with _lock:
        batches = _load()
        batch = batches.get(owner)
        if batch is None or not batch["queue"]:
            batch = {"total": 0, "done": 0, "failed": [], "queue": []}
        known = {_key(t) for t in batch["queue"]}
        for track in tracks:
            if len(batch["queue"]) >= MAX_TRACKS:
                break
            if _key(track) in known:
                continue
            known.add(_key(track))
            batch["queue"].append({**track, "tries": 0})
        batch["failed"] = [t for t in batch["failed"] if _key(t) not in known]
        batch["total"] = batch["done"] + len(batch["failed"]) + len(batch["queue"])
        batches[owner] = batch
        _save()
        view = _view(batch)
    _wake.set()
    return view


def status(owner: str) -> dict:
    with _lock:
        return _view(_load().get(owner))


def waiting() -> dict:
    """Titres encore a telecharger, tous comptes confondus (espace admin)."""
    with _lock:
        count = sum(len(b["queue"]) for b in _load().values())
    return {"waiting": count, "paused": _paused if count else None}


def cancel(owner: str) -> None:
    """Le titre en cours se termine, les autres sont oublies."""
    with _lock:
        if _load().pop(owner, None) is not None:
            _save()


def _next() -> tuple[str, dict] | None:
    """Prochain titre, chaque compte a son tour."""
    global _last_owner
    with _lock:
        waiting = sorted(o for o, b in _load().items() if b["queue"])
        if not waiting:
            return None
        owner = next((o for o in waiting if o > _last_owner), waiting[0])
        _last_owner = owner
        return owner, dict(_batches[owner]["queue"][0])


def _record(owner: str, track: dict, ok: bool) -> None:
    with _lock:
        batch = _load().get(owner)
        # Annule pendant le telechargement.
        if batch is None or not batch["queue"]:
            return
        if _key(batch["queue"][0]) != _key(track):
            return
        current = batch["queue"].pop(0)
        if ok:
            batch["done"] += 1
        else:
            current["tries"] += 1
            if current["tries"] < MAX_TRIES:
                batch["queue"].append(current)
            else:
                batch["failed"].append(_names(current))
        _save()


def _disk_full() -> bool:
    minimum = float(os.environ.get("BATCH_MIN_FREE_GB", "10")) * 1024**3
    return shutil.disk_usage(os.environ.get("MUSIC_DIR", "/music")).free < minimum


def step(download: Callable[[str, str, str | None], bool]) -> float | None:
    """Traite un titre. Renvoie le temps a attendre avant le suivant (en
    secondes), ou None s'il n'y a plus rien a faire."""
    global _paused, _consecutive_failures
    todo = _next()
    if todo is None:
        _paused = None
        return None
    if _disk_full():
        _paused = "disk_full"
        return PAUSE_SECONDS
    _paused = None
    owner, track = todo
    try:
        ok = download(track["artist"], track["title"], track["album"] or None)
    except Exception as exc:  # noqa: BLE001 - un titre ne doit pas arreter la file
        print(f"SERIE: echec inattendu : {exc!r}")
        ok = False
    _record(owner, track, ok)
    _consecutive_failures = 0 if ok else _consecutive_failures + 1
    if _consecutive_failures >= FAILURES_BEFORE_PAUSE:
        _consecutive_failures = 0
        with _lock:
            more = any(b["queue"] for b in _load().values())
        if more:
            _paused = "too_many_failures"
            print("SERIE: trop d'echecs de suite, pause")
            return PAUSE_SECONDS
    return 0


def run_forever(download: Callable[[str, str, str | None], bool]) -> None:
    while True:
        try:
            wait = step(download)
        except Exception as exc:  # noqa: BLE001 - fichier illisible, disque absent...
            print(f"SERIE: {exc!r}")
            wait = PAUSE_SECONDS
        if wait:
            time.sleep(wait)
        elif wait is None:
            _wake.wait()
            _wake.clear()
