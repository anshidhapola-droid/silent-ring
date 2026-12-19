import json
import urllib.error

import boto3
from aws_lambda_powertools.utilities import parameters

import lambda_function as lf
from conftest import INVALID_TOKEN, UNREGISTERED, add_device, device_ids

A = "00000000-0000-4000-8000-00000000000a"
B = "00000000-0000-4000-8000-00000000000b"
C = "00000000-0000-4000-8000-00000000000c"
RING = {"type": "ring", "ringId": "01K6HQ2A3B4C5D6E7F8G9H0JKM", "ts": "2026-10-02T10:15:03.120Z"}


def test_message_is_data_only_high_priority_with_ttl(google):
    add_device(A, "tok-a")
    assert lf.send_to_all(RING) == {"sent": 1, "failed": 0, "pruned": 0}

    request = google.fcm_requests[0]
    assert request["_headers"]["Authorization"] == "Bearer ya29.test"
    assert request["message"] == {
        "token": "tok-a",
        "data": RING,
        "android": {"priority": "HIGH", "ttl": "60s"},
    }
    assert "notification" not in request["message"]


def test_data_values_are_strings():
    message = lf.build_message("t", {"type": "ring", "ringId": "x", "ts": 5})
    assert message["message"]["data"]["ts"] == "5"


def test_sends_to_every_device_and_reuses_token(google):
    for device_id, token in ((A, "tok-a"), (B, "tok-b"), (C, "tok-c")):
        add_device(device_id, token)
    assert lf.send_to_all(RING)["sent"] == 3
    assert lf.send_to_all(RING)["sent"] == 3
    assert google.sent_tokens() == ["tok-a", "tok-a", "tok-b", "tok-b", "tok-c", "tok-c"]
    assert len(google.token_requests) == 1, "OAuth token cached per container"


def test_excludes_sender(google):
    add_device(A, "tok-a")
    add_device(B, "tok-b")
    counts = lf.send_to_all({**RING, "type": "ack", "ackByName": "Grandma"}, exclude_device_id=A)
    assert counts == {"sent": 1, "failed": 0, "pruned": 0}
    assert google.sent_tokens() == ["tok-b"]


def test_no_devices_sends_nothing(google):
    assert lf.send_to_all(RING) == {"sent": 0, "failed": 0, "pruned": 0}
    assert google.token_requests == []


def test_prunes_unregistered_and_invalid_tokens(google):
    add_device(A, "tok-a")
    add_device(B, "tok-b")
    add_device(C, "tok-c")
    google.fcm_replies = {"tok-a": UNREGISTERED, "tok-b": INVALID_TOKEN}
    assert lf.send_to_all(RING) == {"sent": 1, "failed": 0, "pruned": 2}
    assert device_ids() == [C]


def test_keeps_device_on_other_errors(google):
    add_device(A, "tok-a")
    add_device(B, "tok-b")
    add_device(C, "tok-c")
    other_400 = json.loads(json.dumps(INVALID_TOKEN))
    other_400[1]["error"]["details"][1]["fieldViolations"][0]["field"] = "message.data"
    google.fcm_replies = {
        "tok-a": (500, {"error": {"code": 500, "status": "INTERNAL"}}),
        "tok-b": other_400,
        "tok-c": urllib.error.URLError("timed out"),
    }
    assert lf.send_to_all(RING) == {"sent": 0, "failed": 3, "pruned": 0}
    assert device_ids() == [A, B, C]


def test_404_without_unregistered_is_kept():
    assert not lf.is_dead_token(404, {"error": {"status": "NOT_FOUND", "details": []}})
    assert not lf.is_dead_token(503, UNREGISTERED[1])
    assert not lf.is_dead_token(400, {})
    assert lf.is_dead_token(*UNREGISTERED)
    assert lf.is_dead_token(*INVALID_TOKEN)


def test_prune_skips_device_that_re_registered(google, monkeypatch):
    add_device(A, "tok-old")
    google.fcm_replies = {"tok-old": UNREGISTERED}
    real_list = lf.list_devices

    def list_then_reregister():
        devices = real_list()
        add_device(A, "tok-new")  # the phone re-registers while the push is in flight
        return devices

    monkeypatch.setattr(lf, "list_devices", list_then_reregister)
    lf.send_to_all(RING)
    monkeypatch.setattr(lf, "list_devices", real_list)
    assert [d["token"] for d in lf.list_devices()] == ["tok-new"]


def test_401_invalidates_cached_token(google):
    add_device(A, "tok-a")
    google.fcm_replies = {"tok-a": (401, {"error": {"code": 401, "status": "UNAUTHENTICATED"}})}
    assert lf.send_to_all(RING)["failed"] == 1
    google.fcm_replies = {}
    assert lf.send_to_all(RING)["sent"] == 1
    assert len(google.token_requests) == 2


def test_token_failure_counts_all_failed(google):
    add_device(A, "tok-a")
    add_device(B, "tok-b")
    google.token_reply = (400, {"error": "invalid_grant"})
    assert lf.send_to_all(RING) == {"sent": 0, "failed": 2, "pruned": 0}
    assert google.fcm_requests == []
    assert device_ids() == [A, B]


def test_rotated_service_account_is_reloaded(google, service_account):
    add_device(A, "tok-a")
    lf.send_to_all(RING)
    first = lf._fcm_account[1]
    boto3.client("ssm").put_parameter(
        Name="/silent-ring/fcm-service-account",
        Value=json.dumps({**service_account, "private_key_id": "key-2"}),
        Type="SecureString",
        Overwrite=True,
    )
    parameters.clear_caches()  # stands in for the 300 s cache expiring
    lf.send_to_all(RING)
    assert lf._fcm_account[1] is not first
