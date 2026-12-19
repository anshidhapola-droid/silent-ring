"""Silent Ring backend: all five Lambda functions in one self-contained file (design §4).

Deploy by pasting this whole file into the Lambda console code editor as ``lambda_function.py``
(replacing the sample code), then clicking Deploy. Paste the same file into all five functions
and leave the handler at the console default, ``lambda_function.lambda_handler``. It picks the
right code from the event (see ``lambda_handler`` at the end of this file):

    silent-ring-authorizer   authorizer events          -> authorizer_handler
    silent-ring-ring         POST /ring                 -> ring_handler
    silent-ring-devices      POST /devices,
                             DELETE /devices/{deviceId} -> devices_handler
    silent-ring-rings        GET /rings                 -> rings_handler
    silent-ring-ack          POST /rings/{ringId}/ack   -> ack_handler

Dependencies: only the Python standard library, boto3 (part of the Lambda runtime) and
Powertools for AWS Lambda v3 (the AWS-managed layer
AWSLambdaPowertoolsPythonV3-python313-arm64, attached to each function). FCM and Google OAuth
are called directly over HTTPS with ``urllib``; the service-account JWT is signed with the
RS256 implementation below. Nothing needs to be bundled or uploaded.

Secrets come from SSM Parameter Store SecureStrings under SSM_PREFIX (design §4.2).
"""

import base64
import binascii
import functools
import hashlib
import hmac
import http.client
import json
import os
import re
import ssl
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from datetime import UTC, datetime
from typing import Literal, NotRequired, TypedDict

import boto3
from aws_lambda_powertools import Logger, Metrics
from aws_lambda_powertools.event_handler import APIGatewayHttpResolver, Response, content_types
from aws_lambda_powertools.metrics import MetricUnit
from aws_lambda_powertools.utilities import parameters
from boto3.dynamodb.conditions import Key
from botocore.exceptions import ClientError

# =============================================================================================
# Configuration (design §4.1, §4.2)
# =============================================================================================

TABLE_NAME = os.environ.get("TABLE_NAME", "silent-ring")
SSM_PREFIX = os.environ.get("SSM_PREFIX", "/silent-ring").rstrip("/")

# Secrets are cached in memory per container and re-read from SSM after this many seconds,
# so a rotated key takes effect within 5 minutes without redeploying.
SECRET_MAX_AGE_S = 300

DEDUPE_WINDOW_MS = 10_000  # FR-22
RING_RETENTION_DAYS = 90  # FR-32
FCM_TTL = "60s"  # FR-25

logger = Logger()
metrics = Metrics()


def get_secret(name: str) -> str:
    """Return the decrypted SecureString ``{SSM_PREFIX}/{name}``, e.g. ``device-key``."""
    return parameters.get_parameter(f"{SSM_PREFIX}/{name}", decrypt=True, max_age=SECRET_MAX_AGE_S)


# =============================================================================================
# Data shapes (design §4.3, §4.5)
# =============================================================================================

Mode = Literal["alarm", "normal"]


class Ring(TypedDict):
    pk: Literal["RING"]
    sk: str  # = ringId
    ringId: str  # ULID
    createdAt: str  # ISO 8601 UTC
    status: Literal["ringing", "acked"]
    source: str  # the ESP32's deviceId
    code: str
    expiresAt: int  # epoch seconds, DynamoDB TTL
    wifiRssi: NotRequired[int]
    uptime: NotRequired[int]
    ackByDeviceId: NotRequired[str]
    ackByName: NotRequired[str]
    ackAt: NotRequired[str]


class Device(TypedDict):
    pk: Literal["DEVICE"]
    sk: str  # = deviceId
    deviceId: str  # UUID
    token: str  # FCM registration token
    name: str
    mode: Mode
    platform: str
    appVersion: NotRequired[str]
    registeredAt: str
    lastSeen: str


class PushData(TypedDict):
    """FCM ``data`` block. FCM requires every value to be a string."""

    type: Literal["ring", "ack"]
    ringId: str
    ts: str
    ackByName: NotRequired[str]


# =============================================================================================
# Time and ring IDs
# =============================================================================================


def now_ms() -> int:
    """Current time as epoch milliseconds."""
    return time.time_ns() // 1_000_000


def iso(ms: int) -> str:
    """Epoch milliseconds as ISO 8601 UTC, e.g. ``2026-10-02T10:15:03.120Z``."""
    dt = datetime.fromtimestamp(ms / 1000, tz=UTC)
    return dt.isoformat(timespec="milliseconds").replace("+00:00", "Z")


# ULIDs (https://github.com/ulid/spec): 48-bit millisecond timestamp + 80 random bits in
# Crockford base32. They sort by creation time, so a ring ID is the DynamoDB sort key.
_ULID_ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
ULID_PATTERN = re.compile(r"^[0-7][0-9A-HJKMNP-TV-Z]{25}$")


def new_ulid(ms: int) -> str:
    """Return a new 26-character ULID for the timestamp ``ms`` (epoch milliseconds)."""
    if not 0 <= ms < 1 << 48:
        raise ValueError("timestamp out of ULID range")
    value = (ms << 80) | int.from_bytes(os.urandom(10), "big")
    return "".join(_ULID_ALPHABET[(value >> shift) & 0x1F] for shift in range(125, -1, -5))


# =============================================================================================
# HTTPS client (standard library), used for Google OAuth and FCM
# =============================================================================================

_TLS = ssl.create_default_context()


@dataclass(frozen=True)
class Reply:
    status: int
    body: bytes

    def json(self) -> dict:
        """The body parsed as a JSON object, or ``{}`` if it isn't one."""
        try:
            data = json.loads(self.body)
        except ValueError:
            return {}
        return data if isinstance(data, dict) else {}


def http_post(url: str, body: bytes, headers: dict[str, str], timeout: float) -> Reply:
    """POST ``body`` and return the reply, including 4xx/5xx replies.

    Connection failures and timeouts raise ``OSError`` (``urllib.error.URLError``,
    ``TimeoutError``) or ``http.client.HTTPException``.
    """
    request = urllib.request.Request(url, data=body, headers=headers, method="POST")
    try:
        with urllib.request.urlopen(request, timeout=timeout, context=_TLS) as response:
            return Reply(response.status, response.read())
    except urllib.error.HTTPError as err:
        with err:
            return Reply(err.code, err.read())


# =============================================================================================
# Google service-account OAuth 2.0 (standard library only)
#
# The JWT-bearer grant (RFC 7523, https://developers.google.com/identity/protocols/oauth2/
# service-account) with an RS256 signature (RSASSA-PKCS1-v1_5 with SHA-256, RFC 8017 §8.2).
# This replaces google-auth, which needs the native cryptography package. Only signing is
# implemented: the private key comes from SSM, and nothing here decrypts or verifies
# attacker-supplied data.
# =============================================================================================

GOOGLE_TOKEN_URI = "https://oauth2.googleapis.com/token"
JWT_BEARER = "urn:ietf:params:oauth:grant-type:jwt-bearer"
TOKEN_LIFETIME_S = 3600  # the maximum Google allows
TOKEN_REFRESH_MARGIN_S = 300  # refresh a token this long before it expires
TOKEN_TIMEOUT_S = 5

_DER_INTEGER, _DER_OCTET_STRING, _DER_SEQUENCE = 0x02, 0x04, 0x30
_RSA_ENCRYPTION_OID = bytes.fromhex("06092a864886f70d010101")  # 1.2.840.113549.1.1.1
_SHA256_DIGEST_INFO = bytes.fromhex("3031300d060960864801650304020105000420")


class TokenError(Exception):
    """The token endpoint refused or failed to issue an access token."""


@dataclass(frozen=True)
class RsaPrivateKey:
    n: int
    e: int
    d: int
    p: int
    q: int
    dp: int
    dq: int
    qinv: int

    @property
    def size_bytes(self) -> int:
        return (self.n.bit_length() + 7) // 8


def _der_read(data: bytes, pos: int) -> tuple[int, bytes, int]:
    """Read one DER element at ``pos``. Returns (tag, value, position after it)."""
    if pos + 2 > len(data):
        raise ValueError("truncated DER")
    tag, length = data[pos], data[pos + 1]
    pos += 2
    if length & 0x80:
        count = length & 0x7F
        if not 1 <= count <= 4 or pos + count > len(data):
            raise ValueError("bad DER length")
        length = int.from_bytes(data[pos : pos + count], "big")
        pos += count
    end = pos + length
    if end > len(data):
        raise ValueError("truncated DER")
    return tag, data[pos:end], end


def _der_sequence(data: bytes) -> list[tuple[int, bytes]]:
    """Parse ``data`` as a DER SEQUENCE and return its (tag, value) children."""
    tag, body, end = _der_read(data, 0)
    if tag != _DER_SEQUENCE or end != len(data):
        raise ValueError("expected a DER SEQUENCE")
    children, pos = [], 0
    while pos < len(body):
        child_tag, value, pos = _der_read(body, pos)
        children.append((child_tag, value))
    return children


def load_private_key(pem: str) -> RsaPrivateKey:
    """Load an RSA key from PEM, either PKCS#8 (``BEGIN PRIVATE KEY``, which Google issues)
    or PKCS#1 (``BEGIN RSA PRIVATE KEY``)."""
    lines = [line.strip() for line in pem.strip().splitlines()]
    if not lines:
        raise ValueError("empty private key")
    der = base64.b64decode("".join(line for line in lines if not line.startswith("-----")))

    if lines[0] == "-----BEGIN PRIVATE KEY-----":
        # PrivateKeyInfo ::= SEQUENCE { version, AlgorithmIdentifier, privateKey OCTET STRING }
        info = _der_sequence(der)
        if len(info) < 3 or info[1][0] != _DER_SEQUENCE or info[2][0] != _DER_OCTET_STRING:
            raise ValueError("malformed PKCS#8 key")
        if not info[1][1].startswith(_RSA_ENCRYPTION_OID):
            raise ValueError("not an RSA key")
        der = info[2][1]
    elif lines[0] != "-----BEGIN RSA PRIVATE KEY-----":
        raise ValueError("unsupported private key format")

    # RSAPrivateKey ::= SEQUENCE { version, n, e, d, p, q, dp, dq, qinv }
    fields = _der_sequence(der)
    if len(fields) < 9 or any(tag != _DER_INTEGER for tag, _ in fields[:9]):
        raise ValueError("malformed RSA key")
    version, n, e, d, p, q, dp, dq, qinv = (int.from_bytes(v, "big") for _, v in fields[:9])
    if version != 0 or p * q != n:
        raise ValueError("malformed RSA key")
    return RsaPrivateKey(n, e, d, p, q, dp, dq, qinv)


def rs256_sign(key: RsaPrivateKey, message: bytes) -> bytes:
    """RSASSA-PKCS1-v1_5 signature of SHA-256(message) (RFC 8017 §8.2.1)."""
    k = key.size_bytes
    t = _SHA256_DIGEST_INFO + hashlib.sha256(message).digest()
    if k < len(t) + 11:
        raise ValueError("RSA key too short")
    m = int.from_bytes(b"\x00\x01" + b"\xff" * (k - len(t) - 3) + b"\x00" + t, "big")
    # Chinese remainder theorem: about 3x faster than pow(m, d, n).
    s1 = pow(m, key.dp, key.p)
    s2 = pow(m, key.dq, key.q)
    s = s2 + (key.qinv * (s1 - s2) % key.p) * key.q
    if pow(s, key.e, key.n) != m:  # guards against a corrupt key producing a bad signature
        raise ValueError("RSA signature self-check failed")
    return s.to_bytes(k, "big")


def _b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


class ServiceAccount:
    """Issues and caches access tokens for one service account and scope. Thread-safe."""

    def __init__(self, info: dict, scope: str):
        self.project_id: str = info["project_id"]
        self._email: str = info["client_email"]
        self._key_id: str | None = info.get("private_key_id")
        self._key = load_private_key(info["private_key"])
        self._token_uri: str = info.get("token_uri") or GOOGLE_TOKEN_URI
        self._scope = scope
        self._lock = threading.Lock()
        self._token: str | None = None
        self._expires_at = 0.0

    def access_token(self) -> str:
        """A valid access token, fetched from Google only when the cached one is near expiry."""
        with self._lock:
            if self._token is None or time.time() >= self._expires_at - TOKEN_REFRESH_MARGIN_S:
                self._refresh()
            return self._token

    def invalidate(self) -> None:
        """Forget the cached token, e.g. after FCM answered 401."""
        with self._lock:
            self._token = None

    def _assertion(self, now: int) -> str:
        header = {"alg": "RS256", "typ": "JWT"}
        if self._key_id:
            header["kid"] = self._key_id
        claims = {
            "iss": self._email,
            "scope": self._scope,
            "aud": self._token_uri,
            "iat": now,
            "exp": now + TOKEN_LIFETIME_S,
        }
        signing_input = ".".join(
            _b64url(json.dumps(part, separators=(",", ":")).encode()) for part in (header, claims)
        )
        signature = rs256_sign(self._key, signing_input.encode("ascii"))
        return f"{signing_input}.{_b64url(signature)}"

    def _refresh(self) -> None:
        now = int(time.time())
        form = urllib.parse.urlencode({"grant_type": JWT_BEARER, "assertion": self._assertion(now)})
        reply = http_post(
            self._token_uri,
            form.encode("ascii"),
            {"Content-Type": "application/x-www-form-urlencoded"},
            TOKEN_TIMEOUT_S,
        )
        data = reply.json()
        token = data.get("access_token")
        if reply.status != 200 or not isinstance(token, str):
            raise TokenError(
                f"token endpoint returned {reply.status}: "
                f"{data.get('error')} {data.get('error_description', '')}".strip()
            )
        self._token = token
        self._expires_at = now + int(data.get("expires_in", TOKEN_LIFETIME_S))


# =============================================================================================
# DynamoDB single table (design §4.3)
# =============================================================================================

RING_PK = "RING"
DEVICE_PK = "DEVICE"
LOCK_PK, LOCK_SK = "LOCK", "LAST_RING"


@functools.cache
def table():
    """The table resource, created once per container."""
    return boto3.resource("dynamodb").Table(TABLE_NAME)


def _is_condition_failure(err: ClientError) -> bool:
    return err.response["Error"]["Code"] == "ConditionalCheckFailedException"


def dedupe_lock(now: int, window_ms: int) -> bool:
    """Take the ring lock. ``False`` means a ring was accepted less than ``window_ms`` ago."""
    try:
        table().put_item(
            Item={"pk": LOCK_PK, "sk": LOCK_SK, "lastAt": now},
            ConditionExpression="attribute_not_exists(pk) OR lastAt < :cutoff",
            ExpressionAttributeValues={":cutoff": now - window_ms},
        )
    except ClientError as err:
        if _is_condition_failure(err):
            return False
        raise
    return True


def put_ring(ring: Ring) -> None:
    table().put_item(Item=ring)


def get_ring(ring_id: str) -> dict | None:
    # A Query rather than GetItem, so the ack function's role needs no extra permission.
    resp = table().query(
        KeyConditionExpression=Key("pk").eq(RING_PK) & Key("sk").eq(ring_id), Limit=1
    )
    return resp["Items"][0] if resp["Items"] else None


def list_rings(limit: int, after_ring_id: str | None = None) -> tuple[list[dict], str | None]:
    """Rings newest first. Returns (items, ring ID to continue after, or ``None``)."""
    kwargs = {
        "KeyConditionExpression": Key("pk").eq(RING_PK),
        "ScanIndexForward": False,
        "Limit": limit,
    }
    if after_ring_id:
        kwargs["ExclusiveStartKey"] = {"pk": RING_PK, "sk": after_ring_id}
    resp = table().query(**kwargs)
    last = resp.get("LastEvaluatedKey")
    return resp["Items"], (last["sk"] if last else None)


def ack_ring(ring_id: str, device_id: str, name: str, ack_at: str) -> tuple[dict, bool] | None:
    """Mark a ringing ring as acked. Only the first ack is recorded (FR-30).

    Returns (ring, already_acked), or ``None`` if the ring doesn't exist.
    """
    try:
        resp = table().update_item(
            Key={"pk": RING_PK, "sk": ring_id},
            UpdateExpression=(
                "SET #status = :acked, ackByDeviceId = :device, ackByName = :name, ackAt = :at"
            ),
            ConditionExpression="attribute_exists(pk) AND #status = :ringing",
            ExpressionAttributeNames={"#status": "status"},
            ExpressionAttributeValues={
                ":acked": "acked",
                ":ringing": "ringing",
                ":device": device_id,
                ":name": name,
                ":at": ack_at,
            },
            ReturnValues="ALL_NEW",
        )
    except ClientError as err:
        if not _is_condition_failure(err):
            raise
        ring = get_ring(ring_id)
        return (ring, True) if ring else None
    return resp["Attributes"], False


def list_devices() -> list[dict]:
    items, kwargs = [], {"KeyConditionExpression": Key("pk").eq(DEVICE_PK)}
    while True:
        resp = table().query(**kwargs)
        items.extend(resp["Items"])
        if "LastEvaluatedKey" not in resp:
            return items
        kwargs["ExclusiveStartKey"] = resp["LastEvaluatedKey"]


def put_device(
    device_id: str,
    token: str,
    name: str,
    mode: str,
    platform: str,
    app_version: str | None,
    now_iso: str,
) -> None:
    """Register or update a phone, keeping its original ``registeredAt``."""
    values = {
        ":device": device_id,
        ":token": token,
        ":name": name,
        ":mode": mode,
        ":platform": platform,
        ":now": now_iso,
    }
    sets = [
        "deviceId = :device",
        "#token = :token",
        "#name = :name",
        "#mode = :mode",
        "platform = :platform",
        "lastSeen = :now",
        "registeredAt = if_not_exists(registeredAt, :now)",
    ]
    update = "SET " + ", ".join(sets)
    if app_version is None:
        update += " REMOVE appVersion"
    else:
        update += ", appVersion = :ver"
        values[":ver"] = app_version
    table().update_item(
        Key={"pk": DEVICE_PK, "sk": device_id},
        UpdateExpression=update,
        ExpressionAttributeNames={"#token": "token", "#name": "name", "#mode": "mode"},
        ExpressionAttributeValues=values,
    )


def delete_device(device_id: str, only_if_token: str | None = None) -> None:
    """Remove a phone. With ``only_if_token``, keep it if it has since re-registered with a
    new token (used when pruning a dead token)."""
    kwargs = {"Key": {"pk": DEVICE_PK, "sk": device_id}}
    if only_if_token is not None:
        kwargs["ConditionExpression"] = "#token = :token"
        kwargs["ExpressionAttributeNames"] = {"#token": "token"}
        kwargs["ExpressionAttributeValues"] = {":token": only_if_token}
    try:
        table().delete_item(**kwargs)
    except ClientError as err:
        if not _is_condition_failure(err):
            raise


# =============================================================================================
# FCM HTTP v1 push (design §4.5)
#
# One messages:send request per token, in parallel. Messages are data-only, so the app decides
# how to present them. Dead tokens are pruned (FR-26).
# =============================================================================================

FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging"
FCM_URL = "https://fcm.googleapis.com/v1/projects/{project_id}/messages:send"
FCM_SEND_TIMEOUT_S = 5
FCM_MAX_WORKERS = 10

Outcome = Literal["sent", "failed", "prune"]

# (raw SSM value, account) cached per container. Rebuilt only if the secret changes.
_fcm_account: tuple[str, ServiceAccount] | None = None


def _service_account() -> ServiceAccount:
    global _fcm_account
    raw = get_secret("fcm-service-account")
    if _fcm_account is None or _fcm_account[0] != raw:
        _fcm_account = (raw, ServiceAccount(json.loads(raw), FCM_SCOPE))
    return _fcm_account[1]


def build_message(token: str, data: PushData) -> dict:
    """A data-only, high-priority message that expires after 60 s (FR-24, FR-25)."""
    return {
        "message": {
            "token": token,
            "data": {key: str(value) for key, value in data.items()},
            "android": {"priority": "HIGH", "ttl": FCM_TTL},
        }
    }


def is_dead_token(status: int, payload: dict) -> bool:
    """True only for 404 ``UNREGISTERED``, or 400 ``INVALID_ARGUMENT`` on ``message.token``."""
    error = payload.get("error")
    if not isinstance(error, dict):
        return False
    details = [d for d in error.get("details") or [] if isinstance(d, dict)]
    if status == 404:
        return any(d.get("errorCode") == "UNREGISTERED" for d in details)
    if status == 400 and error.get("status") == "INVALID_ARGUMENT":
        return any(
            isinstance(violation, dict) and violation.get("field") == "message.token"
            for d in details
            for violation in d.get("fieldViolations") or []
        )
    return False


def _send_one(account: ServiceAccount, access_token: str, device: dict, data: PushData) -> Outcome:
    url = FCM_URL.format(project_id=account.project_id)
    body = json.dumps(build_message(device["token"], data)).encode()
    headers = {
        "Authorization": f"Bearer {access_token}",
        "Content-Type": "application/json; charset=utf-8",
    }
    try:
        reply = http_post(url, body, headers, FCM_SEND_TIMEOUT_S)
    except (OSError, http.client.HTTPException) as err:
        logger.warning("FCM request failed", deviceId=device["deviceId"], error=repr(err))
        return "failed"
    if 200 <= reply.status < 300:
        return "sent"

    payload = reply.json()
    if is_dead_token(reply.status, payload):
        return "prune"
    if reply.status == 401:
        account.invalidate()  # fetch a fresh OAuth token on the next send
    logger.warning(
        "FCM rejected message",
        deviceId=device["deviceId"],
        status=reply.status,
        error=(payload.get("error") or {}).get("message"),
    )
    return "failed"


def send_to_all(data: PushData, exclude_device_id: str | None = None) -> dict[str, int]:
    """Send ``data`` to every registered phone except ``exclude_device_id``.

    Returns ``{"sent", "failed", "pruned"}`` and records the ``FcmFailures`` metric.
    """
    devices = [d for d in list_devices() if d.get("token") and d["deviceId"] != exclude_device_id]
    counts = {"sent": 0, "failed": 0, "pruned": 0}
    if devices:
        try:
            account = _service_account()
            access_token = account.access_token()
        except Exception:
            logger.exception("Could not get an FCM access token")
            counts["failed"] = len(devices)
        else:
            with ThreadPoolExecutor(max_workers=min(FCM_MAX_WORKERS, len(devices))) as pool:
                outcomes = list(
                    pool.map(lambda d: _send_one(account, access_token, d, data), devices)
                )
            for device, outcome in zip(devices, outcomes, strict=True):
                if outcome == "prune":
                    delete_device(device["deviceId"], only_if_token=device["token"])
                    logger.info("Pruned dead FCM token", deviceId=device["deviceId"])
                    counts["pruned"] += 1
                else:
                    counts[outcome] += 1

    metrics.add_metric(name="FcmFailures", unit=MetricUnit.Count, value=counts["failed"])
    logger.info("FCM fan-out finished", type=data["type"], ringId=data["ringId"], **counts)
    return counts


# =============================================================================================
# Request validation (design §4.4). Hand-written, to avoid a pydantic dependency.
# =============================================================================================

MODES = ("alarm", "normal")
NAME_MAX = 30
DEFAULT_LIMIT, MAX_LIMIT = 50, 100


class ValidationError(ValueError):
    """The request is invalid. The message is safe to return to the caller."""


def required_str(body: dict, field: str, max_len: int) -> str:
    value = body.get(field)
    if not isinstance(value, str) or not value.strip():
        raise ValidationError(f"{field} is required")
    value = value.strip()
    if len(value) > max_len:
        raise ValidationError(f"{field} must be at most {max_len} characters")
    return value


def optional_str(body: dict, field: str, max_len: int) -> str | None:
    if body.get(field) is None:
        return None
    return required_str(body, field, max_len)


def optional_int(body: dict, field: str) -> int | None:
    value = body.get(field)
    if value is None:
        return None
    if not isinstance(value, int) or isinstance(value, bool):
        raise ValidationError(f"{field} must be an integer")
    return value


def valid_uuid(value: object, field: str) -> str:
    """A UUID in canonical lowercase form."""
    if not isinstance(value, str):
        raise ValidationError(f"{field} must be a UUID")
    try:
        return str(uuid.UUID(value.strip()))
    except ValueError:
        raise ValidationError(f"{field} must be a UUID") from None


def valid_name(value: object) -> str:
    if not isinstance(value, str) or not 1 <= len(value.strip()) <= NAME_MAX:
        raise ValidationError(f"name must be 1-{NAME_MAX} characters")
    return value.strip()


def valid_mode(value: object) -> str:
    if value not in MODES:
        raise ValidationError("mode must be 'alarm' or 'normal'")
    return value


def valid_ring_id(value: object) -> str:
    if not isinstance(value, str) or not ULID_PATTERN.match(value.upper()):
        raise ValidationError("ringId is invalid")
    return value.upper()


def valid_limit(value: str | None) -> int:
    """The ``limit`` query parameter: default 50, 1-100."""
    if value is None or value == "":
        return DEFAULT_LIMIT
    try:
        number = int(value)
    except ValueError:
        raise ValidationError("limit must be an integer") from None
    if not 1 <= number <= MAX_LIMIT:
        raise ValidationError(f"limit must be between 1 and {MAX_LIMIT}")
    return number


def encode_cursor(ring_id: str | None) -> str | None:
    if ring_id is None:
        return None
    return base64.urlsafe_b64encode(ring_id.encode("ascii")).rstrip(b"=").decode("ascii")


def decode_cursor(cursor: str | None) -> str | None:
    """The ring ID to continue after. Only a valid ULID is accepted, so a client can't point
    the query at another partition."""
    if not cursor:
        return None
    try:
        ring_id = base64.urlsafe_b64decode(cursor + "=" * (-len(cursor) % 4)).decode("ascii")
    except (binascii.Error, UnicodeDecodeError, ValueError):
        raise ValidationError("cursor is invalid") from None
    if not ULID_PATTERN.match(ring_id):
        raise ValidationError("cursor is invalid")
    return ring_id


# =============================================================================================
# API Gateway HTTP API (payload 2.0) requests and responses
# =============================================================================================

_JSON_HEADERS = {"Content-Type": "application/json"}


def json_response(status: int, body: object) -> dict:
    return {"statusCode": status, "headers": _JSON_HEADERS, "body": json.dumps(body)}


def error_response(status: int, message: str) -> dict:
    return json_response(status, {"error": message})


def caller_role(event: dict) -> str | None:
    """The role the Lambda authorizer put in the request context: ``device`` or ``app``."""
    try:
        return event["requestContext"]["authorizer"]["lambda"]["role"]
    except (KeyError, TypeError):
        return None


def require_role(event: dict, role: str) -> dict | None:
    """Return a 403 response if the caller doesn't have ``role``, otherwise ``None``.

    Every handler must call this: the authorizer result is cached per key for 300 s across all
    routes, so the authorizer alone can't stop the app key from reaching ``POST /ring``.
    """
    if caller_role(event) != role:
        return error_response(403, "forbidden")
    return None


def json_body(event: dict) -> dict:
    """The request body parsed as a JSON object. Raises ``ValidationError`` otherwise."""
    raw = event.get("body") or ""
    try:
        if event.get("isBase64Encoded"):
            raw = base64.b64decode(raw).decode("utf-8")
        body = json.loads(raw)
    except (ValueError, binascii.Error):
        raise ValidationError("body must be valid JSON") from None
    if not isinstance(body, dict):
        raise ValidationError("body must be a JSON object")
    return body


# =============================================================================================
# silent-ring-authorizer: Lambda REQUEST authorizer (FR-21, NFR-05)
#
# Payload format 2.0 with simple responses. Maps the x-api-key header to role "device" or
# "app"; handlers check the role. A request without the header is rejected by API Gateway with
# 401 before this function runs; a wrong key gets 403.
# =============================================================================================

_ROLE_SECRETS = (("device", "device-key"), ("app", "app-key"))


def role_for_key(supplied: str) -> str | None:
    if not supplied:
        return None
    supplied_bytes = supplied.encode()
    # Compare against every key, in constant time, so timing reveals nothing.
    matches = [
        role
        for role, secret in _ROLE_SECRETS
        if hmac.compare_digest(supplied_bytes, get_secret(secret).strip().encode())
    ]
    if len(matches) > 1:
        logger.error("device-key and app-key are identical in SSM; rejecting both")
        return None
    return matches[0] if matches else None


@logger.inject_lambda_context
def authorizer_handler(event: dict, context) -> dict:
    headers = event.get("headers") or {}
    role = role_for_key(headers.get("x-api-key", ""))
    if role is None:
        logger.warning("Rejected API key", routeKey=event.get("routeKey"))
        return {"isAuthorized": False}
    return {"isAuthorized": True, "context": {"role": role}}


# =============================================================================================
# silent-ring-ring: POST /ring from the ESP32 (FR-21 to FR-25, FR-32)
# =============================================================================================


def warm() -> None:
    """Answer a keep-alive ping by refreshing what a ring needs (design §3.3, NFR-01): the FCM
    secret and OAuth token, and a pooled DynamoDB connection. Failures are logged, not raised:
    the ping's real job is keeping the device's TLS connection open."""
    try:
        _service_account().access_token()
        list_devices()
    except Exception:
        logger.exception("Warm-up failed")


@logger.inject_lambda_context
@metrics.log_metrics
def ring_handler(event: dict, context) -> dict:
    started = time.monotonic()
    if denied := require_role(event, "device"):
        return denied
    try:
        body = json_body(event)
    except ValidationError as err:
        return error_response(400, str(err))
    if body.get("ping") is True:
        warm()
        return json_response(200, {"pong": True})
    try:
        source = required_str(body, "deviceId", 64)
        code = required_str(body, "code", 32)
        wifi_rssi = optional_int(body, "wifiRssi")
        uptime = optional_int(body, "uptime")
    except ValidationError as err:
        return error_response(400, str(err))

    now = now_ms()
    if not dedupe_lock(now, DEDUPE_WINDOW_MS):
        logger.info("Ring deduped", source=source, code=code)
        return json_response(200, {"deduped": True})

    ring_id = new_ulid(now)
    created_at = iso(now)
    ring: Ring = {
        "pk": RING_PK,
        "sk": ring_id,
        "ringId": ring_id,
        "createdAt": created_at,
        "status": "ringing",
        "source": source,
        "code": code,
        "expiresAt": now // 1000 + RING_RETENTION_DAYS * 86_400,
    }
    if wifi_rssi is not None:
        ring["wifiRssi"] = wifi_rssi
    if uptime is not None:
        ring["uptime"] = uptime
    put_ring(ring)

    counts = send_to_all({"type": "ring", "ringId": ring_id, "ts": created_at})
    latency_ms = round((time.monotonic() - started) * 1000)
    logger.info("Ring sent", ringId=ring_id, latencyMs=latency_ms, **counts)
    return json_response(
        200,
        {"ringId": ring_id, "deduped": False, "sent": counts["sent"], "failed": counts["failed"]},
    )


# =============================================================================================
# silent-ring-devices: POST /devices and DELETE /devices/{deviceId} (FR-27, FR-28)
# =============================================================================================

devices_api = APIGatewayHttpResolver()


@devices_api.post("/devices")
def register_device() -> dict:
    body = json_body(devices_api.current_event.raw_event)
    device_id = valid_uuid(body.get("deviceId"), "deviceId")
    put_device(
        device_id=device_id,
        token=required_str(body, "token", 4096),
        name=valid_name(body.get("name")),
        mode=valid_mode(body.get("mode")),
        platform=optional_str(body, "platform", 20) or "android",
        app_version=optional_str(body, "appVersion", 32),
        now_iso=iso(now_ms()),
    )
    logger.info("Device registered", deviceId=device_id)
    return {"ok": True}


@devices_api.delete("/devices/<deviceId>")
def unregister_device(deviceId: str) -> Response:
    device_id = valid_uuid(deviceId, "deviceId")
    delete_device(device_id)
    logger.info("Device unregistered", deviceId=device_id)
    return Response(status_code=204)


@devices_api.exception_handler(ValidationError)
def _bad_device_request(err: ValidationError) -> Response:
    return Response(
        status_code=400,
        content_type=content_types.APPLICATION_JSON,
        body={"error": str(err)},
    )


@logger.inject_lambda_context
def devices_handler(event: dict, context) -> dict:
    if denied := require_role(event, "app"):
        return denied
    return devices_api.resolve(event, context)


# =============================================================================================
# silent-ring-rings: GET /rings?limit=50&cursor=... ring history, newest first (FR-29)
# =============================================================================================

_PUBLIC_RING_FIELDS = ("ringId", "createdAt", "status", "ackByName", "ackAt")


@logger.inject_lambda_context
def rings_handler(event: dict, context) -> dict:
    if denied := require_role(event, "app"):
        return denied
    params = event.get("queryStringParameters") or {}
    try:
        limit = valid_limit(params.get("limit"))
        after = decode_cursor(params.get("cursor"))
    except ValidationError as err:
        return error_response(400, str(err))

    items, last = list_rings(limit, after)
    return json_response(
        200,
        {
            "items": [{k: item[k] for k in _PUBLIC_RING_FIELDS if k in item} for item in items],
            "nextCursor": encode_cursor(last),
        },
    )


# =============================================================================================
# silent-ring-ack: POST /rings/{ringId}/ack (FR-30, FR-31)
# =============================================================================================


@logger.inject_lambda_context
@metrics.log_metrics
def ack_handler(event: dict, context) -> dict:
    if denied := require_role(event, "app"):
        return denied
    try:
        ring_id = valid_ring_id((event.get("pathParameters") or {}).get("ringId"))
        body = json_body(event)
        device_id = valid_uuid(body.get("deviceId"), "deviceId")
        name = valid_name(body.get("name"))
    except ValidationError as err:
        return error_response(400, str(err))

    result = ack_ring(ring_id, device_id, name, iso(now_ms()))
    if result is None:
        return error_response(404, "ring not found")
    ring, already_acked = result

    if already_acked:
        logger.info("Ring already acked", ringId=ring_id, ackByName=ring.get("ackByName"))
    else:
        # Tell every other phone to stop its alarm and show "Seen by <name>".
        send_to_all(
            {"type": "ack", "ringId": ring_id, "ackByName": name, "ts": ring["ackAt"]},
            exclude_device_id=device_id,
        )
    return json_response(
        200,
        {
            "ringId": ring_id,
            "status": ring["status"],
            "ackByName": ring.get("ackByName"),
            "ackAt": ring.get("ackAt"),
            "alreadyAcked": already_acked,
        },
    )


# =============================================================================================
# Entry point for all five functions: lambda_function.lambda_handler (the console default)
#
# API Gateway's authorizer events carry "type": "REQUEST"; route events carry the routeKey of
# the route that matched, which must equal the route created in API Gateway.
# =============================================================================================

_ROUTES = {
    "POST /ring": ring_handler,
    "POST /devices": devices_handler,
    "DELETE /devices/{deviceId}": devices_handler,
    "GET /rings": rings_handler,
    "POST /rings/{ringId}/ack": ack_handler,
}


def lambda_handler(event: dict, context) -> dict:
    if event.get("type") == "REQUEST":
        return authorizer_handler(event, context)
    handler = _ROUTES.get(event.get("routeKey", ""))
    if handler is None:
        logger.warning("No handler for route", routeKey=event.get("routeKey"))
        return error_response(404, "not found")
    return handler(event, context)
