import pytest

import lambda_function as lf
from conftest import load_event, response_json

T0 = 1_790_936_103_120


def _put(i: int, **extra) -> str:
    ring_id = lf.new_ulid(T0 + i * 60_000)
    lf.put_ring(
        {
            "pk": "RING",
            "sk": ring_id,
            "ringId": ring_id,
            "createdAt": f"t{i}",
            "status": "ringing",
            "source": "esp32-front-door",
            "code": "10509090",
            "expiresAt": 0,
            **extra,
        }
    )
    return ring_id


def _get(context, **params) -> dict:
    event = load_event("rings_get", queryStringParameters=params or None)
    return lf.rings_handler(event, context)


def test_newest_first_with_public_fields_only(context):
    old = _put(0)
    new = _put(1, status="acked", ackByName="Grandma", ackAt="t1b", ackByDeviceId="x")
    resp = _get(context)
    assert resp["statusCode"] == 200
    body = response_json(resp)
    assert body["items"] == [
        {
            "ringId": new,
            "createdAt": "t1",
            "status": "acked",
            "ackByName": "Grandma",
            "ackAt": "t1b",
        },
        {"ringId": old, "createdAt": "t0", "status": "ringing"},
    ]
    assert body["nextCursor"] is None


def test_paging(context):
    ids = [_put(i) for i in range(5)][::-1]
    seen, cursor = [], None
    for _ in range(5):
        params = {"limit": "2"} | ({"cursor": cursor} if cursor else {})
        body = response_json(_get(context, **params))
        seen += [item["ringId"] for item in body["items"]]
        cursor = body["nextCursor"]
        if cursor is None:
            break
    assert seen == ids


def test_empty(context):
    assert response_json(_get(context)) == {"items": [], "nextCursor": None}


@pytest.mark.parametrize(
    "params",
    [
        {"limit": "0"},
        {"limit": "101"},
        {"limit": "ten"},
        {"cursor": "!!!"},
        {"cursor": "REVWSUNF"},
    ],  # base64 of "DEVICE": not a ULID
)
def test_bad_params(context, params):
    assert _get(context, **params)["statusCode"] == 400


def test_limit_100_is_ok(context):
    assert _get(context, limit="100")["statusCode"] == 200


@pytest.mark.parametrize("role", ["device", None])
def test_requires_app_role(context, role):
    assert lf.rings_handler(load_event("rings_get", role=role), context)["statusCode"] == 403
