"""Device pairing: short-lived code in, long-lived token out (Phase 2).

A pairing code is the only thing in this product that hands out authority, so its rules
are pinned here rather than left to the endpoint:

- one outstanding code at a time, minutes-long life, single use;
- the code row is DELETED on claim or expiry — a live code never lingers;
- failed claims are throttled, because six digits is only a million guesses;
- the token is returned exactly once and only its SHA-256 is stored.

Every function takes `now`, so none of this is tested by sleeping.
"""

from __future__ import annotations

import hashlib

import pytest

from app.errors import PFError
from app.pairing import CODE_TTL_SECONDS, FAILED_CLAIM_WINDOW_S, MAX_FAILED_CLAIMS, Pairing

T0 = 1_000_000.0


@pytest.fixture
def pairing(db):
    return Pairing(db)


# -- issuing ----------------------------------------------------------------

def test_a_code_is_six_digits_and_expires_within_minutes(pairing):
    issued = pairing.issue(now=T0)
    assert issued["code"].isdigit() and len(issued["code"]) == 6
    assert issued["expires_at"] == T0 + CODE_TTL_SECONDS


def test_issuing_again_replaces_the_previous_code(pairing):
    first = pairing.issue(now=T0)
    second = pairing.issue(now=T0 + 1)
    assert pairing.active(now=T0 + 1)["code"] == second["code"]
    with pytest.raises(PFError) as caught:
        pairing.claim(first["code"], "iPhone", now=T0 + 2)
    assert caught.value.code == "unauthorized"


def test_an_expired_code_is_gone_not_merely_stale(pairing):
    pairing.issue(now=T0)
    assert pairing.active(now=T0 + CODE_TTL_SECONDS + 1) is None
    assert pairing.db.conn.execute("SELECT COUNT(*) AS n FROM pairings").fetchone()["n"] == 0


def test_cancel_removes_the_code(pairing):
    pairing.issue(now=T0)
    pairing.cancel()
    assert pairing.active(now=T0) is None


# -- claiming ---------------------------------------------------------------

def test_claiming_returns_a_token_and_stores_only_its_hash(pairing):
    code = pairing.issue(now=T0)["code"]
    claimed = pairing.claim(code, "Anthony's iPhone", now=T0 + 5)

    assert len(claimed["token"]) >= 32
    row = pairing.db.conn.execute("SELECT * FROM devices WHERE id = ?", (claimed["device_id"],)).fetchone()
    assert row["token_hash"] == hashlib.sha256(claimed["token"].encode()).hexdigest()
    assert claimed["token"] not in str(dict(row))
    assert row["name"] == "Anthony's iPhone"


def test_a_code_can_only_be_claimed_once(pairing):
    code = pairing.issue(now=T0)["code"]
    pairing.claim(code, "iPhone", now=T0 + 1)
    with pytest.raises(PFError) as caught:
        pairing.claim(code, "iPad", now=T0 + 2)
    assert caught.value.code == "pairing_expired"
    assert len(pairing.devices()) == 1


def test_an_expired_code_cannot_be_claimed(pairing):
    code = pairing.issue(now=T0)["code"]
    with pytest.raises(PFError) as caught:
        pairing.claim(code, "iPhone", now=T0 + CODE_TTL_SECONDS + 1)
    assert caught.value.code == "pairing_expired"
    assert pairing.devices() == []


def test_a_wrong_code_is_rejected_without_revealing_the_right_one(pairing):
    issued = pairing.issue(now=T0)
    wrong = "000000" if issued["code"] != "000000" else "111111"
    with pytest.raises(PFError) as caught:
        pairing.claim(wrong, "iPhone", now=T0 + 1)
    assert caught.value.code == "unauthorized"
    assert issued["code"] not in (caught.value.message or "")
    # The real code survives a wrong guess — a typo must not cost him the pairing.
    assert pairing.active(now=T0 + 1)["code"] == issued["code"]


def test_repeated_wrong_guesses_are_throttled(pairing):
    pairing.issue(now=T0)
    for attempt in range(MAX_FAILED_CLAIMS):
        with pytest.raises(PFError):
            pairing.claim("000000", "attacker", now=T0 + attempt)
    # Even the CORRECT code is refused once the throttle trips: the limit is on the
    # endpoint, not on knowing the answer.
    real = pairing.active(now=T0)["code"]
    with pytest.raises(PFError) as caught:
        pairing.claim(real, "attacker", now=T0 + MAX_FAILED_CLAIMS)
    assert caught.value.code == "unauthorized"
    assert "wait" in (caught.value.message or "").lower()


def test_the_throttle_clears_once_the_window_passes(pairing):
    code = pairing.issue(now=T0)["code"]
    for attempt in range(MAX_FAILED_CLAIMS):
        with pytest.raises(PFError):
            pairing.claim("000000", "attacker", now=T0 + attempt)
    later = T0 + FAILED_CLAIM_WINDOW_S + 1
    assert pairing.claim(code, "iPhone", now=later)["token"]


def test_a_blank_device_name_gets_an_honest_default(pairing):
    code = pairing.issue(now=T0)["code"]
    assert pairing.claim(code, "   ", now=T0 + 1)["device_name"] == "Phone"


def test_a_silly_device_name_is_trimmed_not_rejected(pairing):
    code = pairing.issue(now=T0)["code"]
    name = pairing.claim(code, "x" * 500 + "\n ", now=T0 + 1)["device_name"]
    assert len(name) <= 40 and "\n" not in name and " " not in name


# -- devices ----------------------------------------------------------------

def test_listing_devices_never_exposes_a_token_or_its_hash(pairing):
    code = pairing.issue(now=T0)["code"]
    pairing.claim(code, "iPhone", now=T0 + 1)
    listed = pairing.devices()
    assert listed[0]["name"] == "iPhone"
    assert not any("token" in key for key in listed[0])


def test_revoking_a_device_makes_its_token_stop_working(pairing):
    code = pairing.issue(now=T0)["code"]
    claimed = pairing.claim(code, "iPhone", now=T0 + 1)
    assert pairing.device_for_token(claimed["token"]) is not None
    assert pairing.revoke(claimed["device_id"]) is True
    assert pairing.device_for_token(claimed["token"]) is None
    assert pairing.revoke(claimed["device_id"]) is False


def test_an_unknown_token_matches_nothing(pairing):
    assert pairing.device_for_token("not-a-real-token") is None
    assert pairing.device_for_token("") is None
