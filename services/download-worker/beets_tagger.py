"""Harmonisation des tags via beets (MusicBrainz) pour le download-worker.

Contexte (discussion avec l'utilisateur) : la bibliotheque vient de sources
tres variees (rips Spotify, YouTube->mp3, FLAC, spotdl, imports manuels) et
leurs tags ne sont pas tous coherents, ce qui fait parfois regrouper des
titres dans de faux albums cote Navidrome. Le probleme n'est pas la qualite
audio (on ne retelecharge rien) : beets scanne les fichiers existants, les
matche contre MusicBrainz, et reecrit des tags coherents.

Mode NON-DESTRUCTIF (import.move=no, import.copy=no dans le config genere) :
les fichiers restent a leur emplacement et sous leur nom actuels, seuls
leurs tags sont reecrits -- pas de reorganisation de dossiers dans cette
version (qui serait un chantier a part, plus risque). quiet_fallback=skip
(comportement par defaut de beets, explicite ici) : un morceau sans match
MusicBrainz suffisamment confiant est laisse tel quel plutot que de forcer
un mauvais matching.

Comportement verifie manuellement avec beets 2.14 avant integration (pas de
NAS/reseau reel disponible depuis cet environnement) : `beet import -q`
imprime "Skipping." sur stdout pour chaque dossier sans match retenu, et
avec `import.log: <fichier>`, chaque dossier saute est aussi consigne comme
une ligne "skip <chemin>" dans ce fichier -- utilise ici pour compter les
sauts de facon fiable plutot que de parser du texte d'UI localise/colore.

IMPORTANT : tous les chemins ecrits dans le config beets doivent etre
absolus (chemins relatifs resolus par beets par rapport a SON PROPRE
dossier de config, pas au cwd du process -- verifie empiriquement).
"""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

_CONFIG_TEMPLATE = """\
directory: {directory}
library: {library_db}
ui:
    color: no
import:
    move: no
    copy: no
    write: yes
    quiet: yes
    quiet_fallback: skip
    log: {log_file}
"""

_ALBUM_HEADER_RE = re.compile(r"^.+\(\d+ items?\)\s*$", re.MULTILINE)
_IMPORT_TIMEOUT_SECONDS = 6 * 3600  # un scan complet peut prendre longtemps


def _state_paths(state_dir: Path) -> tuple[Path, Path, Path]:
    state_dir.mkdir(parents=True, exist_ok=True)
    return (
        state_dir / "beets_config.yaml",
        state_dir / "beets_library.db",
        state_dir / "beets_import.log",
    )


def _run_beet_import(
    target: Path, music_root: Path, state_dir: Path, extra_args: list[str] | None = None
) -> dict:
    config_path, library_db, log_file = _state_paths(state_dir)
    # log_file est vide/tronque a chaque appel : on ne veut compter que les
    # sauts DE CET appel, pas l'historique cumule des appels precedents.
    if log_file.exists():
        log_file.unlink()
    config_path.write_text(
        _CONFIG_TEMPLATE.format(
            directory=music_root.resolve(),
            library_db=library_db.resolve(),
            log_file=log_file.resolve(),
        ),
        encoding="utf-8",
    )
    cmd = [
        sys.executable,
        "-m",
        "beets",
        "--config",
        str(config_path.resolve()),
        "import",
        "-q",
        *(extra_args or []),
        str(target.resolve()),
    ]
    try:
        result = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            timeout=_IMPORT_TIMEOUT_SECONDS,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return {"ok": False, "summary": "delai depasse", "output": ""}

    output = result.stdout + result.stderr
    processed = len(_ALBUM_HEADER_RE.findall(output))
    skipped_paths = []
    if log_file.exists():
        for line in log_file.read_text(encoding="utf-8").splitlines():
            if line.startswith("skip "):
                skipped_paths.append(line[len("skip ") :].strip())
    skipped = len(skipped_paths)
    tagged = max(0, processed - skipped)
    summary = (
        f"{tagged} dossier(s) retague(s), {skipped} ignore(s) "
        f"(pas de correspondance MusicBrainz suffisamment fiable)."
        if processed
        else "Aucun nouveau dossier a traiter."
    )
    return {
        "ok": result.returncode == 0,
        "summary": summary,
        "tagged": tagged,
        "skipped": skipped,
        "output": output[-4000:],  # tronque : juste de quoi debugger un echec
    }


def retag_paths(files: list[str], music_root: Path, state_dir: Path) -> dict:
    """A appeler juste apres un telechargement/import reussi (voir
    server.py::_finish_job_success et _run_import_job) : scope reduit aux
    dossiers parents des fichiers tout juste ecrits, donc rapide (pas un
    balayage de toute la bibliotheque a chaque telechargement)."""
    if not files:
        return {"ok": True, "summary": "rien a retaguer"}
    parents = sorted({str(Path(f).parent) for f in files})
    results = [_run_beet_import(Path(p), music_root, state_dir) for p in parents]
    tagged = sum(r.get("tagged", 0) for r in results)
    skipped = sum(r.get("skipped", 0) for r in results)
    return {
        "ok": all(r["ok"] for r in results),
        "summary": f"{tagged} dossier(s) retague(s), {skipped} ignore(s).",
    }


def retag_library(music_root: Path, state_dir: Path) -> dict:
    """Scan complet de toute la bibliotheque -- pour le bouton 'Harmoniser
    la bibliotheque' des parametres, qui rattrape tout ce qui a ete importe
    avant la mise en place de beets (jamais passe par retag_paths).
    -i/--incremental : beets retient les dossiers deja vus (importes ou
    ignores) pour ne pas les re-analyser a chaque clic sur le bouton --
    seuls les dossiers nouveaux depuis le dernier scan sont traites."""
    return _run_beet_import(music_root, music_root, state_dir, extra_args=["-i"])
