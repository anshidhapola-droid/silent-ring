import base64
import json

import pytest

import lambda_function as lf
from conftest import UNREGISTERED, add_device, device_ids, load_event, response_json

A = "00000000-0000-4000-8000-00000000000a"
B = "00000000-0000-4000-8000-00000000000b"
T0 = 1_790_936_103_120  # 2026-10-02T10:15:03.120Z


@pytest.fixture
def now(monkeypatch):
    current = {"ms": T0}
    monkeypatch.setattr(lf, "now_ms", lambda: current["ms"])
    return current


def test_ring_stores_and_pushes(context, google, now):
    add_device(A, "tok-a")
    add_device(B, "tok-b")
    resp = lf.ring_handler(load_event("ring"), context)

    assert resp["statusCode"] == 200
    body = response_json(resp)
    assert body["deduped"] is False
    assert (body["sent"], body["failed"]) == (2, 0)
    assert lf.ULID_PATTERN.match(body["ringId"])

    item = lf.get_ring(body["ringId"])
    assert item["status"] == "ringing"
    assert item["createdAt"] == "2026-10-02T10:15:03.120Z"
    assert item["source"] == "esp32-front-door"
    assert item["code"] == "10509090"
    assert item["wifiRssi"] == -61
    assert item["expiresAt"] == T0 // 1000 + 90 * 86_400

    assert google.sent_tokens() == ["tok-a", "tok-b"]
    assert google.fcm_requests[0]["message"]["data"] == {
        "type": "ring",
        "ringId": body["ringId"],
        "ts": "2026-10-02T10:15:03.120Z",
    }


def test_ring_with_no_phones(context, google, now):
    body = response_json(lf.ring_handler(load_event("ring"), context))
    assert (body["sent"], body["failed"]) == (0, 0)


def test_ring_within_10s_is_deduped(context, google, now):
    add_device(A, "tok-a")
    first = response_json(lf.ring_handler(load_event("ring"), context))
    now["ms"] = T0 + 9_999
    second = lf.ring_handler(load_event("ring"), context)

    assert second["statusCode"] == 200
    assert response_json(second) == {"deduped": True}
    assert len(google.fcm_requests) == 1
    items, _ = lf.list_rings(10)
    assert [i["ringId"] for i in items] == [first["ringId"]]


def test_ring_after_10s_is_new(context, google, now):
    first = response_json(lf.ring_handler(load_event("ring"), context))
    now["ms"] = T0 + 10_001
    second = response_json(lf.ring_handler(load_event("ring"), context))
    assert second["deduped"] is False
    assert second["ringId"] > first["ringId"]


def test_ring_prunes_dead_tokens(context, google, now):
    add_device(A, "tok-a")
    add_device(B, "tok-b")
    google.fcm_replies = {"tok-a": UNREGISTERED}
    body = response_json(lf.ring_handler(load_event("ring"), context))
    assert (body["sent"], body["failed"]) == (1, 0)
    assert device_ids() == [B]


@pytest.mark.parametrize("role", ["app", None, "admin"])
def test_ring_requires_device_role(context, google, role):
    resp = lf.ring_handler(load_event("ring", role=role), context)
    assert resp["statusCode"] == 403
    assert lf.list_rings(10)[0] == []


@pytest.mark.parametrize(
    "body",
    [
        {},
        {"deviceId": "esp32-front-door"},
        {"code": "10509090"},
        {"deviceId": "", "code": "10509090"},
        {"deviceId": "esp32-front-door", "code": 10509090},
        {"deviceId": "esp32-front-door", "code": "1", "wifiRssi": "-61"},
        {"deviceId": "x" * 65, "code": "1"},
    ],
)
def test_ring_bad_body(context, google, body):
    resp = lf.ring_handler(load_event("ring", body=body), context)
    assert resp["statusCode"] == 400
    assert "error" in response_json(resp)


@pytest.mark.parametrize("raw", ["", "not json", "[1, 2]"])
def test_ring_body_not_a_json_object(context, google, raw):
    event = load_event("ring")
    event["body"] = raw
    assert lf.ring_handler(event, context)["statusCode"] == 400


def test_ring_base64_body(context, google, now):
    raw = json.dumps({"deviceId": "esp32-front-door", "code": "10509090"}).encode()
    event = load_event("ring", isBase64Encoded=True)
    event["body"] = base64.b64encode(raw).decode()
    assert response_json(lf.ring_handler(event, context))["deduped"] is False


def test_ping_warms_without_ringing(context, google, now):
    add_device(A, "tok-a")
    resp = lf.ring_handler(load_event("ring", body={"ping": True}), context)

    assert resp["statusCode"] == 200
    assert response_json(resp) == {"pong": True}
    assert len(google.token_requests) == 1  # OAuth token fetched and cached
    assert google.fcm_requests == []
    assert lf.list_rings(10)[0] == []

    # The ping didn't take the dedupe lock, so a ring right after it goes out.
    ring = response_json(lf.ring_handler(load_event("ring"), context))
    assert ring["deduped"] is False
    assert len(google.token_requests) == 1  # the ring reused the warm token


def test_ping_survives_token_failure(context, google, now):
    google.token_reply = (500, {"error": "backendError"})
    resp = lf.ring_handler(load_event("ring", body={"ping": True}), context)
    assert response_json(resp) == {"pong": True}


@pytest.mark.parametrize("role", ["app", None])
def test_ping_requires_device_role(context, google, role):
    resp = lf.ring_handler(load_event("ring", body={"ping": True}, role=role), context)
    assert resp["statusCode"] == 403
    assert google.token_requests == []


def test_ping_must_be_true(context, google, now):
    resp = lf.ring_handler(load_event("ring", body={"ping": "yes"}), context)
    assert resp["statusCode"] == 400  # treated as a ring, which needs deviceId and code
