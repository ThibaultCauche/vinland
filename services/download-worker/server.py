"""Service de telechargement automatique pour Vinland.

Comble le trou identifie avec l'utilisateur : l'app peut afficher un artiste/
titre trouve via Deezer (DiscoveryService) que le NAS ne possede pas encore,
mais n'a jusqu'ici aucun moyen de le rendre ecoutable. Ce service recoit une
requete "artiste - titre", tente d'abord un telechargement torrent via
Lidarr (voir lidarr.py -- meilleure qualite/fiabilite, surtout pour les
artistes niche, mais necessite un nom d'album et la stack Lidarr/Prowlarr/
qBittorrent deja configuree sur le NAS), et si Lidarr echoue ou n'est pas
configure, retombe sur spotDL (recherche Spotify pour les metadonnees, audio
recupere sur YouTube Music/YouTube -- plan de repli, fonctionne sans aucun
compte). Avant le scan Navidrome, les tags du resultat sont harmonises via
beets/MusicBrainz (voir beets_tagger.py -- bibliotheque venue de sources
variees : rips Spotify, YouTube->mp3, FLAC, spotdl, imports manuels, aux
tags pas toujours coherents, ce qui faisait parfois regrouper des titres
dans de faux albums cote Navidrome). Le meme passage beets est disponible a
la demande sur toute la bibliotheque via /maintenance/run-tag-scan, pour
rattraper ce qui a ete importe avant sa mise en place.

Volontairement un seul fichier + stdlib pour la couche HTTP (meme logique que
avatar-server/server.py) : la seule vraie dependance externe est spotdl
lui-meme, invoque en sous-processus CLI plutot qu'importe comme lib, parce
que c'est la surface documentee/testee du projet (son API Python interne
n'est pas garantie stable entre versions). lidarr.py ne parle qu'a l'API
REST de Lidarr (stdlib urllib, comme deletion.py pour Navidrome), aucune
dependance supplementaire. beets_tagger.py invoque `beet` en sous-processus
CLI (meme raisonnement que spotdl), seule vraie dependance Python
supplementaire (voir requirements.txt).

Authentification : compte Navidrome de chacun (voir navidrome_auth.py). Les
routes /maintenance/* sont reservees aux comptes admin de Navidrome. L'ancienne
cle partagee X-Api-Key reste acceptee pendant la transition
(ACCEPT_LEGACY_API_KEY) pour les telechargements et imports seulement.

Routes (toutes authentifiees sauf /healthz et /invite/) :
  GET  /healthz                          -> 200 ok
  POST /downloads                         -> cree un job {"artist": str, "title": str, "album": str|null}
                                              reponse {"job_id": str, "status": "queued"}
  GET  /downloads                         -> liste des jobs recents (plus recent d'abord)
  GET  /downloads/<job_id>                -> statut d'un job
  GET  /maintenance/deletion-candidates   -> apercu (rien n'est deplace) des morceaux
                                              eligibles a la corbeille selon la regle
                                              d'inactivite (voir deletion.py)
  POST /maintenance/run-deletion-check    -> declenche reellement un passage de
                                              suppression (deplacement en corbeille +
                                              purge de la corbeille perimee) sans
                                              attendre la prochaine execution planifiee
  GET  /maintenance/trash                 -> ce qui est actuellement en corbeille et
                                              dans combien de jours ce sera purge
  POST /imports                           -> upload multipart/form-data d'un ou plusieurs
                                              fichiers audio locaux (champ "files", repetable) ;
                                              reponse {"job_id": str, "status": "queued",
                                              "file_count": int}
  GET  /imports/<job_id>                  -> statut d'un import, avec pour chaque fichier
                                              son song_id Subsonic si trouve apres le scan
                                              (voir _resolve_song_id)
  POST /maintenance/run-tag-scan          -> lance un passage beets (harmonisation des
                                              tags via MusicBrainz) sur TOUTE la bibliotheque,
                                              pas seulement les nouveaux telechargements ;
                                              reponse {"job_id": str, "status": "queued"}
  POST /invitations                       -> (admin) cree une invitation a ouvrir un
                                              compte {"server_url": str, "label": str} ;
                                              voir invitations.py
  GET  /invitations                       -> (admin) invitations en attente
  DELETE /invitations/<id>                -> (admin) annule une invitation
  GET  /invite/<code>                     -> page web de l'invitation (sans compte)
  GET  /invite/<code>/info                -> la meme chose en JSON (sans compte)
  POST /invite/<code>                     -> cree le compte {"username": str,
                                              "password": str} (sans compte)
  POST /plays                             -> ecoutes du compte {"plays": [{"id", "title",
                                              "artist", "seconds", "day", "hour"}]} ;
                                              voir stats.py pour ce qui en est garde
  GET  /announcement                      -> annonce en cours {"announcement": {...}|null}
  GET  /polls                             -> sondages auxquels le compte n'a pas repondu
  POST /polls/<id>/answer                 -> {"choices": [int], "text": str}, une seule fois
  GET  /admin/polls                       -> (admin) sondages et reponses
  POST /admin/polls                       -> (admin) nouveau sondage {"question", "options",
                                              "multiple", "allow_text"} ; voir polls.py
  POST /admin/polls/<id>/close            -> (admin) termine un sondage
  DELETE /admin/polls/<id>                -> (admin) supprime un sondage et ses reponses
  GET  /admin/overview?days=30            -> (admin) totaux, courbes et classements
  GET  /admin/users?days=30               -> (admin) comptes et leur activite
  GET  /admin/users/<id>/activity?days=30 -> (admin) ce que ce compte ecoute
  DELETE /admin/users/<id>                -> (admin) supprime le compte
  GET  /admin/downloads                   -> (admin) demandes en cours et passees
  GET  /admin/server                      -> (admin) bibliotheque, analyse, disque
  POST /admin/scan                        -> (admin) relance l'analyse de Navidrome
  POST /admin/announcement                -> (admin) publie une annonce {"text": str}
  DELETE /admin/announcement              -> (admin) retire l'annonce
  GET  /accounts                          -> (admin) comptes non admin
  POST /password-resets                   -> (admin) lien /invite/<code> pour choisir un
                                              nouveau mot de passe {"server_url": str,
                                              "username": str}
  POST /batches                           -> telecharge toute une liste en arriere-plan
                                              {"tracks": [{"artist", "title", "album"}]} ;
                                              voir batches.py
  GET  /batches                           -> avancement de sa propre liste
  DELETE /batches                         -> l'arrete
  GET  /maintenance/tag-scan/<job_id>     -> statut d'un scan de tags ({"status", "stage",
                                              "summary", "error"} -- meme forme que
                                              GET /downloads/<job_id>)

Variables d'environnement :
  DOWNLOAD_WORKER_API_KEY    ancienne cle partagee, acceptee pendant la transition
  ACCEPT_LEGACY_API_KEY      "false" pour refuser l'ancienne cle (defaut "true")
  MAX_ACTIVE_JOBS_PER_USER   telechargements en attente/en cours par compte (defaut: 20)
  MUSIC_DIR                  racine de la bibliotheque Navidrome partagee (defaut: /music).
                               beets_tagger y stocke son etat (config/DB/log generes) dans
                               <MUSIC_DIR>/.beets-state (prefixe par un point, comme .trash :
                               ignore par Navidrome au scan) -- rien a configurer en plus.
  PORT                        port d'ecoute (defaut: 8090)
  AUDIO_FORMAT                format de sortie spotDL (defaut: mp3)
  AUDIO_BITRATE                bitrate cible (defaut: 320k)
  BATCH_MIN_FREE_GB           les telechargements en serie (batches.py) attendent
                              s'il reste moins de place que ca (defaut: 10)
  MAX_CONCURRENT_DOWNLOADS    telechargements spotDL simultanes (defaut: 2)
  DOWNLOAD_TIMEOUT_SECONDS    delai max par telechargement spotDL (defaut: 300)
  LIDARR_URL / LIDARR_API_KEY / LIDARR_ROOT_FOLDER / LIDARR_QUALITY_PROFILE_ID /
  LIDARR_METADATA_PROFILE_ID  voir lidarr.py (optionnel : sans LIDARR_URL,
                               ce chemin est juste saute et spotDL reste le
                               seul mecanisme, comme avant)
  LIDARR_TIMEOUT_SECONDS      delai max d'attente d'un grab+import Lidarr
                               avant repli sur spotDL (defaut: 900 = 15 min,
                               un torrent peut prendre plus longtemps qu'un
                               telechargement YouTube direct)
  NAVIDROME_URL               ex: https://mon-nas.exemple.ts.net (optionnel :
                               si absent, le scan post-telechargement est juste saute,
                               et la suppression automatique reste desactivee)
  MAX_IMPORT_BODY_BYTES       taille max du corps d'un POST /imports (defaut: 500 Mo)
  NAVIDROME_USER              compte Navidrome utilise pour startScan.view et la regle
                               de suppression (voir deletion.py)
  NAVIDROME_PASSWORD           mot de passe de ce compte
  DELETION_ENABLED             "true" pour activer la suppression automatique planifiee
                               (defaut: false -- desactivee tant que tu n'as pas verifie
                               /maintenance/deletion-candidates toi-meme). Tant que ce
                               n'est pas "true", POST /maintenance/run-deletion-check
                               est refuse (403), meme pour un admin.
  DELETION_TRASH_AFTER_DAYS   jours d'inactivite avant mise en corbeille (defaut: 30)
  DELETION_PURGE_AFTER_DAYS   jours en corbeille avant suppression definitive (defaut: 14)
  DELETION_CHECK_INTERVAL_HOURS  frequence du passage automatique (defaut: 24)
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request
import uuid
from email import policy
from email.parser import BytesParser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import admin
import batches
import beets_tagger
import deletion
import invitations
import lidarr
import loudness
import navidrome_auth
import polls
import stats

try:
    from mutagen import File as MutagenFile
except ImportError:  # pragma: no cover - requirements.txt le garantit en prod
    MutagenFile = None

MAX_BODY_BYTES = 16 * 1024  # une requete de telechargement est juste du texte
MAX_PLAYS_BODY_BYTES = 256 * 1024
MAX_IMPORT_BODY_BYTES = int(
    os.environ.get("MAX_IMPORT_BODY_BYTES", str(500 * 1024 * 1024))
)
JOB_HISTORY_LIMIT = 200  # jobs conserves en memoire pour GET /downloads
AUDIO_EXTENSIONS = {".mp3", ".flac", ".m4a", ".ogg", ".opus", ".wav"}
_SAFE_PATH_RE = re.compile(r"[^\w\s.,'()&\[\]-]", re.UNICODE)
# Liens acceptes pour un telechargement direct (son absent de Spotify/
# Deezer, dispo seulement sur YouTube ou SoundCloud) -- voir _run_ytdlp.
MEDIA_URL_HOSTS = {
    "youtube.com",
    "www.youtube.com",
    "m.youtube.com",
    "music.youtube.com",
    "youtu.be",
    "soundcloud.com",
    "m.soundcloud.com",
    "on.soundcloud.com",
}

_jobs: dict[str, dict] = {}
# Compte qui a demande chaque telechargement (pas dans le job lui-meme :
# GET /downloads le renverrait a tout le monde).
_job_owner: dict[str, str] = {}
_jobs_lock = threading.Lock()
_download_semaphore: threading.Semaphore | None = None

_import_jobs: dict[str, dict] = {}
_import_jobs_lock = threading.Lock()

_tag_jobs: dict[str, dict] = {}
_tag_jobs_lock = threading.Lock()


def _beets_state_dir() -> Path:
    return _music_dir_root() / ".beets-state"


def _retag_quietly(job_id_for_stage: str | None, files: list[str]) -> None:
    """Appelle beets sur les fichiers tout juste ecrits, avant le scan
    Navidrome (pour qu'il indexe directement les tags corriges). Ne doit
    jamais faire echouer le job appelant : un souci beets (pas installe,
    bug, ...) est journalise et ignore, comme un souci de scan Navidrome."""
    if job_id_for_stage:
        _set_stage(job_id_for_stage, "tagging")
    try:
        result = beets_tagger.retag_paths(files, _music_dir_root(), _beets_state_dir())
        if not result.get("ok", True):
            print(f"BEETS: {result.get('summary')}", file=sys.stderr)
    except Exception as exc:  # noqa: BLE001
        print(f"BEETS error (ignore, non bloquant): {exc}", file=sys.stderr)
    # Volume egalise : mesure le volume du titre et l'ecrit en tags
    # ReplayGain, avant le scan Navidrome (voir loudness.py).
    try:
        counts = loudness.tag_files(files)
        if counts.get("failed"):
            print(f"LOUDNESS: {counts}", file=sys.stderr)
    except Exception as exc:  # noqa: BLE001
        print(f"LOUDNESS error (ignore, non bloquant): {exc}", file=sys.stderr)


def _music_dir() -> Path:
    d = Path(os.environ.get("MUSIC_DIR", "/music")) / "_auto-downloads"
    d.mkdir(parents=True, exist_ok=True)
    return d


def _music_dir_root() -> Path:
    # La regle de suppression s'applique a toute la bibliotheque (pas
    # seulement aux telechargements automatiques) -- contrairement a
    # _music_dir(), pas de sous-dossier _auto-downloads ici.
    return Path(os.environ.get("MUSIC_DIR", "/music"))


def _imports_dir() -> Path:
    d = Path(os.environ.get("MUSIC_DIR", "/music")) / "_manual-imports"
    d.mkdir(parents=True, exist_ok=True)
    return d


def _max_active_jobs_per_user() -> int:
    return int(os.environ.get("MAX_ACTIVE_JOBS_PER_USER", "20"))


def _active_jobs_of(owner: str) -> int:
    """Telechargements encore en attente ou en cours pour ce compte."""
    with _jobs_lock:
        return sum(
            1
            for job_id, who in _job_owner.items()
            if who == owner
            and _jobs.get(job_id, {}).get("status") in ("queued", "running")
        )


def _env_flag(name: str) -> bool:
    """Vrai seulement si la variable vaut "true" : toute autre valeur, ou son
    absence, garde la fonction coupee."""
    return os.environ.get(name, "").strip().lower() == "true"


def _deletion_trash_after_days() -> int:
    return int(os.environ.get("DELETION_TRASH_AFTER_DAYS", "30"))


def _deletion_purge_after_days() -> int:
    return int(os.environ.get("DELETION_PURGE_AFTER_DAYS", "14"))


def _run_deletion_cycle() -> dict:
    """Un passage complet : deplace en corbeille ce qui est inactif depuis
    trop longtemps, purge ce qui est en corbeille depuis trop longtemps,
    puis relance un scan Navidrome (des fichiers ont disparu de son
    arborescence, il doit le savoir sans attendre son propre scan periodique)."""
    music_root = _music_dir_root()
    candidates, _stats = deletion.find_deletion_candidates(_deletion_trash_after_days())
    moved = deletion.move_to_trash(music_root, candidates)
    purged = deletion.purge_old_trash(music_root, _deletion_purge_after_days())

    if moved:
        _trigger_navidrome_scan()

    result = {
        "moved_to_trash": moved,
        "purged_permanently": purged,
        "ran_at": time.time(),
    }
    print(
        f"DELETION CHECK: {len(moved)} deplaces en corbeille, "
        f"{len(purged)} purges definitivement"
    )
    return result


def _deletion_scheduler_loop() -> None:
    interval_seconds = int(os.environ.get("DELETION_CHECK_INTERVAL_HOURS", "24")) * 3600
    while True:
        time.sleep(interval_seconds)
        if os.environ.get("DELETION_ENABLED", "").lower() != "true":
            continue
        if not deletion._navidrome_creds_configured():
            continue
        try:
            _run_deletion_cycle()
        except Exception as exc:  # noqa: BLE001
            print(f"DELETION CHECK error: {exc}", file=sys.stderr)


def _sanitize_path_component(value: str) -> str:
    # spotDL ecrit deja un nom de fichier raisonnable, mais {artist}/{album}
    # viennent du champ libre envoye par l'app -- on coupe tout ce qui
    # pourrait sortir du dossier cible (separateurs, '..') avant de s'en
    # servir dans un chemin.
    value = value.strip().replace("/", "-").replace("\\", "-")
    value = _SAFE_PATH_RE.sub("", value)
    return value[:120] or "Inconnu"


def _snapshot_files(root: Path) -> set[Path]:
    if not root.exists():
        return set()
    return {p for p in root.rglob("*") if p.is_file()}


def _run_spotdl(query: str, output_template: str) -> subprocess.CompletedProcess:
    audio_format = os.environ.get("AUDIO_FORMAT", "mp3")
    bitrate = os.environ.get("AUDIO_BITRATE", "320k")
    timeout = int(os.environ.get("DOWNLOAD_TIMEOUT_SECONDS", "300"))
    cmd = [
        sys.executable,
        "-m",
        "spotdl",
        "download",
        query,
        "--output",
        output_template,
        "--format",
        audio_format,
        "--bitrate",
        bitrate,
        "--print-errors",
        # Sans --audio, spotdl ne cherche que sur YouTube Music (son defaut,
        # un seul provider) : un titre niche absent de son catalogue (plus
        # restreint que YouTube "classique", ex: remix/bootleg/version rare)
        # echouait alors completement au lieu de retomber sur YouTube tout
        # court (retour utilisateur). Liste de repli, pas juste un 2e essai
        # independant : spotdl passe au suivant seulement si le precedent n'a
        # rien trouve.
        "--audio",
        "youtube-music",
        "youtube",
    ]
    return subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        timeout=timeout,
        check=False,
    )


def _valid_media_url(raw: str) -> str | None:
    """L'URL si c'est un lien http(s) YouTube/SoundCloud, sinon None."""
    try:
        parsed = urllib.parse.urlsplit(raw)
    except ValueError:
        return None
    if parsed.scheme not in ("http", "https"):
        return None
    if (parsed.hostname or "").lower() not in MEDIA_URL_HOSTS:
        return None
    return raw


def _run_ytdlp(url: str, output_template: str) -> subprocess.CompletedProcess:
    """Telechargement direct d'un lien (yt-dlp est installe avec spotdl)."""
    timeout = int(os.environ.get("DOWNLOAD_TIMEOUT_SECONDS", "300"))
    cmd = [
        sys.executable,
        "-m",
        "yt_dlp",
        "-x",
        "--audio-format",
        "mp3",
        "--audio-quality",
        "0",
        "--embed-metadata",
        "--embed-thumbnail",
        "--no-playlist",
        "--no-progress",
        "-o",
        output_template,
        # "--" : l'URL ne peut jamais etre lue comme une option.
        "--",
        url,
    ]
    return subprocess.run(
        cmd, capture_output=True, text=True, timeout=timeout, check=False
    )


def _write_tags(files: list[str], artist: str, title: str, album: str | None) -> None:
    """Remplace les tags tires de la page YouTube/SoundCloud (souvent
    « Artiste - Titre (Official Video) ») par les noms choisis dans l'app."""
    if MutagenFile is None:
        return
    for path in files:
        try:
            audio = MutagenFile(path, easy=True)
            if audio is None:
                continue
            audio["artist"] = artist
            audio["title"] = title
            if album:
                audio["album"] = album
            audio.save()
        except Exception as exc:  # noqa: BLE001 - un tag rate ne doit pas faire echouer le job
            print(f"TAGS non ecrits pour {path}: {exc}", file=sys.stderr)


def _trigger_navidrome_scan() -> tuple[bool, str]:
    if not deletion._navidrome_creds_configured():
        return (
            False,
            "scan Navidrome saute (NAVIDROME_URL/USER/PASSWORD non configures)",
        )
    try:
        body = deletion._subsonic_get("startScan.view")
        status = body.get("status", "?")
        if status != "ok":
            return False, f"Navidrome a repondu status={status}: {body}"
        return True, "scan Navidrome declenche"
    except Exception as exc:  # noqa: BLE001 - un scan rate ne doit pas faire echouer le job
        return False, f"echec de l'appel a startScan.view : {exc}"


def _wait_for_scan_to_finish(timeout_seconds: int = 120) -> None:
    """Attend la fin du scan Navidrome en cours plutot que de deviner un
    delai fixe -- un import de plusieurs centaines de fichiers (cas "musiques
    likees d'un ami") peut prendre bien plus longtemps qu'un seul
    telechargement spotdl."""
    time.sleep(1.5)  # laisse startScan.view passer scanning=true avant le 1er poll
    deadline = time.monotonic() + timeout_seconds
    while time.monotonic() < deadline:
        try:
            body = deletion._subsonic_get("getScanStatus.view")
        except Exception:  # noqa: BLE001 - tant pis, on retente jusqu'au timeout
            time.sleep(2)
            continue
        if not body.get("scanStatus", {}).get("scanning", False):
            return
        time.sleep(2)


def _read_tags(path: Path, original_filename: str) -> tuple[str, str]:
    """Retourne (artist, title) depuis les tags ID3/du conteneur, avec repli
    sur le NOM DE FICHIER ORIGINAL (pas path.stem, qui porte le prefixe
    d'index anti-collision "000_" ajoute a l'ecriture -- voir
    _handle_import_upload) au format "Artiste - Titre.ext" (convention la
    plus courante pour une bibliotheque telechargee/exportee)."""
    if MutagenFile is not None:
        try:
            tags = MutagenFile(path, easy=True)
            if tags:
                artist = (tags.get("artist") or [""])[0]
                title = (tags.get("title") or [""])[0]
                if artist and title:
                    return artist, title
        except Exception:  # noqa: BLE001, S110 - tags corrompus/absents, on retombe sur le nom
            pass
    stem = Path(original_filename).stem
    if " - " in stem:
        artist, _, title = stem.partition(" - ")
        return artist.strip(), title.strip()
    return "", stem


def _resolve_song_id(artist: str, title: str) -> str | None:
    """Cherche le morceau tout juste importe dans le catalogue Navidrome via
    search3.view (recherche plein texte), pour recuperer son song_id Subsonic
    et pouvoir l'ajouter a une playlist cote app. Matching best-effort : pas
    besoin de reimplementer MatchingService (deja cote Dart) ici, un morceau
    qu'on vient nous-meme d'ecrire sur le disque puis de scanner n'a pas de
    faux positifs a departager, juste un nom exact a retrouver."""
    query = title or artist
    if not query or not deletion._navidrome_creds_configured():
        return None
    try:
        result = deletion._subsonic_get(
            "search3.view",
            {"query": query, "songCount": 20, "artistCount": 0, "albumCount": 0},
        )
    except Exception:  # noqa: BLE001
        return None
    songs = result.get("searchResult3", {}).get("song", [])
    norm_title = title.strip().lower()
    norm_artist = artist.strip().lower()
    for song in songs:
        if (song.get("title") or "").strip().lower() != norm_title:
            continue
        if not norm_artist or norm_artist in (song.get("artist") or "").strip().lower():
            return song.get("id")
    return songs[0].get("id") if len(songs) == 1 else None


def _parse_multipart_files(content_type: str, body: bytes) -> list[tuple[str, bytes]]:
    """Extrait les parties "fichier" (celles avec un filename) d'un corps
    multipart/form-data, en stdlib pur (email.parser) plutot que le module
    cgi -- deprecie puis retire en Python 3.13, alors que la contrainte
    "un seul fichier + stdlib" de ce service doit rester valable dans le
    temps."""
    header = f"Content-Type: {content_type}\r\nMIME-Version: 1.0\r\n\r\n".encode(
        "ascii"
    )
    msg = BytesParser(policy=policy.default).parsebytes(header + body)
    if not msg.is_multipart():
        return []
    files = []
    for part in msg.iter_parts():
        filename = part.get_filename()
        if filename:
            files.append((filename, part.get_payload(decode=True)))
    return files


def _run_import_job(job_id: str) -> None:
    with _import_jobs_lock:
        job = _import_jobs[job_id]
        job["status"] = "running"
        job["started_at"] = time.time()
        files = job["files"]

    _retag_quietly(None, [entry["saved_path"] for entry in files])

    scanned, scan_message = _trigger_navidrome_scan()
    if scanned:
        _wait_for_scan_to_finish()

    for entry in files:
        artist, title = _read_tags(
            Path(entry["saved_path"]), entry["original_filename"]
        )
        entry["artist"] = artist
        entry["title"] = title
        entry["song_id"] = _resolve_song_id(artist, title) if scanned else None
        entry["matched"] = entry["song_id"] is not None

    with _import_jobs_lock:
        job["status"] = "done"
        job["navidrome_scan_triggered"] = scanned
        job["navidrome_scan_message"] = scan_message
        job["finished_at"] = time.time()


def _run_tag_scan_job(job_id: str) -> None:
    """Passage beets sur TOUTE la bibliotheque (bouton 'Harmoniser la
    bibliotheque' des parametres) -- contrairement a _retag_quietly, appele
    une seule fois a la demande, pas apres chaque telechargement. -i cote
    beets_tagger.retag_library rend les re-clics suivants rapides (seuls
    les dossiers nouveaux depuis le dernier scan sont retraites)."""
    with _tag_jobs_lock:
        _tag_jobs[job_id].update(
            status="running", stage="tagging", started_at=time.time()
        )
    try:
        result = beets_tagger.retag_library(_music_dir_root(), _beets_state_dir())
    except Exception as exc:  # noqa: BLE001
        with _tag_jobs_lock:
            _tag_jobs[job_id].update(
                status="failed", stage="failed", error=str(exc), finished_at=time.time()
            )
        return
    with _tag_jobs_lock:
        _tag_jobs[job_id].update(
            status="done" if result.get("ok") else "failed",
            stage="done" if result.get("ok") else "failed",
            summary=result.get("summary"),
            error=None if result.get("ok") else result.get("summary"),
            finished_at=time.time(),
        )


def _set_stage(job_id: str, stage: str) -> None:
    with _jobs_lock:
        if job_id in _jobs:
            _jobs[job_id]["stage"] = stage


def _finish_job_success(job_id: str, files: list[str], source: str) -> None:
    _retag_quietly(job_id, files)
    _set_stage(job_id, "scanning_library")
    scanned, scan_message = _trigger_navidrome_scan()
    if scanned:
        # Attend la fin reelle du scan (pas juste son declenchement) --
        # sinon l'app peut faire son syncRecentlyAdded() juste apres ce
        # "done" alors que Navidrome n'a pas encore fini d'indexer le
        # fichier, et ne voit donc rien de nouveau (meme symptome que
        # l'ancien bug d'import : voir _run_import_job).
        _wait_for_scan_to_finish()
    with _jobs_lock:
        _jobs[job_id].update(
            status="done",
            files=files,
            source=source,
            navidrome_scan_triggered=scanned,
            navidrome_scan_message=scan_message,
            finished_at=time.time(),
        )
    _set_stage(job_id, "done")


def _try_lidarr(job_id: str, artist: str, album: str | None) -> bool:
    """Tente le chemin Lidarr (torrent) avant spotdl. Renvoie True si les
    fichiers sont maintenant sur le disque et le job a ete marque 'done' --
    dans ce cas _run_job doit s'arreter la, sinon continuer vers spotdl."""
    if not album or not lidarr.configured():
        return False
    library_root = _music_dir_root()
    before = _snapshot_files(library_root)
    timeout = int(os.environ.get("LIDARR_TIMEOUT_SECONDS", "900"))
    got_it = lidarr.try_download(
        artist, album, on_stage=lambda s: _set_stage(job_id, s), timeout_seconds=timeout
    )
    if not got_it:
        _set_stage(job_id, "lidarr_unavailable")
        return False
    after = _snapshot_files(library_root)
    new_files = sorted(str(p) for p in (after - before))
    if not new_files:
        # Lidarr dit "termine" mais rien de nouveau sur le disque commun --
        # prudence, on retombe sur spotdl plutot que de declarer un succes
        # dont on n'a aucune preuve fichier.
        _set_stage(job_id, "lidarr_unavailable")
        return False
    _finish_job_success(job_id, new_files, source="lidarr")
    return True


def _run_job(
    job_id: str, artist: str, title: str, album: str | None, url: str | None = None
) -> None:
    assert _download_semaphore is not None
    with _jobs_lock:
        _jobs[job_id]["status"] = "running"
        _jobs[job_id]["started_at"] = time.time()

    # Lien direct (YouTube/SoundCloud) : ni Lidarr ni spotdl, qui passent
    # par le catalogue Spotify et echouent sur un son qui n'y est pas.
    if not url and _try_lidarr(job_id, artist, album):
        return

    tool = "yt-dlp" if url else "spotdl"
    _set_stage(job_id, "downloading" if url else "spotdl_downloading")
    query = f"{artist} - {title}"
    library_root = _music_dir()
    safe_artist = _sanitize_path_component(artist)
    # Repli sur le TITRE (pas l'artiste) quand aucun album n'est connu (single
    # Deezer "Inconnu", cas frequent) : avec l'artiste comme repli, deux
    # singles differents du meme artiste sans album atterrissaient tous les
    # deux dans le MEME dossier "Artiste/Artiste/", et Navidrome (qui groupe
    # par dossier) les fusionnait a tort en un seul faux album contenant des
    # titres sans aucun rapport (retour utilisateur -- ex: deux singles
    # "VALORANT" distincts fusionnes ensemble). Le titre est propre a chaque
    # morceau, donc chaque single sans album obtient desormais son propre
    # dossier.
    safe_album = (
        _sanitize_path_component(album) if album else _sanitize_path_component(title)
    )
    output_template = str(
        library_root / safe_artist / safe_album / "{title}.{output-ext}"
    )
    # Meme rangement que spotdl, nomme d'apres le titre choisi dans l'app
    # ("%" double : yt-dlp le lirait comme un champ de son modele).
    ytdlp_template = str(
        library_root
        / safe_artist
        / safe_album
        / (_sanitize_path_component(title).replace("%", "%%") + ".%(ext)s")
    )

    # Seulement le dossier du titre : un autre telechargement tourne souvent
    # en meme temps, et ses fichiers ne sont pas a nous (tags compris).
    target_dir = library_root / safe_artist / safe_album
    before = _snapshot_files(target_dir)

    with _download_semaphore:
        try:
            if url:
                result = _run_ytdlp(url, ytdlp_template)
            else:
                result = _run_spotdl(query, output_template)
        except subprocess.TimeoutExpired:
            _set_stage(job_id, "failed")
            with _jobs_lock:
                _jobs[job_id].update(
                    status="failed",
                    error="delai depasse (DOWNLOAD_TIMEOUT_SECONDS)",
                    finished_at=time.time(),
                )
            return

    after = _snapshot_files(target_dir)
    new_files = sorted(str(p) for p in (after - before))

    # spotDL renvoie le code 0 meme quand il "skip" un morceau parce que le
    # fichier cible existe deja (un essai precedent, un doublon) -- dans ce
    # cas le diff avant/apres est vide alors que le fichier voulu est bel et
    # bien present. On ne considere donc l'absence de nouveau fichier comme
    # un echec que si spotDL a aussi rendu un code d'erreur ; sinon on
    # retombe sur ce qui existe deja dans le dossier cible.
    result_files = new_files
    if not result_files and result.returncode == 0:
        result_files = (
            sorted(
                str(p)
                for p in target_dir.glob("*")
                if p.suffix.lower() in AUDIO_EXTENSIONS
            )
            if target_dir.exists()
            else []
        )

    if result.returncode != 0 or not result_files:
        tail = "\n".join((result.stdout + result.stderr).splitlines()[-15:])
        _set_stage(job_id, "failed")
        with _jobs_lock:
            _jobs[job_id].update(
                status="failed",
                error=tail or f"{tool} a quitte avec le code {result.returncode}",
                finished_at=time.time(),
            )
        return

    if url:
        _write_tags(result_files, artist, title, album)
    _finish_job_success(job_id, result_files, source=tool)


def _run_job_and_record(
    job_id: str, artist: str, title: str, album: str | None, url: str | None
) -> None:
    """_run_job, puis une trace durable du resultat pour l'espace admin
    (_jobs est perdu au redemarrage)."""
    try:
        _run_job(job_id, artist, title, album, url)
    except Exception as exc:  # noqa: BLE001 - sinon le job resterait « en cours »
        print(f"DOWNLOAD error: {exc}", file=sys.stderr)
        with _jobs_lock:
            _jobs[job_id].update(
                status="failed", stage="failed", error=str(exc), finished_at=time.time()
            )
    with _jobs_lock:
        job = dict(_jobs[job_id])
    _record_quietly(stats.record_download_result, job)


def _record_quietly(record, *args) -> None:
    """Un compteur rate ne doit jamais faire echouer un telechargement."""
    try:
        record(*args)
    except Exception as exc:  # noqa: BLE001
        print(f"STATS error (ignore): {exc}", file=sys.stderr)


def _register_job(
    artist: str, title: str, album: str | None, url: str | None, owner: str | None
) -> str:
    job_id = uuid.uuid4().hex
    with _jobs_lock:
        if owner is not None:
            _job_owner[job_id] = owner
        _jobs[job_id] = {
            "job_id": job_id,
            "status": "queued",
            "stage": "queued",
            "artist": artist,
            "title": title,
            "album": album,
            "url": url,
            "created_at": time.time(),
            "started_at": None,
            "finished_at": None,
            "files": [],
            "source": None,
            "error": None,
        }
        # Purge le plus ancien si on depasse la limite, pour ne pas
        # grossir indefiniment (jobs seulement en memoire, perdus au
        # redemarrage -- acceptable pour un usage a l'echelle familiale).
        if len(_jobs) > JOB_HISTORY_LIMIT:
            oldest = min(_jobs.values(), key=lambda j: j["created_at"])
            if oldest["status"] in ("done", "failed"):
                del _jobs[oldest["job_id"]]
                _job_owner.pop(oldest["job_id"], None)
    return job_id


def _download_for_batch(artist: str, title: str, album: str | None) -> bool:
    """Un titre d'une serie (voir batches.py), sauf s'il est deja arrive
    entre-temps, par quelqu'un d'autre par exemple."""
    if _resolve_song_id(artist, title):
        return True
    # Sans proprietaire : ne compte pas dans MAX_ACTIVE_JOBS_PER_USER.
    job_id = _register_job(artist, title, album, None, None)
    _run_job_and_record(job_id, artist, title, album, None)
    with _jobs_lock:
        return _jobs.get(job_id, {}).get("status") == "done"


class Handler(BaseHTTPRequestHandler):
    server_version = "VinlandDownloadWorker/1.0"

    def _identify(self):
        """Identite de l'appelant (voir navidrome_auth.py), ou None apres
        avoir repondu 401."""
        identity = navidrome_auth.identify(self.headers, "DOWNLOAD_WORKER_API_KEY")
        if identity is None:
            self._send_json(401, {"error": "authentification Navidrome requise"})
        return identity

    def _require_admin(self) -> navidrome_auth.Identity | None:
        """Routes de maintenance : un compte admin de Navidrome seulement.
        L'ancienne cle partagee (lisible dans l'APK public) n'y donne plus
        acces : elle permettait a n'importe qui de mettre la bibliotheque a
        la corbeille ou de faire reecrire tous les tags."""
        identity = self._identify()
        if identity is None:
            return None
        if not identity.is_admin:
            self._send_json(403, {"error": "reserve aux administrateurs Navidrome"})
            return None
        return identity

    def _send_json(self, status: int, payload: dict) -> None:
        body = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/healthz":
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"ok")
            return

        path = self.path.split("?", 1)[0]
        if path.startswith("/invite/"):
            self._handle_invite_get(path.removeprefix("/invite/"))
            return
        if path.startswith("/admin/"):
            self._handle_admin("GET", path)
            return
        if path.startswith("/maintenance/") or path in (
            "/invitations",
            "/accounts",
        ):
            if not self._require_admin():
                return
        elif path == "/batches":
            owner = self._account()
            if owner is not None:
                self._send_json(200, batches.status(owner))
            return
        elif path == "/polls":
            account = self._account()
            if account is not None:
                self._send_json(200, {"polls": polls.pending(account)})
            return
        elif self._identify() is None:
            return

        if path == "/invitations":
            self._send_json(200, {"invitations": invitations.list_pending()})
            return

        if path == "/announcement":
            self._send_json(200, {"announcement": admin.announcement()})
            return

        if path == "/accounts":
            try:
                self._send_json(200, {"accounts": invitations.list_accounts()})
            except invitations.InvitationError as exc:
                self._send_invitation_error(exc)
            return

        if path == "/downloads":
            with _jobs_lock:
                jobs = sorted(
                    _jobs.values(), key=lambda j: j["created_at"], reverse=True
                )
            self._send_json(200, {"jobs": jobs[:JOB_HISTORY_LIMIT]})
            return

        if path.startswith("/downloads/"):
            job_id = path.removeprefix("/downloads/")
            with _jobs_lock:
                job = _jobs.get(job_id)
            if job is None:
                self._send_json(404, {"error": "unknown job_id"})
                return
            self._send_json(200, job)
            return

        if path.startswith("/imports/"):
            job_id = path.removeprefix("/imports/")
            with _import_jobs_lock:
                job = _import_jobs.get(job_id)
            if job is None:
                self._send_json(404, {"error": "unknown job_id"})
                return
            self._send_json(200, job)
            return

        if path.startswith("/maintenance/tag-scan/"):
            job_id = path.removeprefix("/maintenance/tag-scan/")
            with _tag_jobs_lock:
                job = _tag_jobs.get(job_id)
            if job is None:
                self._send_json(404, {"error": "unknown job_id"})
                return
            self._send_json(200, job)
            return

        if path == "/maintenance/deletion-candidates":
            self._handle_deletion_candidates()
            return

        if path == "/maintenance/trash":
            self._handle_list_trash()
            return

        self._send_json(404, {"error": "not found"})

    def _query_days(self) -> int:
        query = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query)
        try:
            days = int(query.get("days", ["30"])[0])
        except ValueError:
            days = 30
        return max(1, min(days, 365))

    def _handle_admin(self, method: str, path: str) -> None:
        identity = self._require_admin()
        if identity is None:
            return
        try:
            result = self._admin_route(method, path, identity.username)
        except (admin.AdminError, polls.PollError) as exc:
            self._send_json(exc.status, {"error": str(exc), "code": exc.code})
            return
        if result is not None:
            self._send_json(200, result)

    def _admin_route(self, method: str, path: str, by: str) -> dict | None:
        """Reponse de la route, ou None si une erreur est deja partie."""
        parts = path.strip("/").split("/")[1:]
        match (method, parts):
            case ("GET", ["overview"]):
                return stats.overview(self._query_days())
            case ("GET", ["users"]):
                return {"users": admin.list_users(self._query_days())}
            case ("GET", ["users", user_id, "activity"]):
                return admin.user_activity(user_id, self._query_days())
            case ("DELETE", ["users", user_id]):
                admin.delete_user(user_id, by)
                return {"ok": True}
            case ("GET", ["downloads"]):
                return self._admin_downloads()
            case ("GET", ["server"]):
                return admin.server_state()
            case ("POST", ["scan"]):
                started, message = _trigger_navidrome_scan()
                if not started:
                    raise admin.AdminError(502, "scan_failed", message)
                return {"ok": True}
            case ("POST", ["announcement"]):
                payload = self._read_small_json()
                if payload is None:
                    return None
                return {
                    "announcement": admin.publish_announcement(
                        str(payload.get("text") or "")
                    )
                }
            case ("GET", ["polls"]):
                return {"polls": polls.results()}
            case ("POST", ["polls"]):
                payload = self._read_small_json()
                return None if payload is None else polls.create(payload)
            case ("POST", ["polls", poll_id, "close"]):
                polls.close(poll_id)
                return {"ok": True}
            case ("DELETE", ["polls", poll_id]):
                polls.delete(poll_id)
                return {"ok": True}
            case ("DELETE", ["announcement"]):
                admin.remove_announcement()
                return {"ok": True}
        self._send_json(404, {"error": "not found"})
        return None

    def _admin_downloads(self) -> dict:
        with _jobs_lock:
            active = [
                {
                    "id": j["job_id"],
                    "artist": j["artist"],
                    "title": j["title"],
                    "status": j["status"],
                    "stage": j["stage"],
                    "created_at": j["created_at"],
                }
                for j in _jobs.values()
                if j["status"] in ("queued", "running")
            ]
        active.sort(key=lambda j: j["created_at"])
        return {
            "active": active,
            "batches": batches.waiting(),
            "recent": stats.recent_downloads(),
        }

    def _handle_poll_answer(self, poll_id: str) -> None:
        identity = self._identify()
        if identity is None:
            return
        if identity.username is None:
            self._send_json(403, {"error": "compte Navidrome requis"})
            return
        payload = self._read_small_json()
        if payload is None:
            return
        try:
            polls.answer(poll_id, identity.username, payload)
        except polls.PollError as exc:
            self._send_json(exc.status, {"error": str(exc), "code": exc.code})
            return
        self._send_json(200, {"ok": True})

    def _handle_plays(self) -> None:
        identity = self._identify()
        if identity is None:
            return
        if identity.username is None:
            self._send_json(403, {"error": "compte Navidrome requis"})
            return
        payload = self._read_small_json(MAX_PLAYS_BODY_BYTES)
        if payload is None:
            return
        plays = payload.get("plays")
        if not isinstance(plays, list) or len(plays) > stats.MAX_PLAYS_PER_REQUEST:
            self._send_json(
                400, {"error": f"'plays': {stats.MAX_PLAYS_PER_REQUEST} max"}
            )
            return
        self._send_json(200, {"counted": stats.record_plays(identity.username, plays)})

    def _read_small_json(self, limit: int = MAX_BODY_BYTES) -> dict | None:
        """Corps JSON (objet) d'une petite requete, ou None apres avoir
        repondu 400."""
        length = int(self.headers.get("Content-Length", 0))
        if length <= 0 or length > limit:
            self._send_json(400, {"error": f"body must be 1..{limit} bytes"})
            return None
        try:
            payload = json.loads(self.rfile.read(length))
        except ValueError:
            payload = None
        if not isinstance(payload, dict):
            self._send_json(400, {"error": "invalid JSON body"})
            return None
        return payload

    def _send_invitation_error(self, exc: invitations.InvitationError) -> None:
        self._send_json(exc.status, {"error": str(exc), "code": exc.code})

    def _handle_invite_get(self, rest: str) -> None:
        code, _, suffix = rest.partition("/")
        if suffix == "info":
            try:
                self._send_json(200, invitations.describe(code))
            except invitations.InvitationError as exc:
                self._send_invitation_error(exc)
            return
        if suffix:
            self._send_json(404, {"error": "not found"})
            return
        status, page = invitations.page(code)
        body = page.encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        # Le code est dans l'adresse : ne pas le donner au site suivant.
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header(
            "Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'"
        )
        self.end_headers()
        self.wfile.write(body)

    def _handle_invite_accept(self, code: str) -> None:
        payload = self._read_small_json()
        if payload is None:
            return
        username = payload.get("username")
        password = payload.get("password")
        if not isinstance(username, str) or not isinstance(password, str):
            self._send_json(400, {"error": "'username' and 'password' are required"})
            return
        try:
            self._send_json(201, invitations.accept(code, username, password))
        except invitations.InvitationError as exc:
            self._send_invitation_error(exc)

    def _account(self) -> str | None:
        """Compte Navidrome de l'appelant, ou None apres avoir repondu : une
        serie appartient a quelqu'un, l'ancienne cle partagee ne suffit pas."""
        identity = self._identify()
        if identity is None:
            return None
        if not identity.username:
            self._send_json(403, {"error": "compte Navidrome requis"})
            return None
        # Navidrome ignore la casse : « Lea » et « lea » sont le meme compte.
        return identity.username.lower()

    def _handle_create_batch(self) -> None:
        owner = self._account()
        if owner is None:
            return
        payload = self._read_small_json(batches.MAX_BODY_BYTES)
        if payload is None:
            return
        try:
            tracks = batches.clean(payload.get("tracks"))
        except ValueError as exc:
            self._send_json(400, {"error": str(exc)})
            return
        before = batches.status(owner)["remaining"]
        view = batches.add(owner, tracks)
        added = max(0, view["remaining"] - before)
        _record_quietly(stats.record_download_request, owner, added)
        self._send_json(202, view)

    def _handle_create_invitation(self) -> None:
        identity = self._identify()
        if identity is None:
            return
        if not identity.is_admin:
            self._send_json(403, {"error": "reserve aux administrateurs Navidrome"})
            return
        payload = self._read_small_json()
        if payload is None:
            return
        try:
            server_url = str(payload.get("server_url") or "")
            if self.path == "/password-resets":
                created = invitations.create_password_reset(
                    identity.username, server_url, str(payload.get("username") or "")
                )
            else:
                created = invitations.create(
                    identity.username, server_url, str(payload.get("label") or "")
                )
        except invitations.InvitationError as exc:
            self._send_invitation_error(exc)
            return
        self._send_json(201, created)

    def do_DELETE(self):
        path = self.path.split("?", 1)[0]
        if path.startswith("/admin/"):
            self._handle_admin("DELETE", path)
            return
        if path == "/batches":
            owner = self._account()
            if owner is not None:
                batches.cancel(owner)
                self._send_json(200, {"ok": True})
            return
        if not path.startswith("/invitations/"):
            self._send_json(404, {"error": "not found"})
            return
        if not self._require_admin():
            return
        if invitations.revoke(path.removeprefix("/invitations/")):
            self._send_json(200, {"ok": True})
        else:
            self._send_json(404, {"error": "unknown invitation"})

    def _handle_deletion_candidates(self) -> None:
        if not deletion._navidrome_creds_configured():
            self._send_json(
                400,
                {"error": "NAVIDROME_URL/USER/PASSWORD not configured"},
            )
            return
        try:
            candidates, stats = deletion.find_deletion_candidates(
                _deletion_trash_after_days()
            )
        except Exception as exc:  # noqa: BLE001
            self._send_json(500, {"error": f"deletion check failed: {exc}"})
            return
        self._send_json(
            200,
            {
                "trash_after_days": _deletion_trash_after_days(),
                "count": len(candidates),
                "stats": {
                    "total_songs": stats.total_songs,
                    "starred_or_playlisted": stats.starred_or_playlisted,
                    "no_usable_date": stats.no_usable_date,
                    "too_recent": stats.too_recent,
                    "eligible": stats.eligible,
                },
                "candidates": [
                    {
                        "id": c.song.id,
                        "title": c.song.title,
                        "artist": c.song.artist,
                        "album": c.song.album,
                        "path": c.song.path,
                        "last_activity": c.last_activity,
                        "days_inactive": round(c.days_inactive, 1)
                        if c.days_inactive is not None
                        else None,
                    }
                    for c in candidates
                ],
            },
        )

    def _handle_list_trash(self) -> None:
        trash_dir = _music_dir_root() / deletion.TRASH_DIRNAME
        purge_after = _deletion_purge_after_days()
        entries = []
        if trash_dir.exists():
            for sidecar in trash_dir.rglob(f"*{deletion.TRASHED_AT_SUFFIX}"):
                audio_file = Path(str(sidecar)[: -len(deletion.TRASHED_AT_SUFFIX)])
                try:
                    trashed_at = float(sidecar.read_text(encoding="utf-8").strip())
                except Exception:  # noqa: BLE001, S112 - sidecar illisible : ignore
                    continue
                days_in_trash = (time.time() - trashed_at) / 86400
                entries.append(
                    {
                        "path": str(audio_file.relative_to(trash_dir)),
                        "days_in_trash": round(days_in_trash, 1),
                        "days_until_purge": round(
                            max(0.0, purge_after - days_in_trash), 1
                        ),
                    }
                )
        self._send_json(200, {"purge_after_days": purge_after, "entries": entries})

    def _handle_run_deletion_check(self) -> None:
        if not _env_flag("DELETION_ENABLED"):
            self._send_json(
                403, {"error": "suppression automatique desactivee sur le NAS"}
            )
            return
        if not deletion._navidrome_creds_configured():
            self._send_json(
                400,
                {"error": "NAVIDROME_URL/USER/PASSWORD not configured"},
            )
            return
        try:
            result = _run_deletion_cycle()
        except Exception as exc:  # noqa: BLE001
            self._send_json(500, {"error": f"deletion check failed: {exc}"})
            return
        self._send_json(200, result)

    def _handle_import_upload(self) -> None:
        content_type = self.headers.get("Content-Type", "")
        if not content_type.startswith("multipart/form-data"):
            self._send_json(400, {"error": "expected multipart/form-data"})
            return

        length = int(self.headers.get("Content-Length", 0))
        if length <= 0 or length > MAX_IMPORT_BODY_BYTES:
            self._send_json(
                400, {"error": f"body must be 1..{MAX_IMPORT_BODY_BYTES} bytes"}
            )
            return

        body = self.rfile.read(length)
        uploaded = _parse_multipart_files(content_type, body)
        uploaded = [
            (name, data)
            for name, data in uploaded
            if Path(name).suffix.lower() in AUDIO_EXTENSIONS
        ]
        if not uploaded:
            self._send_json(
                400,
                {"error": "no audio file found in upload (fields must set a filename)"},
            )
            return

        job_id = uuid.uuid4().hex
        job_dir = _imports_dir() / job_id
        job_dir.mkdir(parents=True, exist_ok=True)

        files = []
        for i, (original_name, data) in enumerate(uploaded):
            # Prefixe par l'index : deux fichiers uploades avec le meme nom
            # (ex: "Track 1.mp3" issus de deux dossiers locaux differents)
            # ne doivent pas s'ecraser l'un l'autre dans job_dir.
            safe_name = (
                f"{i:03d}_{_sanitize_path_component(Path(original_name).stem)}"
                f"{Path(original_name).suffix.lower()}"
            )
            saved_path = job_dir / safe_name
            saved_path.write_bytes(data)
            files.append(
                {
                    "original_filename": original_name,
                    "saved_path": str(saved_path),
                    "artist": None,
                    "title": None,
                    "song_id": None,
                    "matched": False,
                }
            )

        with _import_jobs_lock:
            _import_jobs[job_id] = {
                "job_id": job_id,
                "status": "queued",
                "created_at": time.time(),
                "started_at": None,
                "finished_at": None,
                "files": files,
                "navidrome_scan_triggered": False,
                "navidrome_scan_message": None,
            }
            if len(_import_jobs) > JOB_HISTORY_LIMIT:
                oldest = min(_import_jobs.values(), key=lambda j: j["created_at"])
                if oldest["status"] in ("done", "failed"):
                    del _import_jobs[oldest["job_id"]]

        threading.Thread(target=_run_import_job, args=(job_id,), daemon=True).start()
        self._send_json(
            202, {"job_id": job_id, "status": "queued", "file_count": len(files)}
        )

    def _handle_run_tag_scan(self) -> None:
        job_id = uuid.uuid4().hex
        with _tag_jobs_lock:
            _tag_jobs[job_id] = {
                "job_id": job_id,
                "status": "queued",
                "stage": "queued",
                "summary": None,
                "error": None,
                "created_at": time.time(),
                "started_at": None,
                "finished_at": None,
            }
            if len(_tag_jobs) > JOB_HISTORY_LIMIT:
                oldest = min(_tag_jobs.values(), key=lambda j: j["created_at"])
                if oldest["status"] in ("done", "failed"):
                    del _tag_jobs[oldest["job_id"]]
        threading.Thread(target=_run_tag_scan_job, args=(job_id,), daemon=True).start()
        self._send_json(202, {"job_id": job_id, "status": "queued"})

    def do_POST(self):
        if self.path == "/maintenance/run-deletion-check":
            if not self._require_admin():
                return
            self._handle_run_deletion_check()
            return

        if self.path == "/maintenance/run-tag-scan":
            if not self._require_admin():
                return
            self._handle_run_tag_scan()
            return

        if self.path.startswith("/admin/"):
            self._handle_admin("POST", self.path.split("?", 1)[0])
            return

        if self.path.startswith("/polls/") and self.path.endswith("/answer"):
            self._handle_poll_answer(
                self.path.removeprefix("/polls/").removesuffix("/answer")
            )
            return

        if self.path == "/plays":
            self._handle_plays()
            return

        if self.path == "/imports":
            if self._identify() is None:
                return
            self._handle_import_upload()
            return

        if self.path.startswith("/invite/"):
            self._handle_invite_accept(self.path.removeprefix("/invite/"))
            return

        if self.path == "/batches":
            self._handle_create_batch()
            return

        if self.path in ("/invitations", "/password-resets"):
            self._handle_create_invitation()
            return

        if self.path != "/downloads":
            self._send_json(404, {"error": "not found"})
            return
        identity = self._identify()
        if identity is None:
            return
        owner = identity.username or "ancienne-cle"
        if _active_jobs_of(owner) >= _max_active_jobs_per_user():
            self._send_json(429, {"error": "trop de telechargements en attente"})
            return

        length = int(self.headers.get("Content-Length", 0))
        if length <= 0 or length > MAX_BODY_BYTES:
            self._send_json(400, {"error": f"body must be 1..{MAX_BODY_BYTES} bytes"})
            return

        try:
            payload = json.loads(self.rfile.read(length))
        except json.JSONDecodeError:
            self._send_json(400, {"error": "invalid JSON body"})
            return

        artist = (payload.get("artist") or "").strip()
        title = (payload.get("title") or "").strip()
        album = (payload.get("album") or "").strip() or None
        if not artist or not title:
            self._send_json(400, {"error": "'artist' and 'title' are required"})
            return
        url = None
        raw_url = (payload.get("url") or "").strip()
        if raw_url:
            url = _valid_media_url(raw_url)
            if url is None:
                self._send_json(
                    400,
                    {"error": "'url' must be an http(s) YouTube or SoundCloud link"},
                )
                return

        _record_quietly(stats.record_download_request, owner)
        job_id = _register_job(artist, title, album, url, owner)
        threading.Thread(
            target=_run_job_and_record,
            args=(job_id, artist, title, album, url),
            daemon=True,
        ).start()
        self._send_json(202, {"job_id": job_id, "status": "queued"})

    def log_message(self, format, *args):
        # Un code d'invitation encore valable ne doit pas trainer dans les logs.
        line = re.sub(r"/invite/[^/\s]+", "/invite/***", format % args)
        sys.stderr.write(f"{self.address_string()} - {line}\n")


def main():
    global _download_semaphore

    port = int(os.environ.get("PORT", "8090"))

    _download_semaphore = threading.Semaphore(
        int(os.environ.get("MAX_CONCURRENT_DOWNLOADS", "2"))
    )
    _music_dir()

    if not os.environ.get("NAVIDROME_URL"):
        print(
            "AVERTISSEMENT: NAVIDROME_URL non configure -- les morceaux seront "
            "telecharges mais Navidrome ne sera pas relance automatiquement "
            "(attendra son scan periodique).",
            file=sys.stderr,
        )

    if os.environ.get("DELETION_ENABLED", "").lower() == "true":
        if not deletion._navidrome_creds_configured():
            print(
                "AVERTISSEMENT: DELETION_ENABLED=true mais NAVIDROME_URL/USER/"
                "PASSWORD manquant(s) -- la suppression automatique ne se "
                "declenchera jamais tant que ce n'est pas configure.",
                file=sys.stderr,
            )
        else:
            print(
                f"Suppression automatique activee : corbeille apres "
                f"{_deletion_trash_after_days()}j d'inactivite, purge apres "
                f"{_deletion_purge_after_days()}j de plus, verifie toutes les "
                f"{os.environ.get('DELETION_CHECK_INTERVAL_HOURS', '24')}h."
            )
        threading.Thread(target=_deletion_scheduler_loop, daemon=True).start()
    else:
        print(
            "Suppression automatique desactivee (DELETION_ENABLED != true). "
            "Utilise GET /maintenance/deletion-candidates pour previsualiser "
            "la regle sans rien supprimer."
        )

    threading.Thread(
        target=batches.run_forever, args=(_download_for_batch,), daemon=True
    ).start()

    server = ThreadingHTTPServer(("0.0.0.0", port), Handler)
    print(f"Vinland download worker listening on :{port}, library at {_music_dir()}")
    server.serve_forever()


if __name__ == "__main__":
    main()
