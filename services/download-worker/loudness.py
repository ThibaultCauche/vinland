"""Volume egalise : mesure le volume percu de chaque titre (EBU R128, avec
ffmpeg) et l'ecrit dans les tags ReplayGain du fichier.

Navidrome lit ces tags et les donne a l'app (champ OpenSubsonic
`replayGain`) ; l'app baisse alors les titres trop forts (Parametres >
Lecture > Volume egalise). Sans tags, un titre telecharge plus fort que
les autres restait a plein volume (retour utilisateur).

- Apres chaque telechargement/import : voir server.py::_retag_quietly.
- Pour toute la bibliotheque, une fois (ou apres un import a la main) :
    docker exec vinland-download-worker python loudness.py /music
  Les fichiers qui ont deja des tags ReplayGain sont laisses tels quels
  (--force pour tout remesurer).

Reference ReplayGain 2.0 : -18 LUFS. Le gain ecrit est donc -18 - volume
mesure (un titre a -8 LUFS recoit -10 dB).
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

REFERENCE_LUFS = -18.0
AUDIO_EXTENSIONS = {".mp3", ".flac", ".m4a", ".ogg", ".opus"}
_FFMPEG_TIMEOUT_SECONDS = 600

_INTEGRATED_RE = re.compile(r"I:\s*(-?\d+(?:\.\d+)?)\s*LUFS")
_PEAK_RE = re.compile(r"Peak:\s*(-?(?:\d+(?:\.\d+)?|inf))\s*dBFS")


def parse_ebur128(output: str) -> tuple[float, float] | None:
    """(volume integre en LUFS, crete vraie lineaire) depuis la sortie du
    filtre ebur128 de ffmpeg. Le resume final est le dernier bloc : on
    prend donc les dernieres valeurs trouvees."""
    integrated = _INTEGRATED_RE.findall(output)
    peaks = _PEAK_RE.findall(output)
    if not integrated:
        return None
    lufs = float(integrated[-1])
    if lufs <= -70:  # silence : rien a mesurer
        return None
    peak_db = peaks[-1] if peaks else None
    if peak_db is None or peak_db in ("-inf", "inf"):
        peak = 1.0
    else:
        peak = 10 ** (float(peak_db) / 20)
    return lufs, peak


def gain_for(lufs: float) -> float:
    return round(REFERENCE_LUFS - lufs, 2)


def measure(path: Path) -> tuple[float, float] | None:
    cmd = [
        "ffmpeg",
        "-hide_banner",
        "-nostats",
        "-i",
        str(path),
        "-vn",
        "-filter_complex",
        "ebur128=peak=true",
        "-f",
        "null",
        "-",
    ]
    try:
        result = subprocess.run(
            cmd,
            capture_output=True,
            text=True,
            timeout=_FFMPEG_TIMEOUT_SECONDS,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired) as exc:
        print(f"LOUDNESS: mesure impossible {path}: {exc}", file=sys.stderr)
        return None
    return parse_ebur128(result.stderr)


def _format_gain(gain: float) -> str:
    return f"{gain:+.2f} dB"


def _format_peak(peak: float) -> str:
    return f"{peak:.6f}"


def has_replaygain(path: Path) -> bool:
    """Vrai si le fichier a deja un gain ReplayGain de titre."""
    ext = path.suffix.lower()
    try:
        if ext == ".mp3":
            from mutagen.id3 import ID3, ID3NoHeaderError

            try:
                tags = ID3(path)
            except ID3NoHeaderError:
                return False
            return any(
                f.desc.upper() == "REPLAYGAIN_TRACK_GAIN" for f in tags.getall("TXXX")
            )
        from mutagen import File as MutagenFile

        audio = MutagenFile(path)
        if audio is None or audio.tags is None:
            return False
        if ext == ".m4a":
            return any(
                k.upper().endswith(":REPLAYGAIN_TRACK_GAIN")
                for k in audio.tags.keys()  # noqa: SIM118
            )
        return any(k.upper() == "REPLAYGAIN_TRACK_GAIN" for k in audio.tags.keys())  # noqa: SIM118
    except Exception:  # noqa: BLE001
        return False


def write_replaygain(path: Path, gain: float, peak: float) -> bool:
    """Ecrit REPLAYGAIN_TRACK_GAIN / REPLAYGAIN_TRACK_PEAK dans le format
    de tags du fichier. Ne touche a rien d'autre."""
    ext = path.suffix.lower()
    gain_text = _format_gain(gain)
    peak_text = _format_peak(peak)
    try:
        if ext == ".mp3":
            from mutagen.id3 import ID3, TXXX, ID3NoHeaderError

            try:
                tags = ID3(path)
            except ID3NoHeaderError:
                tags = ID3()
            for desc, value in (
                ("REPLAYGAIN_TRACK_GAIN", gain_text),
                ("REPLAYGAIN_TRACK_PEAK", peak_text),
            ):
                tags.delall(f"TXXX:{desc}")
                tags.add(TXXX(encoding=3, desc=desc, text=[value]))
            tags.save(path)
            return True

        from mutagen import File as MutagenFile

        audio = MutagenFile(path)
        if audio is None:
            return False
        if audio.tags is None:
            audio.add_tags()
        if ext == ".m4a":
            from mutagen.mp4 import MP4FreeForm

            prefix = "----:com.apple.iTunes:"
            audio.tags[prefix + "REPLAYGAIN_TRACK_GAIN"] = [
                MP4FreeForm(gain_text.encode())
            ]
            audio.tags[prefix + "REPLAYGAIN_TRACK_PEAK"] = [
                MP4FreeForm(peak_text.encode())
            ]
        else:  # flac, ogg, opus : commentaires Vorbis
            audio.tags["REPLAYGAIN_TRACK_GAIN"] = [gain_text]
            audio.tags["REPLAYGAIN_TRACK_PEAK"] = [peak_text]
        audio.save()
        return True
    except Exception as exc:  # noqa: BLE001
        print(f"LOUDNESS: ecriture impossible {path}: {exc}", file=sys.stderr)
        return False


def tag_file(path: Path, force: bool = False) -> str:
    """'tagged', 'skipped' (deja fait / pas audio) ou 'failed'."""
    if path.suffix.lower() not in AUDIO_EXTENSIONS:
        return "skipped"
    if not force and has_replaygain(path):
        return "skipped"
    measured = measure(path)
    if measured is None:
        return "failed"
    lufs, peak = measured
    return "tagged" if write_replaygain(path, gain_for(lufs), peak) else "failed"


def tag_files(files: list[str], force: bool = False) -> dict:
    """Pour server.py, juste apres un telechargement. Ne leve jamais."""
    counts = {"tagged": 0, "skipped": 0, "failed": 0}
    for f in files:
        try:
            counts[tag_file(Path(f), force=force)] += 1
        except Exception as exc:  # noqa: BLE001
            print(f"LOUDNESS error {f}: {exc}", file=sys.stderr)
            counts["failed"] += 1
    return counts


def tag_tree(root: Path, force: bool = False) -> dict:
    counts = {"tagged": 0, "skipped": 0, "failed": 0}
    for path in sorted(root.rglob("*")):
        if not path.is_file() or path.suffix.lower() not in AUDIO_EXTENSIONS:
            continue
        if any(part.startswith(".") for part in path.relative_to(root).parts):
            continue
        status = tag_file(path, force=force)
        counts[status] += 1
        if status == "tagged" and counts["tagged"] % 50 == 0:
            print(f"... {counts['tagged']} titres mesures", flush=True)
    return counts


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("root", type=Path, help="dossier de musique (ex. /music)")
    parser.add_argument(
        "--force", action="store_true", help="remesurer meme les titres deja tagues"
    )
    args = parser.parse_args(argv)
    counts = tag_tree(args.root, force=args.force)
    print(
        f"Volume egalise : {counts['tagged']} titre(s) mesure(s), "
        f"{counts['skipped']} deja fait(s), {counts['failed']} en echec."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
