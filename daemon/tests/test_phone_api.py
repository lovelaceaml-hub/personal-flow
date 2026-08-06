"""The Phase 2 HTTP surface: pairing, snippets, quick-learn, and the phone page.

Same stub-consumer harness as test_api.py — no MLX, no audio. What is being pinned here is
the door: who may mint a token, who may spend one, and what a phone can reach with it.

The "forwarded" headers in these tests are what `tailscale serve` puts on every request it
proxies, so a request carrying X-Forwarded-For is exactly what a phone looks like.
"""

from __future__ import annotations

import uuid

import pytest
from fastapi.testclient import TestClient
from test_api import WAV, StubConsumer

from app.api import create_app

PHONE = {"X-Forwarded-For": "100.100.51.66"}


@pytest.fixture
def api(tmp_path):
    app = create_app(data_dir=tmp_path / "data", start_consumer=False)
    stubs: list[StubConsumer] = []

    def start(**kwargs) -> StubConsumer:
        stub = StubConsumer(app.state.queue, app.state.history, app.state.db, **kwargs)
        stub.start()
        stubs.append(stub)
        return stub

    with TestClient(app) as client:
        client.start_stub = start  # type: ignore[attr-defined]
        client.app_state = app.state  # type: ignore[attr-defined]
        yield client
    for stub in stubs:
        stub.stop_flag.set()


def pair_a_phone(api, name="Anthony's iPhone") -> dict:
    """Do the real thing: issue on the Mac, claim from the phone."""
    code = api.post("/api/pairing/code").json()["code"]["code"]
    claimed = api.post("/api/pairing/claim", json={"code": code, "device_name": name}, headers=PHONE)
    assert claimed.status_code == 200
    return claimed.json()


def phone_headers(token: str) -> dict:
    return {**PHONE, "X-Device-Token": token}


# -- pairing is a Mac-side act ----------------------------------------------

def test_a_phone_cannot_mint_itself_a_second_token(api):
    token = pair_a_phone(api)["token"]
    response = api.post("/api/pairing/code", headers=phone_headers(token))
    assert response.status_code == 401
    assert response.json()["error"]["code"] == "unauthorized"


def test_a_phone_cannot_list_or_revoke_devices_even_when_paired(api):
    token = pair_a_phone(api)["token"]
    headers = phone_headers(token)
    assert api.get("/api/pairing", headers=headers).status_code == 401
    assert api.delete("/api/devices/1", headers=headers).status_code == 401
    # ...and the device is still there, because the refusal happened before any work.
    assert len(api.get("/api/pairing").json()["devices"]) == 1


def test_the_mac_sees_the_code_the_devices_and_the_serve_state(api):
    state = api.post("/api/pairing/code").json()
    assert state["code"]["code"].isdigit()
    assert set(state) == {"code", "devices", "serve"}
    assert set(state["serve"]) == {"serving", "url", "port", "message"}
    assert state["serve"]["port"] == 8444


def test_cancelling_the_code_leaves_no_way_in(api):
    api.post("/api/pairing/code")
    assert api.delete("/api/pairing/code").json()["code"] is None
    response = api.post("/api/pairing/claim", json={"code": "123456"}, headers=PHONE)
    assert response.status_code == 401
    assert response.json()["error"]["code"] == "pairing_expired"


def test_the_pairing_response_never_contains_a_token(api):
    pair_a_phone(api)
    body = api.get("/api/pairing").text
    assert "token" not in body.lower()


# -- what a paired phone can do ---------------------------------------------

def test_a_paired_phone_can_dictate_and_read_its_own_history(api):
    api.start_stub()
    headers = phone_headers(pair_a_phone(api)["token"])

    response = api.post(
        "/api/dictate",
        files={"audio": ("a.m4a", WAV, "audio/mp4")},
        data={"request_id": str(uuid.uuid4()), "source": "web", "polish_deadline_ms": "0"},
        headers=headers,
    )
    assert response.status_code == 200
    assert response.json()["polished"] is True
    assert api.get("/api/history?limit=5", headers=headers).json()["items"]


def test_a_revoked_phone_stops_working_immediately(api):
    claimed = pair_a_phone(api)
    headers = phone_headers(claimed["token"])
    assert api.get("/api/history", headers=headers).status_code == 200

    device_id = api.get("/api/pairing").json()["devices"][0]["id"]
    assert api.delete(f"/api/devices/{device_id}").status_code == 200
    assert api.get("/api/history", headers=headers).status_code == 401


def test_using_the_phone_records_a_last_seen_time(api):
    headers = phone_headers(pair_a_phone(api)["token"])
    assert api.get("/api/pairing").json()["devices"][0]["last_seen"] is None
    api.get("/api/history", headers=headers)
    assert api.get("/api/pairing").json()["devices"][0]["last_seen"] is not None


def test_health_stays_shut_to_an_unpaired_phone(api):
    assert api.get("/api/health", headers=PHONE).status_code == 401
    assert api.get("/api/health").status_code == 200


def test_the_phone_page_itself_loads_without_a_token(api):
    """It has to: an unpaired phone needs this page in order to type the code."""
    response = api.get("/phone", headers=PHONE)
    assert response.status_code == 200
    assert "Personal Flow" in response.text
    # And it must not ship any of his data with it.
    assert "X-Device-Token" not in response.text


# -- quick-learn ------------------------------------------------------------

def test_quick_learn_saves_a_correction_and_the_next_dictation_uses_it(api):
    stub = api.start_stub(raw_text="we talked about anse hong today at length")
    first = api.post(
        "/api/dictate",
        files={"audio": ("a.wav", WAV, "audio/wav")},
        data={"request_id": str(uuid.uuid4()), "source": "mac", "polish": "off"},
    ).json()
    assert "anse hong" in first["text"]

    learned = api.post("/api/vocabulary/quick-learn", json={
        "history_id": first["history_id"], "wrong": "anse hong", "correct": "Ahnsahnghong",
    })
    assert learned.status_code == 200

    stub.raw_text = "we talked about anse hong today at length"
    second = api.post(
        "/api/dictate",
        files={"audio": ("b.wav", WAV + b"2", "audio/wav")},
        data={"request_id": str(uuid.uuid4()), "source": "mac", "polish": "off"},
    ).json()
    assert "Ahnsahnghong" in second["text"]


def test_quick_learn_uses_the_dictations_own_profile_not_the_default(api):
    """The church/work boundary: a correction learned in one profile stays there."""
    api.start_stub()
    api.put("/api/settings", json={"profile_default": "church"})
    body = api.post(
        "/api/dictate",
        files={"audio": ("a.wav", WAV, "audio/wav")},
        data={"request_id": str(uuid.uuid4()), "source": "mac", "polish": "off"},
    ).json()
    learned = api.post("/api/vocabulary/quick-learn", json={
        "history_id": body["history_id"], "wrong": "anse hong", "correct": "Ahnsahnghong",
    }).json()
    assert learned["profile_id"] == "church"


def test_quick_learn_refuses_nonsense(api):
    api.start_stub()
    body = api.post(
        "/api/dictate",
        files={"audio": ("a.wav", WAV, "audio/wav")},
        data={"request_id": str(uuid.uuid4()), "source": "mac"},
    ).json()
    hid = body["history_id"]
    assert api.post("/api/vocabulary/quick-learn",
                    json={"history_id": hid, "wrong": "", "correct": "x"}).status_code == 400
    assert api.post("/api/vocabulary/quick-learn",
                    json={"history_id": hid, "wrong": "same", "correct": "SAME"}).status_code == 400
    assert api.post("/api/vocabulary/quick-learn",
                    json={"history_id": 9999, "wrong": "a", "correct": "b"}).status_code == 404


def test_quick_learn_works_from_the_phone(api):
    api.start_stub()
    headers = phone_headers(pair_a_phone(api)["token"])
    body = api.post(
        "/api/dictate",
        files={"audio": ("a.m4a", WAV, "audio/mp4")},
        data={"request_id": str(uuid.uuid4()), "source": "web"},
        headers=headers,
    ).json()
    assert api.post("/api/vocabulary/quick-learn", headers=headers, json={
        "history_id": body["history_id"], "wrong": "anse hong", "correct": "Ahnsahnghong",
    }).status_code == 200


# -- snippets ---------------------------------------------------------------

def test_snippet_crud(api):
    api.post("/api/snippets", json={"trigger_phrase": "insert my email",
                                    "expansion": "alovelace144@gmail.com"})
    items = api.get("/api/snippets").json()["items"]
    assert items[0]["trigger_phrase"] == "insert my email"
    assert items[0]["enabled"] == 1

    # Saving the same trigger updates it rather than creating a duplicate.
    api.post("/api/snippets", json={"trigger_phrase": "insert my email",
                                    "expansion": "new@example.com", "enabled": False})
    items = api.get("/api/snippets").json()["items"]
    assert len(items) == 1 and items[0]["expansion"] == "new@example.com"
    assert items[0]["enabled"] == 0

    assert api.delete(f"/api/snippets/{items[0]['id']}").status_code == 200
    assert api.get("/api/snippets").json()["items"] == []


def test_a_snippet_needs_both_halves(api):
    assert api.post("/api/snippets", json={"trigger_phrase": "x", "expansion": " "}).status_code == 400
    assert api.post("/api/snippets", json={"trigger_phrase": "", "expansion": "y"}).status_code == 400


def test_a_snippet_expands_on_the_raw_path(api):
    api.start_stub(raw_text="Please write insert my email at the bottom of the page")
    api.post("/api/snippets", json={"trigger_phrase": "insert my email",
                                    "expansion": "alovelace144@gmail.com"})
    body = api.post(
        "/api/dictate",
        files={"audio": ("a.wav", WAV, "audio/wav")},
        data={"request_id": str(uuid.uuid4()), "source": "mac", "polish": "off"},
    ).json()
    assert "alovelace144@gmail.com" in body["text"]


def test_a_snippet_expands_on_the_polished_path_and_the_model_never_sees_it(api):
    """The saved text must not pass through the model. The echo stub proves it: whatever
    the polish stage received is what comes back, and the expansion is not in it."""
    stub = api.start_stub(raw_text="Please write insert my email at the bottom of the page",
                          polish_echoes=True)
    api.post("/api/snippets", json={"trigger_phrase": "insert my email",
                                    "expansion": "alovelace144@gmail.com"})
    body = api.post(
        "/api/dictate",
        files={"audio": ("a.wav", WAV, "audio/wav")},
        data={"request_id": str(uuid.uuid4()), "source": "mac", "polish_deadline_ms": "0"},
    ).json()
    assert body["polished"] is True
    assert "alovelace144@gmail.com" in body["text"]
    assert stub.seen_polish_input is not None
    assert "alovelace144@gmail.com" not in stub.seen_polish_input
    assert "insert my email" in stub.seen_polish_input


def test_a_disabled_snippet_does_not_expand(api):
    api.start_stub(raw_text="Please write insert my email at the bottom of the page")
    api.post("/api/snippets", json={"trigger_phrase": "insert my email",
                                    "expansion": "alovelace144@gmail.com", "enabled": False})
    body = api.post(
        "/api/dictate",
        files={"audio": ("a.wav", WAV, "audio/wav")},
        data={"request_id": str(uuid.uuid4()), "source": "mac", "polish": "off"},
    ).json()
    assert "alovelace144@gmail.com" not in body["text"]
    assert "insert my email" in body["text"]


def test_snippets_are_reachable_from_the_phone(api):
    headers = phone_headers(pair_a_phone(api)["token"])
    assert api.get("/api/snippets", headers=headers).status_code == 200


# -- what an unauthenticated tailnet request can actually reach --------------

def test_the_only_things_reachable_without_a_token_are_the_page_and_its_assets(api):
    """Pinned because CONTRACTS.md names this set. Anything new that answers 200 here is
    either a hole or a documentation change — never a silent third thing."""
    open_paths = ["/phone", "/static/phone.js", "/static/phone.css", "/static/manifest.json"]
    for path in open_paths:
        assert api.get(path, headers=PHONE).status_code == 200, path

    gated = ["/api/health", "/api/history", "/api/settings", "/api/snippets",
             "/api/vocabulary", "/api/pairing", "/api/history/last"]
    for path in gated:
        assert api.get(path, headers=PHONE).status_code == 401, path


def test_a_phone_that_opens_the_bare_address_is_sent_to_its_own_page(api):
    """It cannot send a token on a page navigation, so `/` cannot be gated — but a wall of
    401s with no signpost is a dead end."""
    response = api.get("/", headers=PHONE, follow_redirects=False)
    assert response.status_code == 302
    assert response.headers["location"] == "/phone"
    # On the Mac itself it is still the settings app.
    assert "Personal Flow" in api.get("/").text
