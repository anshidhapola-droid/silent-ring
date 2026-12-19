# CLAUDE.md

## Project

**Silent Ring** alerts a hearing-impaired elderly person when the wireless doorbell rings.

An ESP32 with a 433 MHz receiver decodes the doorbell button's radio signal and calls an AWS backend. The backend pushes a Firebase Cloud Messaging (FCM) alert to every registered Android phone. On the elder's phone the Flutter app shows a full-screen alarm with sound and vibration. The existing doorbell is never modified; the ESP32 only listens.

## Source of truth

Read these before making changes, and keep them up to date when decisions change:

| Doc | Contents |
|-----|----------|
| `docs/requirements.md` | Requirement IDs: FR-xx (functional), NFR-xx (non-functional), C-xx (constraints), A-xx (assumptions) |
| `docs/design.md` | Architecture, wiring, firmware modules, AWS resources, DynamoDB layout, API contract, push payloads, app screens. **§5.9 is the chosen UI ("Calm Care").** |
| `docs/tasks.md` | Task list T0.x–T6.x with dependencies and "done when" checks. Tick tasks off as they're completed. |
| `docs/ui-design-options.md`, `docs/ui-prototype.html` | UI options that were considered, plus an interactive HTML prototype. The Calm Care tab is the chosen one. |

When code adds or changes behaviour, cite the requirement IDs in commit messages or PR descriptions (e.g. `FR-22`).

## Status

The design is complete. The RF sniffer (T1.2, `firmware/` envs `sniffer` and `sniffer_raw`) builds. The production firmware (T5.1–T5.5, env `doorbell`, `firmware/src/`) is written and builds, but hasn't been tested on hardware yet. The backend Lambda code (T3.1, T3.3–T3.10, the single file `backend/src/lambda_function.py`) is written and passes `pytest` + `ruff`. The AWS console setup (T2.2, T2.3, T3.11) was completed on 2026-10-03 from `docs/aws-setup.md`, in `ap-southeast-2`. Invoke URL: `https://<api-id>.execute-api.ap-southeast-2.amazonaws.com`; the curl smoke test (T3.12) passed on 2026-10-03. Next: flash the ESP32 (T5.6). The Flutter app (Phase 4, `app/`) was written on 2026-10-03: all screens and services, `flutter test` (28 tests) and `flutter analyze` pass, and `flutter build apk --debug` succeeds. T4.1, T4.3 and T4.4 are done. The rest need `google-services.json` copied in (T4.2) and testing on the Samsung phone. Release builds use `scripts/build-apk.ps1`. `.gitignore` and `README.md` exist, but `git init` (T0.1) is waiting on Git being installed. The doorbell's code was captured on 2026-10-02 (T1.3): `10509090` / `0xA05B22`, 24 bits, rc-switch protocol 1, 11/11 presses, details in `docs/rf-capture.md`. Next hardware step is the range test at the mounting spot (T1.4).

## Repository layout (planned)

```
docs/       requirements, design, tasks, UI options and prototype
firmware/   PlatformIO + Arduino, board esp32dev (ESP32 device)
backend/    Python 3.13 Lambda source (one file, pasted into the console) + tests
app/        Flutter, Android only (package com.silentring.app)
scripts/    PowerShell helpers (generate keys, smoke test, APK build)
hardware/   wiring, parts list, enclosure
```

`app/android/` is **not** a second app. It's the native Android shell that `flutter create` generates inside the Flutter project. It holds the manifest, Gradle config, `google-services.json`, the alarm sound and app icons. Create the project with `--platforms=android` so no ios/web/desktop folders are generated.

## Locked decisions — don't change without asking the user

- **Hardware:**
  - The user's 38-pin ESP32-DevKitC clone (ESP-WROOM-32, CP2102).
  - A red RXB12-style 433 MHz superheterodyne receiver.
  - Receiver DATA → **GPIO 27**, VCC → 3V3, plus a 17.3 cm antenna.
  - BOOT (GPIO 0) is also the learn-mode button.
- **Cloud:**
  - **AWS serverless**: API Gateway **HTTP API**, Lambda (Event Functions, On-Demand), DynamoDB single table on-demand, SSM Parameter Store.
  - Region `ap-southeast-2`.
- **Provisioning is manual. The user creates everything themselves; Claude writes code and step-by-step guides.**
  - **AWS:** all resources are created by hand in the AWS Console. **No IaC**: no SAM, CloudFormation, CDK or Terraform, and no `template.yaml`. That covers the HTTP API, routes and authorizer, Lambda functions and layers, IAM roles, the DynamoDB table and SSM parameters. There are no CloudWatch alarms and no SNS topic (the user's choice, 2026-10-03).
  - **Firebase:** configured by hand in the Firebase console. That covers the project, the Android app registration, downloading `google-services.json`, and generating the service-account key. Don't run `firebase` or `flutterfire` CLI commands, and don't generate `firebase_options.dart`. The app uses `google-services.json` through the Gradle plugin.
  - **What Claude does instead:**
    - Write and maintain `docs/aws-setup.md` and `docs/firebase-setup.md`. They're console checklists listing every resource's exact name, settings, IAM policy JSON, routes and environment variables, taken from `docs/design.md` §4.
    - Keep all Lambda code in the single file `backend/src/lambda_function.py`, which the user pastes into each function's console code editor. No zip upload.
  - **Don't run AWS CLI commands that create, change or delete resources** unless the user asks for that specific action. Read-only commands (`describe`, `get`, `list`, `logs tail`) are fine for verification once the user has set up credentials.
  - Design §4.1 lists every resource with its console name; `docs/aws-setup.md` must use those names.
- **Push:**
  - Lambda (**Python 3.13**) calls the **FCM HTTP v1 REST API directly** using **only the standard library** (`urllib`, with `lambda_function.py` signing the Google service-account JWT with RS256 itself). It sends one request per token stored in DynamoDB.
  - No third-party runtime dependencies (the user's choice, 2026-10-02). Don't add `firebase-admin` (pulls in `grpcio`), `google-auth` (2.50+ needs the native `cryptography`) or `requests`.
  - Use Powertools for AWS Lambda (Python) v3 from the AWS-managed layer for logging, metrics, SSM parameters and routing.
  - **No AWS SNS.**
  - The Firebase project is FCM-only on the free Spark plan: no Firestore, no Cloud Functions.
- **Registration:** open. Any installed app registers itself with `POST /devices`, and every ring goes to all registered phones.
- **Alert modes:** set per phone, `alarm` (full screen) or `normal` (notification).
- **Elder's phone:** a Samsung (One UI), so battery and "Sleeping apps" handling matters.
- **UI:** Calm Care (design §5.9).
  - Nunito font; primary `#0D47A1`; background `#FFF8F0`.
  - Alert gradient `#D84315` ↔ `#BF360C` (deliberately darker than the prototype's original, for contrast).
- **Version 1 features:** acknowledge button and ring history. Everything in the backlog in `docs/tasks.md` is out of scope.

## Rules and gotchas

### Secrets — never commit
- `firmware/include/config.h` (copy it from `config.example.h`)
- `app/lib/app_secrets.dart` (copy it from `app_secrets.example.dart`)
- `app/android/app/google-services.json`
- any Firebase service-account JSON
- device and app keys

Secrets live only in SSM SecureStrings `/silent-ring/{fcm-service-account,device-key,app-key}`. The app gets the API URL and app key from the git-ignored `app/lib/app_secrets.dart` (the user's choice, 2026-10-03); `--dart-define` can still override them.

### Firmware
- Never use pins `SD0–SD3`, `CMD` or `CLK` (they're wired to flash).
- Avoid the strapping pins `G0`, `G2`, `G5`, `G12` and `G15` for inputs.
- If the receiver is powered from 5 V, DATA needs a 10 k / 20 k divider.
- One press sends 10–20 repeated frames, so keep the **10 s cooldown** on the device. The server also dedupes within 10 s.
- TLS to API Gateway uses the Amazon Root CA 1 certificate.

### Backend
- Auth is a Lambda REQUEST authorizer on the `x-api-key` header. It returns role `device` or `app`, and every handler must check the role. Only `device` may call `POST /ring`.
- FCM messages are **data-only**: no `notification` block, every value a string, with `android.priority: "HIGH"` and `ttl: "60s"`. The app decides how to show the alert.
- Prune device items only when FCM returns 404 `UNREGISTERED`, or 400 `INVALID_ARGUMENT` on `message.token`. Keep the device on any other error.
- Build the `gauth.ServiceAccount` (the OAuth token cache) and read SSM once per container, at module scope, and cache them. Secrets are re-read after 300 s (Powertools `max_age`), so rotating a key needs no redeploy.
- No runtime dependencies beyond the standard library, `boto3` and the Powertools layer. Anything else would need a zip or a layer, which the user doesn't want. Don't add `pydantic`. `cryptography` is a **dev-only** dependency, used by the tests to verify the RS256 signer.
- **All Lambda code is one self-contained file, `backend/src/lambda_function.py`** (the user's choice, 2026-10-02: paste into the console, no zip). Keep it that way: no extra modules or imports from local packages.
  - Every function keeps the console-default handler `lambda_function.lambda_handler`. It sends authorizer events (`"type": "REQUEST"`) to `authorizer_handler` and everything else by `routeKey` (`_ROUTES`) to `ring_handler`, `devices_handler`, `rings_handler` or `ack_handler`. A new route must be added to `_ROUTES`, and its key must match the API Gateway route exactly.
  - All five functions get the same file and differ only by their handler setting.
  - Don't do anything expensive at import time. Create clients, secrets and tokens lazily and cache them.
  - Powertools isn't bundled: attach the AWS-managed layer `AWSLambdaPowertoolsPythonV3-python313-arm64` by hand.
- The Lambdas run without a VPC (they need internet access for FCM, without a NAT gateway).
- Give each function its own least-privilege IAM role.
- Ring IDs are **ULIDs**, used directly as the DynamoDB sort key (`pk=RING`).

### App
- The background FCM handler must be a top-level `@pragma('vm:entry-point')` function.
- The alarm channel uses `fullScreenIntent`, `category: alarm` and `audioAttributesUsage: alarm`, on channel `doorbell_alarm_v2`. It rings for 7 s (a 7 s sound played once, without the insistent flag, plus a 6.5 s vibration pattern) and then goes quiet. The notification times out after 60 s; the alert screen stays up until it's acknowledged. Changing the channel's sound or vibration needs a new channel ID.
- The alert title is 48 inside a `FittedBox` and must not overflow at a 2.0× system font scale.
- Respect `MediaQuery.disableAnimations`.
- On Android 14+, the full-screen-intent permission must be granted by the user in Settings, so the onboarding checklist covers it.

## Commands (once each project is scaffolded)

| Area | Command |
|------|---------|
| Firmware | `pio run -e doorbell` to build; `pio run -e doorbell -t upload` to flash (hold BOOT if it stalls at "Connecting…"); `pio run -e sniffer -t upload` for the sniffer; `pio device monitor -b 115200` for serial |
| Backend | `py -3.13 -m venv .venv`, then `.venv\Scripts\activate`, then `pip install -r requirements-dev.txt`; `pytest`; `ruff check .`; the user pastes `backend/src/lambda_function.py` into each function's console code editor and clicks Deploy |
| App | `flutter test`; `flutter run`; `flutter build apk --release` (config comes from `lib/app_secrets.dart`) |

The environment is Windows with PowerShell. Check the tools listed in task T0.2 (Python 3.13, PlatformIO, Flutter, and optionally the AWS CLI for read-only checks) are installed before running these. The SAM CLI and Docker aren't needed.

## Testing expectations

- **Backend:** unit tests with `pytest` + `moto` (DynamoDB), with the FCM HTTP calls mocked. They must cover dedupe, auth roles, acking an already-acked ring, sender exclusion, and token pruning.
- **App:** test on the real Samsung phone with the app swiped away, the phone locked, forced Doze (`adb shell dumpsys deviceidle force-idle`), silent mode and Do Not Disturb. All must alert within 5 s (NFR-01, NFR-02).
- **Report results honestly.** Hardware and on-device checks need the user. Don't mark those tasks done without their confirmation.
