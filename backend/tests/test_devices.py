import pytest

import lambda_function as lf
from conftest import load_event, response_json

DEVICE = "8f1c2b4e-6a1d-4c3e-9f2a-1b2c3d4e5f60"
BODY = {
    "deviceId": DEVICE,
    "token": "fcm-token-grandma",
    "name": "Grandma",
    "mode": "alarm",
    "platform": "android",
    "appVersion": "1.0.0",
}


def _device() -> dict | None:
    items = [d for d in lf.list_devices() if d["deviceId"] == DEVICE]
    return items[0] if items else None


def test_register(context):
    resp = lf.devices_handler(load_event("devices_post"), context)
    assert resp["statusCode"] == 200
    assert response_json(resp) == {"ok": True}

    item = _device()
    assert {k: item[k] for k in BODY} == BODY
    assert item["registeredAt"] == item["lastSeen"]


def test_re_register_updates_and_keeps_registered_at(context, monkeypatch):
    monkeypatch.setattr(lf, "now_ms", lambda: 1_790_936_103_120)
    lf.devices_handler(load_event("devices_post"), context)
    monkeypatch.setattr(lf, "now_ms", lambda: 1_790_936_203_120)
    body = {**BODY, "token": "new-token", "mode": "normal", "name": " Ravi "}
    del body["appVersion"]
    assert lf.devices_handler(load_event("devices_post", body=body), context)["statusCode"] == 200

    item = _device()
    assert (item["token"], item["mode"], item["name"]) == ("new-token", "normal", "Ravi")
    assert "appVersion" not in item
    assert item["registeredAt"] == "2026-10-02T10:15:03.120Z"
    assert item["lastSeen"] == "2026-10-02T10:16:43.120Z"
    assert len(lf.list_devices()) == 1


def test_device_id_is_normalised(context):
    body = {**BODY, "deviceId": DEVICE.upper()}
    assert lf.devices_handler(load_event("devices_post", body=body), context)["statusCode"] == 200
    assert _device() is not None


@pytest.mark.parametrize(
    "change",
    [
        {"deviceId": "not-a-uuid"},
        {"deviceId": None},
        {"token": ""},
        {"token": None},
        {"name": ""},
        {"name": "   "},
        {"name": "x" * 31},
        {"mode": "loud"},
        {"mode": None},
        {"appVersion": 1},
    ],
)
def test_register_validation(context, change):
    resp = lf.devices_handler(load_event("devices_post", body={**BODY, **change}), context)
    assert resp["statusCode"] == 400
    assert "error" in response_json(resp)
    assert _device() is None


def test_register_name_of_30_chars_is_ok(context):
    body = {**BODY, "name": "x" * 30}
    assert lf.devices_handler(load_event("devices_post", body=body), context)["statusCode"] == 200


def test_register_invalid_json(context):
    event = load_event("devices_post")
    event["body"] = "{"
    resp = lf.devices_handler(event, context)
    assert resp["statusCode"] == 400


def test_unregister(context):
    lf.devices_handler(load_event("devices_post"), context)
    resp = lf.devices_handler(load_event("devices_delete"), context)
    assert resp["statusCode"] == 204
    assert _device() is None


def test_unregister_unknown_device_is_204(context):
    assert lf.devices_handler(load_event("devices_delete"), context)["statusCode"] == 204


def test_unregister_bad_id(context):
    event = load_event(
        "devices_delete", rawPath="/devices/nope", pathParameters={"deviceId": "nope"}
    )
    event["requestContext"]["http"]["path"] = "/devices/nope"
    assert lf.devices_handler(event, context)["statusCode"] == 400


@pytest.mark.parametrize("role", ["device", None])
@pytest.mark.parametrize("name", ["devices_post", "devices_delete"])
def test_requires_app_role(context, role, name):
    assert lf.devices_handler(load_event(name, role=role), context)["statusCode"] == 403
    assert _device() is None
