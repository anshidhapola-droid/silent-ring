# Silent Ring

Alerts a hearing-impaired person when the wireless doorbell rings.

An ESP32 with a 433 MHz receiver listens for the doorbell button's radio signal and calls an AWS serverless backend. The backend sends a Firebase Cloud Messaging alert to every registered Android phone, and the Flutter app shows a full-screen alarm with sound and vibration. The existing doorbell is not modified.

## Architecture

![Silent Ring architecture: the doorbell button transmits at 433 MHz to the existing receiver and to an RXB12 + ESP32, which calls Amazon API Gateway; Lambda functions backed by DynamoDB send a Firebase push notification to the Android app](docs/architecture.png)

The original wireless doorbell stays unchanged. The ESP32 + RXB12 receiver picks up the same 433 MHz signal and calls the API. Each route is handled by its own Lambda function, with state in DynamoDB and logs in CloudWatch.

| Route | Method | Purpose |
|-------|--------|---------|
| `/ring` | POST | Doorbell rang (device only); sends the FCM push to every registered phone |
| `/rings` | GET | List recent rings |
| `/devices` | POST | Register or update a phone |
| `/devices/{deviceId}` | DELETE | Unregister a phone |
| `/rings/{ringId}/ack` | POST | Acknowledge a ring |

## AWS services used

All in `ap-southeast-2`, created by hand in the console (see [docs/aws-setup.md](docs/aws-setup.md)).

| Service | Role in Silent Ring |
|---------|---------------------|
| Amazon API Gateway (HTTP API) | Public HTTPS entry point for the ESP32 and the app; Lambda authorizer on the `x-api-key` header, throttling and access logs |
| AWS Lambda (Python 3.13) | Five route handlers plus the authorizer; sends FCM pushes |
| Amazon DynamoDB | Stores registered phones and rings; TTL expires rings after 90 days |
| AWS Systems Manager Parameter Store | SecureString parameters for the device key, app key and Firebase service account |
| AWS KMS | AWS-managed `aws/ssm` key that encrypts the SecureStrings |
| AWS IAM | One least-privilege role per Lambda function |
| Amazon CloudWatch Logs | Lambda logs and API Gateway access logs |
| AWS Lambda Powertools (layer) | AWS-managed layer for logging and secrets caching |

Push delivery uses Firebase Cloud Messaging, which is outside AWS.

## Repository layout

| Folder | Contents |
|--------|----------|
| `docs/` | Requirements, design, task list, [AWS setup](docs/aws-setup.md), [Firebase setup](docs/firebase-setup.md), [RF capture notes](docs/rf-capture.md), UI options and prototype, architecture diagram |
| `firmware/` | PlatformIO + Arduino firmware for the ESP32: `doorbell` (production), `sniffer` and `sniffer_raw` (RF discovery) |
| `backend/` | Python 3.13 Lambda functions (`src/lambda_function.py`), tests and sample events |
| `app/` | Flutter Android app (see [app/README.md](app/README.md)) |
| `scripts/` | Release APK build (PowerShell) and asset generators (Python) |
| `hardware/` | Wiring guide ([hardware/wiring.md](hardware/wiring.md)) |

## Getting started

See [docs/tasks.md](docs/tasks.md) for the build order. All cloud resources are created by hand in the AWS and Firebase consoles; there is no infrastructure as code.

### Prerequisites

- [PlatformIO](https://platformio.org/) for the firmware
- Python 3.13 for the backend and its tests
- [Flutter](https://flutter.dev/) with the Android SDK for the app
- An AWS account and a Firebase project (Spark plan)

### Cloud setup

1. Create the Firebase project and Android app: [docs/firebase-setup.md](docs/firebase-setup.md).
2. Create the SSM parameters, DynamoDB table, IAM roles, Lambda functions and HTTP API: [docs/aws-setup.md](docs/aws-setup.md).

### Backend

From `backend/`, in a virtual environment:

```
pip install -r requirements-dev.txt
pytest
ruff check .
```

### Firmware

1. Copy `firmware/include/config.example.h` to `firmware/include/config.h` and fill in the Wi-Fi details, API URL, device key and doorbell code.
2. From `firmware/`: `pio run -e doorbell -t upload`, then `pio device monitor -b 115200`.

### Android app

Copy `google-services.json` and `lib/app_secrets.example.dart` into place as described in [app/README.md](app/README.md), then from `app/`:

```
flutter test
flutter run
```

Build the release APK with `scripts/build-apk.ps1`.

### RF sniffer (find the doorbell's code)

1. Wire the receiver: VCC → `3V3`, GND → `GND`, DATA → `G27`, plus a 17.3 cm antenna. Step-by-step guide: [hardware/wiring.md](hardware/wiring.md).
2. From `firmware/`:
   - `pio run -e sniffer -t upload` (hold BOOT if it stalls at "Connecting…")
   - `pio device monitor -b 115200`
3. Press the doorbell and note the `value / bits / protocol / pulse` line.
4. If nothing decodes, flash the raw-timing build instead: `pio run -e sniffer_raw -t upload`.

Record the result in [docs/rf-capture.md](docs/rf-capture.md).

Key rotation, code updates and troubleshooting for the backend are at the end of [docs/aws-setup.md](docs/aws-setup.md).


This project was built using Claude Code with Opus 5.5 on Amazon Bedrock.