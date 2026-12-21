"""Volume egalise : mesure EBU R128 et tags ReplayGain (loudness.py)."""

import shutil
import subprocess

import loudness
import pytest
from mutagen.id3 import ID3

EBUR128_SUMMARY = """
[Parsed_ebur128_0 @ 0x1] Summary:

  Integrated loudness:
    I:          -7.9 LUFS
    Threshold: -18.1 LUFS

  Loudness range:
    LRA:         4.2 LU

  True peak:
    Peak:        0.4 dBFS
"""


def test_lit_le_resume_ebur128():
    lufs, peak = loudness.parse_ebur128(EBUR128_SUMMARY)
    assert lufs == -7.9
    assert peak == pytest.approx(1.047, abs=0.001)


def test_un_titre_trop_fort_recoit_un_gain_negatif():
    assert loudness.gain_for(-7.9) == -10.1
    assert loudness.gain_for(-20.0) == 2.0


def test_silence_ou_sortie_illisible():
    assert loudness.parse_ebur128("rien") is None
    assert loudness.parse_ebur128("I: -70.0 LUFS") is None


def test_ecrit_les_tags_dun_mp3_sans_toucher_au_reste(tmp_path):
    path = tmp_path / "titre.mp3"
    path.write_bytes(b"\x00" * 64)
    assert not loudness.has_replaygain(path)

    assert loudness.write_replaygain(path, -10.1, 1.047)

    tags = ID3(path)
    gains = {f.desc: f.text[0] for f in tags.getall("TXXX")}
    assert gains["REPLAYGAIN_TRACK_GAIN"] == "-10.10 dB"
    assert gains["REPLAYGAIN_TRACK_PEAK"] == "1.047000"
    assert loudness.has_replaygain(path)
    # Deja fait : pas de nouvelle mesure.
    assert loudness.tag_file(path) == "skipped"


def test_les_fichiers_qui_ne_sont_pas_audio_sont_ignores(tmp_path):
    (tmp_path / "cover.jpg").write_bytes(b"x")
    assert loudness.tag_files([str(tmp_path / "cover.jpg")]) == {
        "tagged": 0,
        "skipped": 1,
        "failed": 0,
    }


@pytest.mark.skipif(shutil.which("ffmpeg") is None, reason="ffmpeg absent")
def test_mesure_un_vrai_fichier(tmp_path):
    path = tmp_path / "bip.flac"
    subprocess.run(
        [
            "ffmpeg",
            "-loglevel",
            "error",
            "-f",
            "lavfi",
            "-i",
            "sine=frequency=440:duration=3",
            "-af",
            "volume=0.9",
            str(path),
        ],
        check=True,
    )

    assert loudness.tag_tree(tmp_path)["tagged"] == 1
    assert loudness.has_replaygain(path)
    assert loudness.tag_tree(tmp_path)["skipped"] == 1
