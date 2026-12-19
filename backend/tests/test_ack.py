import pytest

import lambda_function as lf
from conftest import add_device, load_event, response_json

RING_ID = "01K6HQ2A3B4C5D6E7F8G9H0JKM"  # matches events/ack_post.json
GRANDMA = "8f1c2b4e-6a1d-4c3e-9f2a-1b2c3d4e5f60"
RAVI = "00000000-0000-4000-8000-00000000000b"
MEERA = "00000000-0000-4000-8000-00000000000c"
ACK_MS = 1_790_936_109_800  # 2026-10-02T10:15:09.800Z


@pytest.fixture(autouse=True)
def setup(monkeypatch):
    monkeypatch.setattr(lf, "now_ms", lambda: ACK_MS)
    lf.put_ring(
        {
            "pk": "RING",
            "sk": RING_ID,
            "ringId": RING_ID,
            "createdAt": "2026-10-02T10:15:03.120Z",
            "status": "ringing",
            "source": "esp32-front-door",
            "code": "10509090",
            "expiresAt": 0,
        }
    )
    add_device(GRANDMA, "tok-grandma", "Grandma")
    add_device(RAVI, "tok-ravi", "Ravi", "normal")
    add_device(MEERA, "tok-meera", "Meera", "normal")


def _ack(context, device_id=GRANDMA, name="Grandma", ring_id=RING_ID, role="default"):
    event = load_event(
        "ack_post",
        body={"deviceId": device_id, "name": name},
        role=role,
        pathParameters={"ringId": ring_id},
    )
    return lf.ack_handler(event, context)


def test_ack_records_and_notifies_others(context, google):
    resp = _ack(context)
    assert resp["statusCode"] == 200
    assert response_json(resp) == {
        "ringId": RING_ID,
        "status": "acked",
        "ackByName": "Grandma",
        "ackAt": "2026-10-02T10:15:09.800Z",
        "alreadyAcked": False,
    }
    item = lf.get_ring(RING_ID)
    assert (item["status"], item["ackByDeviceId"]) == ("acked", GRANDMA)

    assert google.sent_tokens() == ["tok-meera", "tok-ravi"], "sender is excluded"
    assert google.fcm_requests[0]["message"]["data"] == {
        "type": "ack",
        "ringId": RING_ID,
        "ackByName": "Grandma",
        "ts": "2026-10-02T10:15:09.800Z",
    }


def test_second_ack_returns_first_acknowledger(context, google, monkeypatch):
    _ack(context)
    monkeypatch.setattr(lf, "now_ms", lambda: ACK_MS + 5_000)
    resp = _ack(context, device_id=RAVI, name="Ravi")

    assert resp["statusCode"] == 200
    assert response_json(resp) == {
        "ringId": RING_ID,
        "status": "acked",
        "ackByName": "Grandma",
        "ackAt": "2026-10-02T10:15:09.800Z",
        "alreadyAcked": True,
    }
    assert lf.get_ring(RING_ID)["ackByDeviceId"] == GRANDMA
    assert len(google.fcm_requests) == 2, "no second ack push"


def test_lowercase_ring_id_is_accepted(context, google):
    assert _ack(context, ring_id=RING_ID.lower())["statusCode"] == 200


def test_unknown_ring_is_404(context, google):
    resp = _ack(context, ring_id="01K6HQ2A3B4C5D6E7F8G9H0JKN")
    assert resp["statusCode"] == 404
    assert google.fcm_requests == []
    assert lf.get_ring("01K6HQ2A3B4C5D6E7F8G9H0JKN") is None, "no item is created"


@pytest.mark.parametrize(
    ("device_id", "name", "ring_id"),
    [
        ("nope", "Grandma", RING_ID),
        (GRANDMA, "", RING_ID),
        (GRANDMA, "x" * 31, RING_ID),
        (GRANDMA, "Grandma", "not-a-ulid"),
        (GRANDMA, "Grandma", None),
    ],
)
def test_bad_request(context, google, device_id, name, ring_id):
    assert _ack(context, device_id, name, ring_id)["statusCode"] == 400
    assert lf.get_ring(RING_ID)["status"] == "ringing"


@pytest.mark.parametrize("role", ["device", None])
def test_requires_app_role(context, google, role):
    assert _ack(context, role=role)["statusCode"] == 403
    assert lf.get_ring(RING_ID)["status"] == "ringing"
