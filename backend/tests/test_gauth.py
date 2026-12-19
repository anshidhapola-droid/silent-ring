import base64
import json

import pytest
from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding

import lambda_function as lf
from conftest import TOKEN_URI

SCOPE = "https://www.googleapis.com/auth/firebase.messaging"


def _b64url_decode(part: str) -> bytes:
    return base64.urlsafe_b64decode(part + "=" * (-len(part) % 4))


def _verify(rsa_key, message: bytes, signature: bytes) -> None:
    rsa_key.public_key().verify(signature, message, padding.PKCS1v15(), hashes.SHA256())


@pytest.mark.parametrize(
    "fmt", [serialization.PrivateFormat.PKCS8, serialization.PrivateFormat.TraditionalOpenSSL]
)
def test_signature_verifies_with_cryptography(rsa_key, fmt):
    pem = rsa_key.private_bytes(
        serialization.Encoding.PEM, fmt, serialization.NoEncryption()
    ).decode()
    key = lf.load_private_key(pem)
    assert key.n == rsa_key.public_key().public_numbers().n

    for message in (b"", b"hello", b"x" * 10_000):
        _verify(rsa_key, message, lf.rs256_sign(key, message))


def test_tampered_message_fails_verification(rsa_key, service_account):
    key = lf.load_private_key(service_account["private_key"])
    signature = lf.rs256_sign(key, b"hello")
    with pytest.raises(InvalidSignature):
        _verify(rsa_key, b"hellO", signature)


@pytest.mark.parametrize(
    "pem",
    [
        "",
        "not a key",
        "-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----",
        "-----BEGIN EC PRIVATE KEY-----\nAAAA\n-----END EC PRIVATE KEY-----",
    ],
)
def test_rejects_bad_keys(pem):
    with pytest.raises(ValueError):
        lf.load_private_key(pem)


def test_access_token_jwt_and_caching(google, rsa_key, service_account):
    account = lf.ServiceAccount(service_account, SCOPE)
    assert account.access_token() == "ya29.test"
    assert account.access_token() == "ya29.test"
    assert len(google.token_requests) == 1, "the token is cached"

    form = google.token_requests[0]
    assert form["grant_type"] == "urn:ietf:params:oauth:grant-type:jwt-bearer"
    header_b64, claims_b64, sig_b64 = form["assertion"].split(".")
    header = json.loads(_b64url_decode(header_b64))
    claims = json.loads(_b64url_decode(claims_b64))
    assert header == {"alg": "RS256", "typ": "JWT", "kid": "key-1"}
    assert claims["iss"] == service_account["client_email"]
    assert claims["aud"] == TOKEN_URI
    assert claims["scope"] == SCOPE
    assert claims["exp"] - claims["iat"] == 3600
    _verify(rsa_key, f"{header_b64}.{claims_b64}".encode(), _b64url_decode(sig_b64))


def test_invalidate_and_expiry_refresh(google, service_account):
    account = lf.ServiceAccount(service_account, SCOPE)
    account.access_token()
    account.invalidate()
    account.access_token()
    assert len(google.token_requests) == 2

    # Within REFRESH_MARGIN_S of expiry, a new token is fetched.
    google.token_reply = (200, {"access_token": "ya29.short", "expires_in": 60})
    account.invalidate()
    account.access_token()
    assert account.access_token() == "ya29.short"
    assert len(google.token_requests) == 4


def test_token_endpoint_error(google, service_account):
    google.token_reply = (400, {"error": "invalid_grant", "error_description": "Invalid JWT"})
    with pytest.raises(lf.TokenError, match="invalid_grant"):
        lf.ServiceAccount(service_account, SCOPE).access_token()
