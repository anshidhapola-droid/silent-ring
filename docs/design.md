# Silent Ring — Design

See [requirements.md](requirements.md) for the requirement IDs referenced here.

## 1. Architecture overview

```
[Doorbell button] ~~433.92 MHz OOK~~> [Original chime]                    (unchanged)
          \
           ~~> [RXB12 receiver] -> [ESP32] --HTTPS POST /ring (x-api-key: DEVICE_KEY)--+
                                                                                       v
[Flutter app] --POST /devices, GET /rings, POST /rings/{id}/ack (x-api-key: APP_KEY)--> [API Gateway HTTP API]
     ^                                                                                 |  Lambda authorizer
     |                                                                                 v
     |                                                              [Lambda: ring | devices | rings | ack]
     |                                                                  |                    |
     |                                               [DynamoDB: rings + devices]             | stdlib urllib + RS256 JWT
     |                                                                                       | FCM HTTP v1, one call per token
     +---------------- FCM (high-priority data message) <---- [Firebase Cloud Messaging] <---+
```

### Components

| Component | Technology | Responsibility |
|-----------|------------|----------------|
| Device | ESP32 + RXB12 receiver, PlatformIO / Arduino | Decode the RF signal, match learned codes, call `POST /ring` |
| API | API Gateway HTTP API + Lambda authorizer | HTTPS entry point, key check, throttling |
| Functions | AWS Lambda, **Python 3.13**, arm64, Powertools for AWS Lambda (Python) | Business logic |
| Storage | DynamoDB (on-demand, single table, TTL) | Rings, devices, dedupe lock |
| Secrets | SSM Parameter Store (SecureString) | Firebase service account, device key, app key |
| Push | Firebase Cloud Messaging HTTP v1 REST API, called directly with the Python standard library (`urllib`, plus a built-in RS256 signer for the Google OAuth token) | Delivery to Android phones |
| App | Flutter (Android) | Registration, alerting, acknowledgement, history |
| Provisioning | Manual, in the AWS and Firebase consoles (no IaC) | Every resource is created by hand from `docs/aws-setup.md` and `docs/firebase-setup.md`. Lambda code is one Python file, pasted into the Lambda console code editor. |

### Key design decisions

| Decision | Choice | Reason |
|----------|--------|--------|
| Compute | Lambda, On-Demand | A few events a day and idle otherwise, so it scales to zero and costs nothing. Every request is a short handler. |
| API type | HTTP API (not REST API) | About 70% cheaper and lower latency. REST-only features (usage plans, WAF, request validation) aren't needed. |
| Push path | Lambda → FCM directly | The user's choice. No SNS layer, and the Firebase project stays on the free plan. |
| Lambda language | Python 3.13 | The user's choice. |
| FCM client | Standard library only: `urllib` calls the FCM v1 REST API and the Google OAuth token endpoint, and `lambda_function.py` signs the service-account JWT (RS256) itself. No `firebase-admin`, `google-auth` or `requests`. | The user's choice (2026-10-02): no dependencies that need bundling or a layer, so the code can be pasted into the console. `firebase-admin` pulls in `grpcio` (60 MB or more), and `google-auth` 2.50+ requires the native `cryptography` package (the bundle grew to about 26 MB). A few phones only need a few HTTPS calls per ring, and the OAuth flow is one signed JWT an hour. The whole backend is one file of about 1,000 lines. The tests check the signer against `cryptography` (a dev-only dependency). |
| Lambda utilities | Powertools for AWS Lambda (Python) v3, from the AWS-managed public layer | Structured logging, Embedded Metric Format metrics, cached SSM parameters and API routing, with nothing extra to package. |
| FCM targeting | Per-token multicast (not FCM topics) | DynamoDB is the single source of truth for registered phones. Unregistering takes effect immediately, an ack can exclude the sender, and every send can be counted. |
| Message type | Data-only (no `notification` block) | The app decides how to present it: full alarm or normal, depending on the phone's own mode. |
| Message TTL | 60 s | A late doorbell alert is useless (FR-25). |
| Ring IDs | ULID | Sorts by time, so the ID can be the DynamoDB sort key and no extra lookup item is needed. |
| Provisioning | Manual console setup, no SAM / CloudFormation / CDK / Terraform | The user's choice. There are only a handful of resources, and the user creates and owns each one. The setup checklists make it repeatable. |
| Region | ap-southeast-2 (Sydney) | The user's choice (2026-10-03); all resources were created there. Every resource must be in this region. The extra round trip from India (about 0.1–0.2 s) is well within NFR-01. |

## 2. Hardware design

### 2.1 Parts

| Part | Notes |
|------|-------|
| ESP32-DevKitC clone, 38-pin | ESP-WROOM-32, CP2102 USB-UART, micro-USB, onboard 3.3 V regulator, BOOT (GPIO 0) and RST (EN) buttons. PlatformIO board: `esp32dev`. |
| RXB12-style 433 MHz superheterodyne receiver | Red PCB, 8-pin ASK decoder IC, 434 MHz reference. |
| Antenna | 17.3 cm solid-core wire, a quarter wavelength at 433.92 MHz. |
| 5 V USB charger + micro-USB cable | Placed indoors within about 10 m of the doorbell button. |
| Jumper wires | — |
| Optional: 10 kΩ + 20 kΩ resistors | Voltage divider, only needed if the receiver is powered from 5 V. |
| Optional: LED + 330 Ω resistor | Only if the board has no user LED on GPIO 2. |

### 2.2 Board notes

- Windows needs the **Silicon Labs CP210x VCP driver** for the COM port to appear.
- If an upload stalls at "Connecting…", hold **BOOT** until it starts.
- Pin labels on this board:
  - `V5`: 5 V in/out
  - `3V3`: 3.3 V out
  - `SP`/`SN`: GPIO 36/39, input only
  - `SD0–SD3`, `CMD`, `CLK`: internal flash pins, **never use**
- Many 38-pin clones have only a power LED. Check GPIO 2 at bring-up.

### 2.3 Wiring

Check the pin labels printed on the receiver first. RXB-style modules usually have **GND, DATA, DATA, VCC** on one end and **VCC, GND, GND, ANT** on the other.

All ESP32 connections are on the board's **left header**. Counting from the antenna end of the board:

| Receiver pin | ESP32 pin | Left-header position |
|--------------|-----------|----------------------|
| VCC | `3V3` | 1 |
| DATA (either) | `G27` | 11 |
| GND | `GND` | 14 (between G12 and G13) |
| ANT | 17.3 cm wire, straight and vertical, away from the ESP32's PCB antenna | — |

**If range is poor at 3.3 V:**
1. Power the receiver from `V5` (position 19).
2. Add a divider on DATA so the ESP32 input never exceeds 3.3 V:

```
Receiver DATA ──[10 kΩ]──┬── G27
                         └──[20 kΩ]── GND
```

**Pins to avoid:**
- `G0`, `G2`, `G5`, `G12`, `G15`: strapping pins. G12 high at boot can stop the board from starting.
- `SD0–SD3`, `CMD`, `CLK`: wired to flash.
- `TXD`/`RXD`: the serial log.

### 2.4 RF signal discovery

Most cheap 433 MHz doorbells send an **EV1527 / PT2262-style** fixed code: 24 bits of OOK, repeated 10–20 times per press.

1. Flash the sniffer build (`pio run -e sniffer -t upload`), which uses `rc-switch` and prints `value / bitlength / protocol / pulse length`.
2. Press the doorbell 5–10 times. The same value should appear every time.
3. If nothing decodes, flash the raw pulse-timing logger and match against the captured timing pattern instead.

## 3. Firmware design (`firmware/`)

### 3.1 Stack
- PlatformIO, Arduino framework, board `esp32dev`.
- Libraries:
  - `sui77/rc-switch`
  - `bblanchon/ArduinoJson`
  - built-in: `WiFi`, `WiFiClientSecure`, `HTTPClient`, `Preferences`

### 3.2 Modules

| File | Responsibility |
|------|----------------|
| `include/config.h` | Not in git; copy it from `config.example.h`. Holds: <br>- `WIFI_SSID`, `WIFI_PASS` <br>- `API_BASE_URL`, `DEVICE_KEY`, `DEVICE_ID` <br>- `DOORBELL_CODE` (10509090), `DOORBELL_BITS` (24): the captured doorbell code, accepted without learning <br>- `RF_PIN` (27), `LED_PIN` (2) <br>- `ROOT_CA` (Amazon Root CA 1) |
| `src/silentring.h` | Shared declarations for all modules. Includes `config.h` and fails the build with a clear message if it's missing. (Not named `wifi.h`, which would clash with `<WiFi.h>` on Windows.) |
| `src/main.cpp` | `setup()` / `loop()`. Calls each module's tick function. Never blocks for long. |
| `src/rf.cpp` | Starts rc-switch on `RF_PIN`. On each decoded code: logs it, checks learn mode, matches against learned codes, applies the 10 s cooldown, and queues a ring event. In learn mode a code is accepted only after 2 identical frames within 1 s (filters receiver noise), and the cooldown starts so the same press doesn't ring. |
| `src/learn.cpp` | Watches GPIO 0 (BOOT). A 3 s hold enters learn mode for 30 s. The next decoded code is saved to NVS (`Preferences`, namespace `silentring`, up to 4 codes; when full, the oldest is replaced). Codes match on value + bit length. The built-in `DOORBELL_CODE` from `config.h` always matches as well, so the captured doorbell works without learning (added 2026-10-03 at the user's request). |
| `src/notify.cpp` | Sends the queued ring as `POST {API_BASE_URL}/ring` over TLS, on one HTTPS connection that it keeps open (HTTP keep-alive) so a ring doesn't pay a 1–3 s TLS handshake (NFR-01). Between rings it reopens the connection as soon as it drops, and sends a ping (§3.3) after 60 s without traffic. If a ring fails on the kept-open connection, it resends at once on a new one (server dedupe makes a double send harmless). Then it retries 3× with backoff (1 s, 2 s, 4 s) and keeps the event queued until it succeeds or the queue fills (size 5). Runs in its own FreeRTOS task so a slow TLS handshake doesn't block `loop()`. After all attempts fail it waits 30 s and starts again. A 4xx other than 429 drops the event (retrying can't help). If the queue is full, the oldest ring is dropped. |
| `src/wifi.cpp` | Connects, reconnects automatically, and calls `ESP.restart()` after 5 minutes disconnected. |
| `src/led.cpp` | LED patterns: <br>- solid: Wi-Fi OK <br>- slow blink: Wi-Fi down <br>- fast blink: learn mode <br>- one flash: ring sent |
| `sniffer/sniffer.cpp` | Separate PlatformIO environment, `[env:sniffer]`, that shares `include/` and the libraries. It only prints decoded codes, plus raw pulse timings when built with `-DRAW_CAPTURE`. |

### 3.3 Ring request

```http
POST /ring
x-api-key: <DEVICE_KEY>
Content-Type: application/json

{"deviceId":"esp32-front-door","code":"5592405","wifiRssi":-61,"uptime":123456}
```

`code` is the decoded value as a decimal string. `uptime` is seconds since boot.

**Keep-alive ping** (added 2026-10-17, NFR-01). After 60 s without traffic the device sends `{"deviceId":"esp32-front-door","ping":true}` to the same route on its kept-open connection. One request keeps four things warm: the TLS connection, the authorizer cache, the `silent-ring-ring` container, and that container's FCM secret, OAuth token and DynamoDB connection. A ring then costs one round trip plus a warm Lambda instead of a handshake and cold starts. About 43k pings a month, a few cents. A ping never creates a ring or takes the dedupe lock. Measured on 2026-10-17 from the dev Mac: `silent-ring-api` kept an idle keep-alive connection open for the full 30-minute test, so API Gateway doesn't limit the interval. 60 s was kept to stay inside home-router/ISP NAT timeouts and Lambda's idle container lifetime, neither of which is published. The TLS handshake alone took 719 ms from a laptop, more on the ESP32.

### 3.4 Device state machine

```
BOOT → CONNECTING_WIFI → READY ⇄ (code matched) → SENDING → READY
                  ↑            ↘ (BOOT held 3 s) → LEARNING → (code saved / 30 s timeout) → READY
                  └── (Wi-Fi lost) ── READY
```

## 4. Backend design (`backend/`)

### 4.1 Resources (created by hand in the AWS console)

There is no IaC. The user creates each resource in the console by following `docs/aws-setup.md`, which turns this table into click-by-click steps. The short names in the first column (`RingFn` etc.) are used throughout these docs; the console name is what gets typed in AWS.

| Resource | Console name | Type | Configuration |
|----------|--------------|------|---------------|
| `HttpApi` | `silent-ring-api` | API Gateway HTTP API | `$default` stage with auto-deploy. Default route throttling 5 rps, burst 10. Access logs to the CloudWatch log group `/aws/apigateway/silent-ring-api`. `KeyAuthorizer` is attached to **every route**; HTTP APIs have no API-wide default authorizer. |
| `KeyAuthorizer` | `silent-ring-key-authorizer` | Lambda REQUEST authorizer | Payload format 2.0. Simple responses on. Identity source `$request.header.x-api-key`. Result cache 3600 s (the maximum; was 300 s until 2026-10-17). With a ping every 60 s, a ring lands on an expired cache entry, and pays an authorizer cold start, only about 1.7 % of the time instead of about 20 %. |
| `AuthorizerFn` | `silent-ring-authorizer` | Lambda | Compares the header against the device key and app key from SSM. Returns `{isAuthorized, context: {role}}`. |
| `RingFn` | `silent-ring-ring` | Lambda | `POST /ring` |
| `DevicesFn` | `silent-ring-devices` | Lambda | `POST /devices`, `DELETE /devices/{deviceId}` |
| `RingsFn` | `silent-ring-rings` | Lambda | `GET /rings` |
| `AckFn` | `silent-ring-ack` | Lambda | `POST /rings/{ringId}/ack` |
| `Table` | `silent-ring` | DynamoDB table | On-demand. Keys `pk` (S) and `sk` (S). TTL on `expiresAt`. Point-in-time recovery on. |

**Settings shared by all five functions:**
- Runtime Python 3.13, architecture arm64, 512 MB memory, 10 s timeout.
- Code: the same single file, `backend/src/lambda_function.py`, pasted into each function's console code editor as `lambda_function.py` (replacing the sample code), then **Deploy**. No zip is uploaded. All five keep the console-default handler **`lambda_function.lambda_handler`**, so no handler needs to be configured. It sends authorizer events (`"type": "REQUEST"`) to `authorizer_handler`, and route events by `routeKey` to `ring_handler`, `devices_handler`, `rings_handler` or `ack_handler`. An unknown route gets 404.
- Layer: the AWS-managed Powertools layer `AWSLambdaPowertoolsPythonV3-python313-arm64`, attached by hand (`arn:aws:lambda:ap-southeast-2:017000801446:layer:AWSLambdaPowertoolsPythonV3-python313-arm64:<version>`). Use the latest version from the Powertools docs. Powertools is not part of the pasted code.
- No VPC, so the functions reach FCM over the internet without a NAT gateway.
- Environment variables:
  - `TABLE_NAME=silent-ring`
  - `SSM_PREFIX=/silent-ring`
  - `POWERTOOLS_SERVICE_NAME=silent-ring`
  - `POWERTOOLS_METRICS_NAMESPACE=SilentRing`
- **No packaging:** the functions have **no third-party runtime dependencies**. They use the standard library, `boto3` (included in the Lambda runtime) and Powertools (the managed layer), which is what makes pasting a single file possible. Adding any other package would bring back a zip or a layer, so don't.

**IAM, least privilege per function.** Each function gets its own role, `silent-ring-<function>-role` (e.g. `silent-ring-ring-role`), with the managed policy `AWSLambdaBasicExecutionRole` for CloudWatch Logs plus an inline policy with the permissions below. When attaching the authorizer and the route integrations in the API Gateway console, let it add the permission for API Gateway to invoke each function.

| Function | Permissions |
|----------|-------------|
| `AuthorizerFn` | `ssm:GetParameter` on `device-key` and `app-key` |
| `RingFn` | DynamoDB `PutItem`, `Query`, `DeleteItem` on the table; `ssm:GetParameter` on `fcm-service-account` |
| `DevicesFn` | DynamoDB `UpdateItem`, `DeleteItem` (registration is an upsert that keeps the original `registeredAt`) |
| `RingsFn` | DynamoDB `Query` |
| `AckFn` | DynamoDB `UpdateItem`, `Query`, `DeleteItem`; `ssm:GetParameter` on `fcm-service-account` |

All `ssm:GetParameter` permissions also include `kms:Decrypt` on the AWS-managed `aws/ssm` key.

### 4.2 Secrets (SSM Parameter Store, SecureString, Standard tier)

| Parameter | Contents |
|-----------|----------|
| `/silent-ring/fcm-service-account` | Firebase service-account JSON (about 2.3 KB, within the 4 KB limit) |
| `/silent-ring/device-key` | Random 32-byte hex string, used by the ESP32 |
| `/silent-ring/app-key` | Random 32-byte hex string, used by the app |

Functions read the parameters once per cold start, with `WithDecryption: true`, and cache them in module scope.

### 4.3 DynamoDB single-table layout

| Entity | `pk` | `sk` | Attributes |
|--------|------|------|------------|
| Ring | `RING` | `<ringId>` (ULID) | `ringId`, `createdAt` (ISO 8601), `status` (`ringing` \| `acked`), `ackByDeviceId`, `ackByName`, `ackAt`, `source`, `code`, `expiresAt` (epoch s, +90 d) |
| Device | `DEVICE` | `<deviceId>` | `token`, `name`, `mode` (`alarm` \| `normal`), `platform`, `appVersion`, `registeredAt`, `lastSeen` |
| Dedupe lock | `LOCK` | `LAST_RING` | `lastAt` (epoch ms) |

**Access patterns:**
- **Ring history:** `Query pk=RING`, `ScanIndexForward=false`, `Limit=n`, with `ExclusiveStartKey` as the cursor.
- **All devices:** `Query pk=DEVICE`. The number of devices is small, at most dozens.
- **Ack:** `UpdateItem pk=RING, sk=<ringId>` with the condition `#status = :ringing`.
- **Dedupe:** `PutItem pk=LOCK, sk=LAST_RING` with the condition `attribute_not_exists(pk) OR lastAt < :cutoff`.

### 4.4 API contract

All requests and responses are JSON. Every request needs the `x-api-key` header.

| Key | Allowed routes |
|-----|----------------|
| Device key | `POST /ring` |
| App key | `POST /devices`, `DELETE /devices/{deviceId}`, `GET /rings`, `POST /rings/{ringId}/ack` |

A wrong key, or a key with the wrong role, gets **403**. A request with no `x-api-key` header gets **401**: the header is the identity source, so API Gateway rejects the request without invoking the authorizer.

#### `POST /ring` (device)
Request:
```json
{ "deviceId": "esp32-front-door", "code": "5592405", "wifiRssi": -61, "uptime": 123456 }
```
Responses:
- `200 {"ringId":"01J...","deduped":false,"sent":3,"failed":0}`
- `200 {"deduped":true}`: within 10 s of the previous ring.
- `200 {"pong":true}`: the body was `{"ping": true}` (§3.3). Only refreshes caches; no ring, no push.
- `400 {"error":"..."}`: invalid body.

#### `POST /devices` (app)
Request:
```json
{ "deviceId": "8f1c...uuid", "token": "<fcm token>", "name": "Grandma", "mode": "alarm", "platform": "android", "appVersion": "1.0.0" }
```
Validation:
- `deviceId` must be a UUID.
- `name` is 1–30 characters.
- `mode` is `alarm` or `normal`.

Responses:
- `200 {"ok":true}`
- `400`

#### `DELETE /devices/{deviceId}` (app)
- `204`

#### `GET /rings?limit=50&cursor=<opaque>` (app)
- `limit` defaults to 50, maximum 100.
- Response `200`:
```json
{
  "items": [
    { "ringId": "01J...", "createdAt": "2026-10-02T10:15:03.120Z", "status": "acked", "ackByName": "Grandma", "ackAt": "2026-10-02T10:15:09.800Z" }
  ],
  "nextCursor": "eyJ..." 
}
```

#### `POST /rings/{ringId}/ack` (app)
Request:
```json
{ "deviceId": "8f1c...uuid", "name": "Grandma" }
```
Responses:
- `200 {"ringId":"01J...","status":"acked","ackByName":"Grandma","ackAt":"...","alreadyAcked":false}`. If someone else acknowledged first, `alreadyAcked` is `true` and `ackByName` is the first acknowledger.
- `404`: ring not found.

### 4.5 Push messages (FCM)

Each phone gets one `POST https://fcm.googleapis.com/v1/projects/{project_id}/messages:send`, authenticated with an OAuth token for the `https://www.googleapis.com/auth/firebase.messaging` scope.

The message is data-only, and every value is a string, as FCM requires.

```json
{
  "message": {
    "token": "<device fcm token>",
    "data": { "type": "ring", "ringId": "01J...", "ts": "2026-10-02T10:15:03.120Z" },
    "android": { "priority": "HIGH", "ttl": "60s" }
  }
}
```
```json
{ "message": { "token": "...", "data": { "type": "ack", "ringId": "01J...", "ackByName": "Grandma", "ts": "..." }, "android": { "priority": "HIGH", "ttl": "60s" } } }
```

**Token pruning:** delete the device item when FCM returns either of:
- HTTP 404 with error code `UNREGISTERED`
- HTTP 400 `INVALID_ARGUMENT` whose field violation is `message.token`

Any other error is logged and counted in `FcmFailures`, but the device is kept.

### 4.6 Code structure (`backend/src/lambda_function.py`)

All five functions live in one self-contained file, so it can be pasted into the console. It's split into sections:

| Section | Responsibility |
|---------|----------------|
| Configuration | Environment variables and the fixed tunables (10 s dedupe, 90-day retention, 60 s FCM TTL). `get_secret(name)` wraps Powertools `parameters.get_parameter(f"{SSM_PREFIX}/{name}", decrypt=True, max_age=300)`. Secrets are cached in memory per container and re-read after 5 minutes, so a rotated key takes effect without a redeploy. One shared Powertools `logger` and `metrics`. |
| Data shapes | `TypedDict`s for `Ring`, `Device` and `PushData` |
| Time and ring IDs | `now_ms()` and `iso(ms)` (ISO 8601 UTC with milliseconds); `new_ulid(ms)` (48-bit timestamp + 80 random bits, Crockford base32) and `ULID_PATTERN` |
| HTTPS client | `http_post(url, body, headers, timeout)`: a minimal HTTPS POST on `urllib` that returns 4xx/5xx replies instead of raising |
| Google OAuth | Service-account OAuth on the standard library. It parses the PKCS#8 private key and signs the JWT-bearer assertion with RS256 (RSASSA-PKCS1-v1_5 + SHA-256, using CRT, with a self-check). `ServiceAccount` exchanges the assertion at `token_uri` and caches the access token until 5 minutes before it expires. Thread-safe. |
| DynamoDB | A cached `boto3.resource("dynamodb").Table(TABLE_NAME)`, created once per container, plus `dedupe_lock`, `put_ring`, `get_ring`, `list_rings`, `ack_ring`, `list_devices`, `put_device`, `delete_device`. `get_ring` uses `Query`, so no role needs `GetItem`. |
| FCM | - **`_service_account()`:** reads `/silent-ring/fcm-service-account` and builds a `ServiceAccount` for the `firebase.messaging` scope once per container. It's rebuilt only if the SSM value changes. A 401 from FCM drops the cached OAuth token. <br>- **`send_to_all(data, exclude_device_id=None)`:** <br>&nbsp;&nbsp;1. Lists the devices. <br>&nbsp;&nbsp;2. Sends one request per token in parallel (`ThreadPoolExecutor`, max 10 workers, 5 s timeout each). <br>&nbsp;&nbsp;3. Deletes dead tokens. The delete only goes through if the stored token still matches, so a phone that re-registered in the meantime is kept. <br>&nbsp;&nbsp;4. Logs `{sent, failed, pruned}` and adds the `FcmFailures` metric. <br>&nbsp;&nbsp;5. Returns the counts. |
| Validation | Small hand-written validators (`valid_uuid`, `valid_name` 1–30, `valid_mode`, `valid_ring_id`, `valid_limit`, cursor encode/decode). This avoids a `pydantic` dependency. |
| Requests and responses | JSON response helpers, `json_body`, and `require_role(event, "device" \| "app")`, which reads `event["requestContext"]["authorizer"]["lambda"]["role"]` |
| Handlers | `lambda_handler` (the entry point for all five functions, which dispatches as described in §4.1), then `authorizer_handler`, `ring_handler`, `devices_handler`, `rings_handler`, `ack_handler`. Each is decorated with Powertools `@logger.inject_lambda_context` and, where metrics are emitted, `@metrics.log_metrics`. `devices_handler` uses Powertools `APIGatewayHttpResolver` (`devices_api`) to route `POST /devices` and `DELETE /devices/<deviceId>` inside one function. |

Every function loads the whole file, but each only uses its own handler's code paths, and its IAM role still limits what it can touch. Nothing expensive runs at import time: the table, secrets and OAuth token are all created on first use.

### 4.7 Sequence: doorbell ring

```mermaid
sequenceDiagram
  participant B as Doorbell button
  participant E as ESP32
  participant A as API Gateway
  participant R as RingFn
  participant D as DynamoDB
  participant F as FCM
  participant P as Phones
  B->>E: 433 MHz code (x10-20)
  E->>E: match learned code, 10 s cooldown
  E->>A: POST /ring (device key)
  A->>R: invoke (role=device)
  R->>D: conditional put LOCK (dedupe)
  R->>D: put RING (status=ringing)
  R->>D: query DEVICE tokens
  R->>F: messages:send per token (type=ring)
  F-->>R: per-token results
  R->>D: delete invalid tokens
  R-->>E: 200 {ringId, sent, failed}
  F->>P: high-priority data message
  P->>P: full alarm or normal notification
```

### 4.8 Sequence: acknowledge

```mermaid
sequenceDiagram
  participant P1 as Elder's phone
  participant A as API Gateway
  participant K as AckFn
  participant D as DynamoDB
  participant F as FCM
  participant P2 as Other phones
  P1->>P1: stop sound/vibration
  P1->>A: POST /rings/{id}/ack (app key)
  A->>K: invoke
  K->>D: update RING if status=ringing
  K->>F: multicast type=ack (exclude P1)
  K-->>P1: 200 {status: acked}
  F->>P2: ack data message
  P2->>P2: cancel alarm, show "Seen by Grandma"
```

### 4.9 Project layout

```
backend/
  pyproject.toml            pytest + ruff config
  requirements-dev.txt      pytest, moto[dynamodb,ssm], boto3, aws-lambda-powertools, cryptography (test-only), ruff
  src/
    lambda_function.py      all five functions; pasted as-is into each function's console editor
  events/                   sample API Gateway HTTP API events, used by the tests
  tests/
    conftest.py             moto DynamoDB table + SSM parameters, env vars, a throwaway service account, a fake Google/FCM endpoint
    test_{authorizer,ring,devices,rings,ack,fcm,gauth}.py   (OAuth and FCM HTTP faked by patching `lambda_function.http_post`)
```

**Local setup:** `py -3.13 -m venv .venv`, then `.venv\Scripts\activate`, then `pip install -r requirements-dev.txt`.

**Test:** `pytest`, and `ruff check .`

**Deploy (manual):**
1. First time only: create every resource from `docs/aws-setup.md`.
2. For each of the five functions, open it in the Lambda console, select all the text in `lambda_function.py` in the code editor, paste the whole of `backend/src/lambda_function.py`, and click **Deploy**.
3. Every code change means pasting into all five again, so they stay on the same version.

The API's **invoke URL** (API Gateway console → `silent-ring-api` → Stages → `$default`) goes into the firmware config and the app build.

## 5. Mobile app design (`app/`)

### 5.1 Stack and packages

| Package | Purpose |
|---------|---------|
| `firebase_core`, `firebase_messaging` | FCM token and receiving messages |
| `flutter_local_notifications` | Notification channels, full-screen intent, alarm audio |
| `http` | API calls |
| `shared_preferences` | `deviceId`, name, mode, onboarding state |
| `uuid` | Generating the `deviceId` |
| `vibration` | Vibration patterns on the alert screen |
| `wakelock_plus` | Keep the screen on during an alert |
| `permission_handler` | Notification permission |
| `package_info_plus` | App version for registration and Settings → About |
| `intl` | Time formatting |

The settings openers that need fallbacks (full-screen intent, Samsung Device Care) and the `canUseFullScreenIntent()` check live in a small method channel in `MainActivity.kt` (`com.silentring.app/system`), so `android_intent_plus` isn't used: it can't fall back when a Samsung component is missing on a given One UI version. `wakelock_plus` is pinned below 1.8.1, which needs `dbus` 0.8 and conflicts with `flutter_local_notifications` 22.

**Project creation:** `flutter create --org com.silentring --project-name silent_ring --platforms=android app`. The generated `app/android/` folder is the native Android shell that Gradle builds into the APK; it is not a separate app. It holds the manifest, Gradle config, `google-services.json`, `res/raw/doorbell_alarm_7s.wav` (generated by `scripts/make_alarm_sound.py`) and icons. All app logic is Dart in `app/lib/`.

**Config:** the API URL and app key are constants in `lib/app_secrets.dart`, which is git-ignored and copied from `app_secrets.example.dart`. `lib/config.dart` reads them, and `--dart-define=API_BASE_URL=...` / `APP_KEY=...` override them for a single build. The Android package is `com.silentring.app`, and `google-services.json` lives in `android/app/` (not in git).

### 5.2 Code layout

```
app/lib/
  main.dart                 Firebase init, background handler registration, router
  config.dart               API_BASE_URL, APP_KEY
  router.dart               /onboarding, /home, /alert, /settings
  services/
    api.dart                registerDevice, unregister, getRings, ack
    push.dart               FCM token handling, foreground/background message handling
    notifications.dart      channels, showRingAlarm, showRingNormal, cancelForRing
    prefs.dart              typed wrapper over shared_preferences
    permissions.dart        checklist status and openers for each setting
  screens/
    onboarding_screen.dart
    home_screen.dart
    alert_screen.dart
    settings_screen.dart
  widgets/
    ripple_bell.dart, status_pill.dart, ring_card.dart, status_card.dart, permission_checklist.dart
```

### 5.3 Registration flow

1. On first launch, generate `deviceId` (UUID v4) and save it to prefs.
2. Onboarding asks for the name and mode, then shows the permission checklist.
3. Get the FCM token, then call `POST /devices`.
4. Call `POST /devices` again on: every app start, `onTokenRefresh`, and any name or mode change.
5. Unregistering in settings calls `DELETE /devices/{deviceId}` and clears prefs.

### 5.4 Message handling

The background handler is a top-level function marked `@pragma('vm:entry-point')` and registered with `FirebaseMessaging.onBackgroundMessage`. The foreground listener (`onMessage`) routes to the same logic.

| `type` | Mode | Action |
|--------|------|--------|
| `ring` | alarm | `showRingAlarm(ringId)` on channel `doorbell_alarm_v2` |
| `ring` | normal | `showRingNormal(ringId)` on channel `doorbell_normal` |
| `ack` | any | `cancelForRing(ringId)`. If the alert screen is open, show "Seen by <name>" and stop sound and vibration. |

The notification ID is a stable hash of `ringId`, so an `ack` can cancel the exact notification.

### 5.5 Notification channels

| Channel | Settings |
|---------|----------|
| `doorbell_alarm_v2` | - importance `max` <br>- `fullScreenIntent: true`, `category: alarm` <br>- `audioAttributesUsage: alarm`, so it plays at alarm volume through silent mode <br>- custom 7 s sound `res/raw/doorbell_alarm_7s`, played once (no insistent flag), so it rings for 7 s and then goes quiet (FR-43) <br>- vibration pattern `[0, 1000, 500, 1000, 500, 1000, 500, 1000, 500, 1000]` (6.5 s) <br>- `timeoutAfter: 60000` (the silent notification stays up) <br>- Do Not Disturb bypass <br>Until 2026-11-22 this was channel `doorbell_alarm` with a looping sound for 60 s. Channel sound and vibration can't change after creation, so the app now deletes `doorbell_alarm` in `ensureChannels()`. |
| `doorbell_normal` | - importance `high` <br>- default sound <br>- vibration on |

Tapping a notification, or a full-screen intent firing, opens `/alert?ringId=...`.

### 5.6 Android configuration

**`AndroidManifest.xml` permissions:**
- `POST_NOTIFICATIONS`
- `USE_FULL_SCREEN_INTENT`
- `VIBRATE`
- `WAKE_LOCK`
- `RECEIVE_BOOT_COMPLETED`
- `ACCESS_NOTIFICATION_POLICY`
- `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`, so the checklist can ask for "Battery: Unrestricted" directly
- `INTERNET` (Flutter only adds it to debug builds)

**On `MainActivity`:**
- `android:showWhenLocked="true"`
- `android:turnScreenOn="true"`
- `android:launchMode="singleTop"`

#### 5.6.1 Full-screen intent (`USE_FULL_SCREEN_INTENT`), required

The full alarm (FR-43) **must** use a full-screen intent. It is the only way for a notification to launch the alert screen over the lock screen and turn the screen on while the app is closed or the phone is in Doze. Without the permission, Android quietly downgrades the alarm to an ordinary heads-up notification, which the elder could miss.

**Declaration:** `AndroidManifest.xml` contains
```xml
<uses-permission android:name="android.permission.USE_FULL_SCREEN_INTENT" />
```
The `doorbell_alarm_v2` notification is posted with `fullScreenIntent: true` and `category: alarm`, and its intent targets `MainActivity` (route `/alert?ringId=...`).

**How Android grants it:**

| Android version | Behaviour |
|-----------------|-----------|
| 10–13 (API 29–33) | A normal permission: granted automatically at install once it's declared. |
| 14+ (API 34+) | A special app access ("Full screen notifications" / "Full screen intents") that the user can turn off at any time. Play-Store installs only get it by default for calling and alarm apps. A sideloaded APK may get it at install, but One UI, a backup restore or the user can leave it off, so the app **never assumes it is granted**. |

**Runtime check and request:**
- **Check:** `NotificationManager.canUseFullScreenIntent()` on API 34+; treated as granted on API 29–33. It's exposed to Dart through `permissions.dart`, either with the `flutter_local_notifications` Android API or a small method channel in `MainActivity` if the package version in use doesn't provide it.
- **Request:** open `Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT` with the data URI `package:com.silentring.app` (`MainActivity` method channel, falling back to the app's notification settings). The setting can't be granted from a dialog; the user has to flip the switch.
- **Re-check** on every app start and every time the app returns to the foreground (`AppLifecycleState.resumed`), so the checklist updates as soon as the user comes back from Settings.

**Behaviour when it's missing, for phones in `alarm` mode:**
- **Onboarding** can't finish in `alarm` mode until it's granted. The checklist row is marked *Required* and links straight to the setting. The only other way forward is to switch the phone to `normal` mode.
- The **home status card** turns to a warning: "Full-screen alerts are off. You may miss the doorbell." It has a "Fix" button that opens the setting (FR-53).
- **Settings → Send test alert** shows a warning before sending if the permission is off.
- Phones in `normal` mode don't need the permission. Their checklist row is shown as optional.

**When the phone is unlocked and in use:** Android shows a full-screen intent as a heads-up notification instead of launching the activity. That's expected. Tapping it opens `/alert`. If the app is already in the foreground, `onMessage` navigates straight to `/alert` without waiting for a tap.

### 5.7 Screens

| Screen | Contents |
|--------|----------|
| **Onboarding** | 1. Name. 2. Mode: two large cards, "Full alarm" and "Normal notification". 3. Permission checklist. In `alarm` mode, "Done" stays disabled until full-screen intent is granted (§5.6.1). 4. Done, which registers the phone. |
| **Home** | - Status card: "Ready", or a warning listing missing permissions. <br>- Last ring. <br>- History list from `GET /rings`, with pull-to-refresh. Each row shows the time and either "Seen by X at hh:mm" or "Not acknowledged". <br>- Refreshes on open and on any `ring` or `ack` push. |
| **Alert** | - Full screen, deep-orange "breathing" gradient background with ripple rings around a bell (see §5.9). <br>- "Someone is at the door" at `fontSize: 48`, weight 900, inside a `FittedBox` so it fits at large system font sizes. <br>- The ring time ("10:15 AM · just now"). <br>- **"✓ I've seen it"** button, full width and 88 dp tall. Pressing it stops sound and vibration, calls `POST /rings/{id}/ack`, and shows a teal "Thank you" screen. <br>- The screen stays on while it's open (`wakelock_plus`). <br>- Vibration loops while it's open. <br>- If another phone acknowledges first, it shows "Seen by <name>" and closes after 5 s. |
| **Settings** | Name, mode, "Send test alert" (shows the local alarm notification without the cloud), permission checklist, unregister, app version. |

### 5.8 Permission checklist (Samsung focus)

| Item | How it's checked or opened |
|------|----------------------------|
| Notifications | `permission_handler` `Permission.notification` |
| Full-screen intent (`USE_FULL_SCREEN_INTENT`), **required in `alarm` mode** | `NotificationManager.canUseFullScreenIntent()` on Android 14+, always granted on 10–13; opens `ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT` for `package:com.silentring.app`. Blocks finishing onboarding in `alarm` mode. See §5.6.1. |
| Battery unrestricted | `isIgnoringBatteryOptimizations`; opens `ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` |
| Samsung Sleeping apps | Can't be detected, so it's a manual tick. Opens the Samsung Device Care battery screen, with written instructions: "Settings → Battery → Background usage limits → remove Silent Ring from Sleeping / Deep sleeping apps". |
| Do Not Disturb override | `isNotificationPolicyAccessGranted`; opens `ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS` |

### 5.9 Visual design: "Calm Care" (chosen 2026-10-02)

The app is warm and reassuring rather than alarming, with a Material 3 look. Urgency comes from motion, sound and vibration, not from harsh flashing. Interactive reference: [ui-prototype.html](ui-prototype.html), tab "2 · Calm Care". The other options considered are in [ui-design-options.md](ui-design-options.md).

#### Colour tokens

| Token | Value | Used for |
|-------|-------|----------|
| `primary` | `#0D47A1` deep blue | Main buttons, selected states, alert button text |
| `onPrimary` | `#FFFFFF` | Text on primary (about 8.6:1) |
| `background` | `#FFF8F0` warm white | Screen background |
| `card` | `#FFFFFF` | Cards, with shadow `0 2 8 #0000000F` |
| `text` / `textSecondary` | `#1D1B20` / `#5D5A63` | Body text (about 16:1 on background) / captions |
| `success` / `successContainer` | `#00695C` / `#E0F2F1` | "All set" card, "✓ Seen by" pills, done screen |
| `warning` / `warningContainer` | `#D84315` / `#FFF3E0` | "Almost ready" card, "Ringing…" pills |
| `error` / `errorContainer` | `#C62828` / `#FFEBEE` | "Not seen" pills, Unregister |
| `alertGradient` | `#D84315` ↔ `#BF360C` | Alert background |

The alert gradient is **deeper than the prototype's** `#FF7043`. White text on `#FF7043` is only about 2.6:1. On `#D84315`/`#BF360C` it is about 4.4–5.6:1, which is enough for 48-size bold text.

#### Typography

**Font:** Nunito, a rounded typeface. Bundle the font files as assets in `pubspec.yaml` so they don't depend on the network. Use weights 600, 800 and 900.

All sizes are logical pixels and scale with the system font size, like sp:

| Style | Size / weight | Used for |
|-------|---------------|----------|
| `alertTitle` | 48 / 900, in `FittedBox` | "Someone is at the door" |
| `alertButton` | 32 / 900, in `FittedBox` | "✓ I've seen it" |
| `title` | 24 / 900 | Screen titles, greeting |
| `cardTitle` | 22 / 900 | Status card heading |
| `itemTitle` | 20 / 800 | Ring time in the list |
| `body` | 16 / 600 | Body text |
| `caption` | 14 / 600 | Day labels, hints |
| `pill` | 15 / 800 | Status pills |

#### Shape and spacing

| Element | Value |
|---------|-------|
| Card radius | 20–24 |
| Alert button radius | 32 |
| Pills | Fully rounded |
| Screen padding | 16–22 |
| Gap between list cards | 10 |
| Minimum touch target | 48 dp. The alert button is 88 dp. |

#### Motion

| Element | Behaviour |
|---------|-----------|
| Alert background | Gradient "breathes" between the two oranges: 2 s, ease-in-out, repeating in reverse. There's no hard flash, so it's far below the 3 flashes/s seizure-safety limit. |
| Ripple rings | Two rings around the bell, scaling 0.8 → 2.0 while fading 1 → 0 over 1.8 s. The second ring is staggered by 0.9 s. |
| Reduced motion | If Android's "Remove animations" is on (`MediaQuery.disableAnimations`), show a static gradient and static rings. Sound and vibration still play. |

#### Screens

| Screen | Layout |
|--------|--------|
| **Home** | - Greeting: "Good morning, <name> ☀", with ⚙ on the right. <br>- Status card: teal "🛡 All set", or orange "⚠ Almost ready" listing the missing settings. <br>- "Recent visitors": one white card per ring showing 🔔 time, the day, and a status pill ("✓ Grandma", "Not seen" or "Ringing…"). |
| **Alert** | Ripple bell, then the 48-size title, then the time, then a white pill button with a blue "✓ I've seen it". |
| **Done** | Teal background, a large ✔, "Thank you" or "Seen by <name>", and "Closing in 5 s". |
| **Onboarding** | - Progress dots at the top. <br>1. Name, in a rounded field. <br>2. Mode cards: "📳 Loud alarm" and "🔔 Gentle notification". <br>3. Checklist with an n/5 progress ring and Fix buttons. <br>4. "🎉 You're all set". |
| **Settings** | "Settings" header, then grouped cards: <br>- **You:** name, plus a segmented Full alarm / Normal control <br>- **Send test alert** button <br>- **Phone setup** checklist <br>- **About:** version, and Unregister as a red outlined button |
| **Normal-mode notification** (family phones) | Title "Doorbell rang", body "Someone is at the door · 10:15 AM", actions "I've seen it" and "Open". |

#### Flutter implementation

- **`lib/theme.dart`:**
  - `ThemeData(useMaterial3: true)`
  - `ColorScheme.fromSeed(seedColor: Color(0xFF0D47A1))`, then `.copyWith(primary: …, surface: Color(0xFFFFF8F0), error: …)`
  - a Nunito `textTheme`
  - a `ThemeExtension<SilentRingColors>` holding `success`, `warning`, their containers, and `alertGradient`
- **`widgets/ripple_bell.dart`:** an `AnimationController` (1.8 s, `repeat()`) driving two `Transform.scale` + `Opacity` rings.
- **`screens/alert_screen.dart`:** an `AnimationController` (2 s, `repeat(reverse: true)`) animating `LinearGradient` begin/end alignments.
- **`widgets/status_pill.dart`, `widgets/ring_card.dart`, `widgets/status_card.dart`:** shared components used by Home and the done screen.

## 6. Security design

| Threat | Mitigation |
|--------|------------|
| Fake rings | `/ring` requires the device key, and the authorizer role check rejects the app key. |
| App key pulled out of the APK | Accepted (open registration, A-05). The attacker could register phones or acknowledge rings, but not trigger rings. Throttling limits abuse. Rotate the key in SSM, then rebuild and redeploy the app. |
| Firebase service-account leak | Stored only in SSM SecureString. Never in git, the app, or the firmware. If it leaks, rotate it in the Firebase console. |
| Traffic interception | HTTPS everywhere. The ESP32 checks the Amazon Root CA. |
| Excessive permissions | One IAM role per function, scoped to the table and to specific parameters. |
| Spam or cost attacks | HTTP API throttling (5 rps, burst 10), 10 s server-side dedupe, a short Lambda timeout. |

**Files kept out of git:**
- `firmware/include/config.h`
- `app/android/app/google-services.json`
- any service-account JSON
- device and app keys (they live only in SSM, the local `config.h` and the git-ignored `app/lib/app_secrets.dart`)

## 7. Observability

- **Lambda:** structured JSON logs. Every ring logs `{ringId, sent, failed, pruned, latencyMs}`.
- **API Gateway:** access logs to CloudWatch.
- **Metric:** `SilentRing/FcmFailures`, emitted in Embedded Metric Format, for viewing in CloudWatch.
- **No alarms, and no SNS topic** (the user's choice, 2026-10-03). Failures are visible only in the CloudWatch logs and metrics, and in the app's ring history.
- **ESP32:** serial log of decoded codes, Wi-Fi state, and HTTP status codes.

## 8. Risks

| Risk | Impact | Mitigation |
|------|--------|------------|
| Doorbell doesn't use EV1527 / PT2262 | Can't decode it with `rc-switch` | Capture raw pulses and match against the timing pattern. |
| Samsung kills the app in the background | Missed alerts | High-priority FCM data messages, plus the battery and Sleeping-apps checklist, plus Doze testing. |
| Wi-Fi or internet outage | No alerts | Accepted for version 1. Version 2 adds an ESP32 heartbeat, offline alerts and a local strobe. |
| Cold start and OAuth token fetch | The first ring after the container has been idle costs about 0.5–1 s extra (Python init, SSM read, Google token) | The device's 60 s ping (§3.3) keeps the container, authorizer cache and token warm. Tokens are cached for about 1 h per container. |
| Neighbour's doorbell on the same code | False rings | Very unlikely with 20-bit-plus codes. Re-learn the code or add a second code check. |
| `USE_FULL_SCREEN_INTENT` not granted or revoked (Android 14+) | No full-screen alert, only a heads-up notification | Required in `alarm` mode: onboarding can't finish without it, it's re-checked on every start and resume, and the home status card warns with a "Fix" button (§5.6.1). |
