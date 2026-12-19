"""The console-default entry point routes each event to the right handler."""

import pytest

import lambda_function as lf
from conftest import DEVICE_KEY, load_event


@pytest.mark.parametrize(
    ("event_name", "target"),
    [
        ("ring", "ring_handler"),
        ("devices_post", "devices_handler"),
        ("devices_delete", "devices_handler"),
        ("rings_get", "rings_handler"),
        ("ack_post", "ack_handler"),
        ("authorizer", "authorizer_handler"),
    ],
)
def test_routes_to_handler(monkeypatch, context, event_name, target):
    calls = []

    def recorder(name):
        return lambda event, ctx: calls.append(name)

    # Swap every real handler for a recorder that logs its own name.
    for key, handler in list(lf._ROUTES.items()):
        monkeypatch.setitem(lf._ROUTES, key, recorder(handler.__name__))
    monkeypatch.setattr(lf, "authorizer_handler", recorder("authorizer_handler"))

    lf.lambda_handler(load_event(event_name), context)
    assert calls == [target]


def test_authorizer_end_to_end(context):
    event = load_event("authorizer")
    event["headers"]["x-api-key"] = DEVICE_KEY
    assert lf.lambda_handler(event, context) == {
        "isAuthorized": True,
        "context": {"role": "device"},
    }


def test_ring_end_to_end(context, google):
    assert lf.lambda_handler(load_event("ring"), context)["statusCode"] == 200


def test_unknown_route_is_404(context):
    event = load_event("ring", routeKey="POST /nope")
    assert lf.lambda_handler(event, context)["statusCode"] == 404
