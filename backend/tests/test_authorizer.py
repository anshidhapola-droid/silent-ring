import boto3
import pytest

import lambda_function as lf
from conftest import APP_KEY, DEVICE_KEY, load_event


def _auth(context, key: str | None) -> dict:
    event = load_event("authorizer", role="default")
    if key is None:
        del event["headers"]["x-api-key"]
    else:
        event["headers"]["x-api-key"] = key
    return lf.authorizer_handler(event, context)


def test_device_key_gets_device_role(context):
    assert _auth(context, DEVICE_KEY) == {"isAuthorized": True, "context": {"role": "device"}}


def test_app_key_gets_app_role(context):
    assert _auth(context, APP_KEY) == {"isAuthorized": True, "context": {"role": "app"}}


@pytest.mark.parametrize("key", [None, "", "wrong", DEVICE_KEY[:-1], DEVICE_KEY + "x", "é"])
def test_other_keys_are_rejected(context, key):
    assert _auth(context, key) == {"isAuthorized": False}


def test_whitespace_around_ssm_value_is_ignored(context):
    boto3.client("ssm").put_parameter(
        Name="/silent-ring/app-key", Value=f"{APP_KEY}\n", Type="SecureString", Overwrite=True
    )
    assert _auth(context, APP_KEY)["context"] == {"role": "app"}


def test_identical_keys_are_rejected(context):
    boto3.client("ssm").put_parameter(
        Name="/silent-ring/app-key", Value=DEVICE_KEY, Type="SecureString", Overwrite=True
    )
    assert _auth(context, DEVICE_KEY) == {"isAuthorized": False}
