"""Shared fixtures: moto DynamoDB + SSM, a throwaway Firebase service account, a fake FCM."""

import copy
import json
import os
import urllib.parse
from dataclasses import dataclass
from pathlib import Path

# Must be set before any handler module is imported.
os.environ.update(
    {
        "AWS_DEFAULT_REGION": "ap-south-1",
        "AWS_ACCESS_KEY_ID": "testing",
        "AWS_SECRET_ACCESS_KEY": "testing",
        "AWS_SESSION_TOKEN": "testing",
        "TABLE_NAME": "silent-ring",
        "SSM_PREFIX": "/silent-ring",
        "POWERTOOLS_SERVICE_NAME": "silent-ring",
        "POWERTOOLS_METRICS_NAMESPACE": "SilentRing",
    }
)

import boto3
import pytest
from aws_lambda_powertools.utilities import parameters
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from moto import mock_aws

import lambda_function as lf

EVENTS = Path(__file__).resolve().parent.parent / "events"
DEVICE_KEY = "d" * 64
APP_KEY = "a" * 64
PROJECT_ID = "silent-ring-test"
TOKEN_URI = "https://oauth2.googleapis.com/token"


@pytest.fixture(scope="session")
def rsa_key():
    return rsa.generate_private_key(public_exponent=65537, key_size=2048)


@pytest.fixture(scope="session")
def service_account(rsa_key) -> dict:
    pem = rsa_key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    ).decode()
    return {
        "type": "service_account",
        "project_id": PROJECT_ID,
        "private_key_id": "key-1",
        "private_key": pem,
        "client_email": f"firebase-adminsdk@{PROJECT_ID}.iam.gserviceaccount.com",
        "token_uri": TOKEN_URI,
    }


@pytest.fixture(autouse=True)
def aws(service_account):
    """Fresh moto DynamoDB table and SSM parameters for every test."""
    with mock_aws():
        boto3.client("dynamodb").create_table(
            TableName="silent-ring",
            KeySchema=[
                {"AttributeName": "pk", "KeyType": "HASH"},
                {"AttributeName": "sk", "KeyType": "RANGE"},
            ],
            AttributeDefinitions=[
                {"AttributeName": "pk", "AttributeType": "S"},
                {"AttributeName": "sk", "AttributeType": "S"},
            ],
            BillingMode="PAY_PER_REQUEST",
        )
        ssm = boto3.client("ssm")
        for name, value in {
            "fcm-service-account": json.dumps(service_account),
            "device-key": DEVICE_KEY,
            "app-key": APP_KEY,
        }.items():
            ssm.put_parameter(Name=f"/silent-ring/{name}", Value=value, Type="SecureString")

        lf.table.cache_clear()
        parameters.clear_caches()
        lf._fcm_account = None
        yield
        lf.table.cache_clear()
        parameters.clear_caches()
        lf._fcm_account = None


@dataclass
class LambdaContext:
    function_name: str = "silent-ring-test"
    memory_limit_in_mb: int = 512
    invoked_function_arn: str = "arn:aws:lambda:ap-south-1:123456789012:function:silent-ring-test"
    aws_request_id: str = "req-1"


@pytest.fixture
def context() -> LambdaContext:
    return LambdaContext()


def load_event(name: str, body: dict | None = None, role: str | None = "default", **extra) -> dict:
    """Load ``events/<name>.json``. ``body`` replaces the JSON body; ``role=None`` removes the
    authorizer context; other keyword arguments replace top-level keys."""
    event = copy.deepcopy(json.loads((EVENTS / f"{name}.json").read_text()))
    if body is not None:
        event["body"] = json.dumps(body)
    if role is None:
        del event["requestContext"]["authorizer"]
    elif role != "default":
        event["requestContext"]["authorizer"]["lambda"]["role"] = role
    event.update(extra)
    return event


def response_json(response: dict) -> dict:
    return json.loads(response["body"]) if response.get("body") else {}


class FakeGoogle:
    """Stands in for ``lambda_function.http_post``: answers Google OAuth and FCM ``messages:send``.

    ``fcm_replies`` maps an FCM token to a (status, JSON body) reply, or to an exception to
    raise. Tokens not listed get 200.
    """

    def __init__(self):
        self.token_requests: list[dict] = []
        self.fcm_requests: list[dict] = []
        self.fcm_replies: dict[str, tuple[int, dict] | Exception] = {}
        self.token_reply: tuple[int, dict] = (
            200,
            {"access_token": "ya29.test", "expires_in": 3599, "token_type": "Bearer"},
        )

    def __call__(self, url: str, body: bytes, headers: dict, timeout: float) -> lf.Reply:
        if url == TOKEN_URI:
            self.token_requests.append(dict(urllib.parse.parse_qsl(body.decode())))
            status, payload = self.token_reply
            return lf.Reply(status, json.dumps(payload).encode())

        assert url == f"https://fcm.googleapis.com/v1/projects/{PROJECT_ID}/messages:send"
        request = json.loads(body)
        request["_headers"] = headers
        self.fcm_requests.append(request)
        reply = self.fcm_replies.get(request["message"]["token"], (200, {"name": "projects/x/m/1"}))
        if isinstance(reply, Exception):
            raise reply
        status, payload = reply
        return lf.Reply(status, json.dumps(payload).encode())

    def sent_tokens(self) -> list[str]:
        return sorted(r["message"]["token"] for r in self.fcm_requests)


@pytest.fixture
def google(monkeypatch) -> FakeGoogle:
    fake = FakeGoogle()
    monkeypatch.setattr(lf, "http_post", fake)
    return fake


def add_device(device_id: str, token: str, name: str = "Phone", mode: str = "alarm") -> None:
    lf.put_device(device_id, token, name, mode, "android", "1.0.0", "2026-10-02T10:00:00.000Z")


def device_ids() -> list[str]:
    return sorted(d["deviceId"] for d in lf.list_devices())


UNREGISTERED = (
    404,
    {
        "error": {
            "code": 404,
            "message": "Requested entity was not found.",
            "status": "NOT_FOUND",
            "details": [
                {
                    "@type": "type.googleapis.com/google.firebase.fcm.v1.FcmError",
                    "errorCode": "UNREGISTERED",
                }
            ],
        }
    },
)

INVALID_TOKEN = (
    400,
    {
        "error": {
            "code": 400,
            "message": "The registration token is not a valid FCM registration token",
            "status": "INVALID_ARGUMENT",
            "details": [
                {
                    "@type": "type.googleapis.com/google.firebase.fcm.v1.FcmError",
                    "errorCode": "INVALID_ARGUMENT",
                },
                {
                    "@type": "type.googleapis.com/google.rpc.BadRequest",
                    "fieldViolations": [
                        {"field": "message.token", "description": "Invalid registration token"}
                    ],
                },
            ],
        }
    },
)
