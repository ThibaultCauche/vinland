"""Sondages : une reponse par compte, et seul un admin lit les reponses."""

from __future__ import annotations

import polls
import pytest
from test_admin import ALICE, BOB, call  # noqa: F401 - fixture


def _create(call, **changes) -> str:  # noqa: F811
    poll = {"question": "Quel genre ?", "options": ["Rock", "Rap"], **changes}
    status, body = call("POST", "/admin/polls", poll)
    assert status == 200, body
    return body["id"]


def test_repondre_une_seule_fois(call):  # noqa: F811
    poll = _create(call)
    [seen] = call("GET", "/polls", headers=BOB)[1]["polls"]
    assert seen == {
        "id": poll,
        "question": "Quel genre ?",
        "options": ["Rock", "Rap"],
        "multiple": False,
        "allow_text": False,
    }
    path = f"/polls/{poll}/answer"
    assert call("POST", path, {"choices": [1]}, BOB)[0] == 200
    assert call("POST", path, {"choices": [0]}, BOB)[0] == 409
    assert call("GET", "/polls", headers=BOB)[1] == {"polls": []}
    # Un autre compte peut encore repondre.
    assert len(call("GET", "/polls", headers=ALICE)[1]["polls"]) == 1
    [result] = call("GET", "/admin/polls")[1]["polls"]
    assert result["answers"] == [{"username": "bob", "choices": [1], "text": ""}]


def test_reponse_ecrite(call):  # noqa: F811
    poll = _create(call, options=[])
    [seen] = call("GET", "/polls", headers=BOB)[1]["polls"]
    assert seen["allow_text"] is True
    path = f"/polls/{poll}/answer"
    assert call("POST", path, {"text": "   "}, BOB)[0] == 400
    assert call("POST", path, {"text": " Plus de jazz "}, BOB)[0] == 200
    [result] = call("GET", "/admin/polls")[1]["polls"]
    assert result["answers"][0]["text"] == "Plus de jazz"


def test_plusieurs_choix_et_un_texte(call):  # noqa: F811
    poll = _create(call, multiple=True, allow_text=True)
    body = {"choices": [1, 0], "text": "et du jazz"}
    assert call("POST", f"/polls/{poll}/answer", body, BOB)[0] == 200


@pytest.mark.parametrize(
    "body",
    [
        {},
        {"choices": [2]},
        {"choices": [-1]},
        {"choices": ["0"]},
        {"choices": [True]},
        {"choices": [0, 1]},
        {"choices": [0], "text": "non prevu"},
        {"choices": 0},
    ],
)
def test_reponse_invalide(call, body):  # noqa: F811
    poll = _create(call)
    assert call("POST", f"/polls/{poll}/answer", body, BOB)[0] == 400
    assert len(polls.pending("bob")) == 1


@pytest.mark.parametrize(
    "changes",
    [
        {"question": " "},
        {"question": "x" * 201},
        {"options": ["Seule"]},
        {"options": ["Rock", "rock"]},
        {"options": [str(i) for i in range(11)]},
        {"options": ["x" * 101, "y"]},
        {"options": "Rock"},
    ],
)
def test_sondage_invalide(call, changes):  # noqa: F811
    poll = {"question": "?", "options": ["a", "b"], **changes}
    assert call("POST", "/admin/polls", poll)[0] == 400


def test_termine_puis_supprime(call):  # noqa: F811
    poll = _create(call)
    call("POST", f"/polls/{poll}/answer", {"choices": [0]}, ALICE)
    assert call("POST", f"/admin/polls/{poll}/close", {})[0] == 200
    assert call("GET", "/polls", headers=BOB)[1] == {"polls": []}
    assert call("POST", f"/polls/{poll}/answer", {"choices": [0]}, BOB)[0] == 404
    [result] = call("GET", "/admin/polls")[1]["polls"]
    assert result["closed"] is True
    assert len(result["answers"]) == 1
    assert call("DELETE", f"/admin/polls/{poll}")[0] == 200
    assert call("DELETE", f"/admin/polls/{poll}")[0] == 404
    assert call("GET", "/admin/polls")[1] == {"polls": []}


def test_reserve_aux_admins_et_aux_comptes(call):  # noqa: F811
    poll = _create(call)
    for method, path, body in (
        ("GET", "/admin/polls", None),
        ("POST", "/admin/polls", {}),
        ("POST", f"/admin/polls/{poll}/close", {}),
        ("DELETE", f"/admin/polls/{poll}", None),
    ):
        assert call(method, path, body, BOB)[0] == 403
    old_key = {"X-Api-Key": "test"}
    assert call("GET", "/polls", headers={})[0] == 401
    assert call("GET", "/polls", headers=old_key)[0] == 403
    answer = f"/polls/{poll}/answer"
    assert call("POST", answer, {"choices": [0]}, old_key)[0] == 403


def test_supprimer_un_compte_efface_ses_reponses(call):  # noqa: F811
    poll = _create(call)
    call("POST", f"/polls/{poll}/answer", {"choices": [0]}, BOB)
    assert call("DELETE", "/admin/users/u2")[0] == 200
    assert call("GET", "/admin/polls")[1]["polls"][0]["answers"] == []
