# Silent Ring — Tasks

See [requirements.md](requirements.md) and [design.md](design.md).

**Legend**
- **Owner:**
  - **You**: needs your hands, hardware, or accounts.
  - **Dev**: code and config work.
- **Deps:** tasks that must be finished first.
- **Done when:** the acceptance check for the task.

---

## Phase 0 — Project setup

- [ ] **T0.1 Initialise the repository.** Owner: Dev. Deps: none.
  - Steps:
    - `git init`
    - add a `.gitignore` covering: `config.h`, `google-services.json`, `*service-account*.json`, `backend/dist/`, `.venv/`, `__pycache__/`, `.pytest_cache/`, `build/`, `.dart_tool/`, `.pio/`
    - add a `README.md`
  - Done when: the first commit contains `docs/` and `.gitignore`.
- [ ] **T0.2 Install tools.** Owner: You. Deps: none.
  - Install:
    - VS Code + PlatformIO
    - Silicon Labs CP210x driver
    - Python 3.13 (python.org installer, with the `py` launcher)
    - Flutter SDK + Android Studio (Android SDK and platform tools)
    - AWS and Firebase console access
    - Optional: AWS CLI v2, only for read-only checks (`describe`, `get`, `list`, `logs tail`). Resources are never created with it.
  - Not needed: the SAM CLI and Docker. There is no IaC, and the Lambda code is pasted into the console.
  - Done when:
    - `pio --version`, `py -3.13 --version` and `flutter doctor` all succeed (plus `aws --version` if you installed the CLI).
    - The ESP32 shows up as a COM port.

## Phase 1 — RF discovery (hardware)

- [x] **T1.1 Wire the receiver to the ESP32.** Owner: You. Deps: T0.2.
  - Guide: [hardware/wiring.md](../hardware/wiring.md).
  - Connections:
    - VCC → `3V3`
    - GND → `GND` (left pin 14)
    - DATA → `G27` (left pin 11)
  - Solder a 17.3 cm antenna wire to ANT.
  - Done when: the wiring matches design §2.3. Check the receiver's own pin labels first.
  - Result (2026-10-02): receiver VCC on `3V3` (no divider), DATA on `G27`, GND on `GND`; decoding confirmed in T1.3.
- [x] **T1.2 Write the sniffer firmware** (`firmware/sniffer/`, PlatformIO env `sniffer`). Owner: Dev. Deps: T0.1.
  - It prints `value / bitlength / protocol / pulse length` from `rc-switch` on GPIO 27, plus a raw pulse-timing mode enabled with the `-DRAW_CAPTURE` build flag (env `sniffer_raw`).
  - It blinks GPIO 2 three times at boot (the T1.5 check) and flashes it on every frame.
  - Done when: it builds with `pio run -e sniffer`.
- [x] **T1.3 Capture the doorbell code.** Owner: You. Deps: T1.1, T1.2.
  - Press the doorbell 10 times near the ESP32. Record the value, bit length, protocol and pulse length.
  - Done when: the same code appears on 10 out of 10 presses. Note it in `docs/rf-capture.md`.
  - Result (2026-10-02): 11/11 presses decoded as `10509090` (24 bits, protocol 1, ~301 µs).
  - **Decision point:** if nothing decodes, run the raw-capture mode and share the output. Design §2.4 has the fallback.
- [ ] **T1.4 Range test at the mounting spot.** Owner: You. Deps: T1.3.
  - Place the ESP32 where it will be installed, then press the doorbell 10 times.
  - Done when: 10 out of 10 decode. If not, switch the receiver to `V5` with the 10 k / 20 k divider and test again.
- [x] **T1.5 Check the onboard LED.** Owner: You. Deps: T1.2.
  - Blink GPIO 2.
  - Done when: an LED blinks. If none does, fit an external LED with a 330 Ω resistor on `G2`.
  - Result (2026-10-02): the onboard LED on GPIO 2 blinks 3 times at boot; no external LED needed.

## Phase 2 — Cloud accounts and secrets

All cloud resources are created by hand in the consoles. There is no IaC.

- [x] **T2.0 Write `docs/firebase-setup.md`.** Owner: Dev. Deps: none.
  - A console checklist for the project, the Android app registration, downloading `google-services.json`, and generating the service-account key.
  - Done when: it covers every step of T2.1 with exact names and settings.
- [x] **T2.1 Create the Firebase project** (Spark plan), following `docs/firebase-setup.md`. Owner: You. Deps: T2.0.
  - Add an Android app with package `com.silentring.app`.
  - Download `google-services.json`.
  - Generate the service-account private key (Project settings → Service accounts).
  - Done when: both files are saved locally, **outside the repo**.
  - Result (2026-10-02): project ID `silent-ring` (no suffix); service account `firebase-adminsdk-fbsvc@silent-ring.iam.gserviceaccount.com`; both files checked.
- [x] **T2.2 Set up AWS access.** Owner: You. Deps: T0.2.
  - Sign in to the AWS console and select region `ap-southeast-2`.
  - Optional, for read-only checks: configure the CLI (`aws configure` or `aws login`) for `ap-southeast-2`.
  - Done when: you can open the Lambda console in `ap-southeast-2` (and `aws sts get-caller-identity` succeeds, if you set up the CLI).
  - Result (2026-10-03): done in the console, following `docs/aws-setup.md`; confirmed by the user.
- [x] **T2.3 Create the SSM parameters** in the Systems Manager console (Parameter Store), following `docs/aws-setup.md`. Owner: You. Deps: T2.1, T2.2, T3.2.
  - Create SecureStrings (Standard tier, AWS-managed key `aws/ssm`):
    - `/silent-ring/fcm-service-account` (the JSON)
    - `/silent-ring/device-key` (random 32-byte hex)
    - `/silent-ring/app-key` (random 32-byte hex)
  - Done when: each parameter shows as a SecureString in the console ("Show decrypted value" displays it). With the CLI, `aws ssm get-parameter --with-decryption` also returns each value.
  - Result (2026-10-03): done in the console, following `docs/aws-setup.md`; confirmed by the user.

## Phase 3 — Backend (AWS Lambda, set up by hand)

- [x] **T3.1 Scaffold the backend** (`backend/`) **and the packaging script.** Owner: Dev. Deps: T0.1.
  - Set up `requirements-dev.txt`, `pyproject.toml` (pytest + ruff), `src/lambda_function.py` (the single file pasted into the console, design §4.6), and a `.venv`.
  - Done when: `pytest` succeeds against `src/lambda_function.py`.
  - Result (2026-10-02): `pytest` passes (95 tests). There are no third-party runtime dependencies (standard library + boto3 + the Powertools layer), so there is no zip or packaging script. (A zip-based layout was built first, then replaced at the user's request so the code can be pasted into the console.)
- [x] **T3.2 Write `docs/aws-setup.md`.** Owner: Dev. Deps: T3.1.
  - A console checklist, in creation order, for every resource in design §4.1–§4.2, using the exact console names:
    - SSM SecureStrings.
    - DynamoDB table with TTL and point-in-time recovery.
    - The 5 IAM roles, with the full inline policy JSON for each.
    - The 5 functions: runtime, architecture, memory, timeout, handler setting, environment variables, Powertools layer, pasting `lambda_function.py` into the code editor.
    - HTTP API: Lambda REQUEST authorizer, routes and integrations, authorizer on every route, throttling, access logs.
    - Where to find the invoke URL.
    - How to re-paste the code into all five functions after a change.
  - Done when: every resource in design §4.1 has a step with its name and settings. Covers FR-20, NFR-07, NFR-08, NFR-11, NFR-12.
  - Result (2026-10-02): written against the single-file backend (`backend/src/lambda_function.py`, pasted into each function, all keeping the default handler `lambda_function.lambda_handler`, which dispatches by event) rather than the zip upload.
- [x] **T3.3 Write the shared code** (config, DynamoDB, request/response helpers, validation, data shapes; sections of `lambda_function.py`). Owner: Dev. Deps: T3.1.
  - Done when: `pytest` passes against moto DynamoDB.
  - Result (2026-10-02): written, plus the HTTPS client, Google OAuth, ULID and time sections; tests pass against moto DynamoDB and SSM.
- [x] **T3.4 Write the FCM sender.** Owner: Dev. Deps: T3.3.
  - A cached service-account token source (`ServiceAccount`, standard library only), built from the service account in SSM.
  - `send_to_all()` sends one FCM v1 request per token in parallel, excludes a given device, prunes on `UNREGISTERED` or an invalid token, and emits the `FcmFailures` EMF metric.
  - Done when: unit tests with mocked HTTP cover exclusion, pruning, and keeping the device on other errors. Covers FR-24, FR-25, FR-26.
  - Result (2026-10-02): written with the standard library only (`urllib` + the built-in RS256 signer, checked against `cryptography` in the tests). Tests cover exclusion, both prune cases, keeping the device on 500 / other 400 / network errors, 401 token refresh and service-account rotation.
- [x] **T3.5 Write `authorizer_handler`.** Owner: Dev. Deps: T3.3.
  - Maps the device key to role `device` and the app key to role `app`. Anything else is unauthorized.
  - Done when: unit tests pass. Covers FR-21, NFR-05.
  - Result (2026-10-02): written; tests pass (constant-time compare, identical keys rejected).
- [x] **T3.6 Write `ring_handler`.** Owner: Dev. Deps: T3.4, T3.5.
  - Checks the role, validates the body, does the conditional dedupe on the LOCK item, puts the ring (ULID, TTL +90 days), calls `send_to_all(type=ring)`, and returns the counts.
  - Done when: unit tests cover a normal ring, a deduped ring, the wrong role and a bad body. Covers FR-22, FR-23, FR-24, FR-32.
  - Result (2026-10-02): written; tests pass.
- [x] **T3.7 Write `devices_handler`.** Owner: Dev. Deps: T3.3, T3.5.
  - Routes with Powertools `APIGatewayHttpResolver`. POST upserts a device after validation. DELETE removes it.
  - Done when: unit tests pass. Covers FR-27, FR-28.
  - Result (2026-10-02): written; tests pass. Registration is an `UpdateItem` upsert, so `DevicesFn` needs `UpdateItem` rather than `PutItem` (design §4.1 updated).
- [x] **T3.8 Write `rings_handler`.** Owner: Dev. Deps: T3.3, T3.5.
  - Paged query, newest first, with an opaque cursor.
  - Done when: unit tests pass. Covers FR-29.
  - Result (2026-10-02): written; tests pass. The cursor is the base64url of the last ring ID and only a valid ULID is accepted.
- [x] **T3.9 Write `ack_handler`.** Owner: Dev. Deps: T3.4, T3.5.
  - Conditional update. If the ring is already acked, return the first acknowledger. Otherwise call `send_to_all(type=ack, exclude sender)`. Return 404 if the ring doesn't exist.
  - Done when: unit tests pass. Covers FR-30, FR-31.
  - Result (2026-10-02): written; tests pass.
- [x] **T3.10 Local testing.** Owner: Dev. Deps: T3.6 to T3.9.
  - Add sample API Gateway HTTP API events in `events/` and run each handler against them with `pytest`.
  - Done when: every handler returns the expected status codes.
  - Result (2026-10-02): `backend/events/*.json` hold sample HTTP API 2.0 events; every handler test starts from them.
- [x] **T3.11 Create the AWS resources and upload the code.** Owner: You (Dev helps). Deps: T2.3, T3.2, T3.10.
  - Follow `docs/aws-setup.md` in the console (region `ap-southeast-2`): table, roles, functions (paste `backend/src/lambda_function.py`, keep the default handler), HTTP API, authorizer and routes.
  - Done when: all five functions show the uploaded code and the invoke URL is recorded. Read-only CLI checks (`aws lambda get-function`, `aws apigatewayv2 get-routes`) can verify the setup.
  - Result (2026-10-03): done in the console in `ap-southeast-2`, following `docs/aws-setup.md`; confirmed by the user. Invoke URL: `https://<api-id>.execute-api.ap-southeast-2.amazonaws.com`.
- [x] **T3.12 Smoke-test with curl.** Owner: Dev. Deps: T3.11.
  - `POST /ring` with the device key returns 200.
  - A repeat within 10 s returns `deduped:true`.
  - The app key on `/ring` returns 403.
  - No key returns 401. API Gateway rejects a missing identity source before the authorizer runs.
  - `GET /rings` lists the ring.
  - Done when: all checks pass and the CloudWatch logs show `{sent, failed}`.
  - Result (2026-10-03): run with curl against `https://<api-id>.execute-api.ap-southeast-2.amazonaws.com`. All expected: no key 401, wrong key 403, app key on `/ring` 403, device key 200 (`deduped:false`, `sent:0`), repeat within 10 s `deduped:true`, `GET /rings` 200 with the app key and 403 with the device key, `DELETE` of an unknown device 204, ack of an unknown ring 404, unknown route 404. Round trips were 1.1–2.5 s from the dev PC, including cold starts. Checking the CloudWatch log line is still open: the local AWS CLI is signed in to a different account.

## Phase 4 — Flutter app

- [x] **T4.1 Scaffold the Flutter project** (`app/`, package `com.silentring.app`). Owner: Dev. Deps: T0.1.
  - Add the packages from design §5.1 and the `lib/` structure from §5.2.
  - Done when: `flutter build apk --debug` succeeds.
  - Result (2026-10-03): builds (Flutter 3.47.6, AGP 9.1, compileSdk 37 because `permission_handler_android` requires it). `wakelock_plus` is pinned to 1.8.0 (1.8.1 conflicts with `flutter_local_notifications` 22 over `dbus`). `android_intent_plus` was replaced by a `MainActivity` method channel (design §5.1).
- [ ] **T4.1a Calm Care theme and shared widgets.** Owner: Dev. Deps: T4.1.
  - `lib/theme.dart`: Material 3, the Calm Care colour tokens, bundled Nunito, and the `SilentRingColors` theme extension.
  - Widgets: `ripple_bell.dart`, `status_pill.dart`, `ring_card.dart`, `status_card.dart`.
  - Done when: a widget gallery screen (debug only) matches the prototype's Calm Care tab at font scale 1.0 and 2.0. See design §5.9.
  - Progress (2026-10-03): written; gallery at Settings → About (debug) or the setup-error screen, with a 1.0×/2.0× toggle. Checked on the emulator at 1.0×; widget tests check no overflow at 2.0×. Waiting on the user to compare against the prototype.
- [ ] **T4.2 Firebase setup in the app.** Owner: You + Dev. Deps: T2.1, T4.1.
  - Copy `google-services.json` into `android/app/`. Add the Gradle plugin. Run `Firebase.initializeApp`.
  - Done when: the app logs an FCM token on a real phone.
- [x] **T4.3 Android manifest and activity config.** Owner: Dev. Deps: T4.1.
  - Add the permissions (including `USE_FULL_SCREEN_INTENT`, design §5.6.1) and the `showWhenLocked` / `turnScreenOn` / `singleTop` settings from design §5.6. Add the alarm sound `res/raw/doorbell_alarm`.
  - Done when: the build succeeds and the merged manifest (`build/app/intermediates/merged_manifests/`) contains `android.permission.USE_FULL_SCREEN_INTENT`.
  - Result (2026-10-03): merged manifest has `USE_FULL_SCREEN_INTENT` and the activity flags. Sound is `res/raw/doorbell_alarm.wav` from `scripts/make_alarm_sound.py`, kept from resource shrinking by `res/raw/keep.xml`.
- [x] **T4.4 Write `config.dart`, `prefs.dart` and `api.dart`.** Owner: Dev. Deps: T4.1.
  - Config (`lib/app_secrets.dart`, git-ignored, with `--dart-define` overrides), typed prefs, and an API client with the `x-api-key` header.
  - Done when: unit tests for the API client pass, using a mocked `http`.
  - Result (2026-10-03): `test/api_test.dart` (8 tests) and `test/services_test.dart` pass.
- [ ] **T4.5 Write `notifications.dart`.** Owner: Dev. Deps: T4.3.
  - Creates the `doorbell_alarm` and `doorbell_normal` channels, plus `showRingAlarm`, `showRingNormal` and `cancelForRing`, with stable IDs.
  - Done when: a local test alert shows a full-screen alarm on the Samsung phone while it's locked. Covers FR-43, FR-44.
- [ ] **T4.6 Write `push.dart`.** Owner: Dev. Deps: T4.2, T4.4, T4.5.
  - Background handler (`@pragma('vm:entry-point')`), foreground handling, routing `ring` / `ack` × mode, and `onTokenRefresh` re-registration.
  - Done when: a curl-triggered ring alerts the phone with the app killed. Covers FR-47, FR-50.
- [ ] **T4.7 Write `permissions.dart` and the checklist widget.** Owner: Dev. Deps: T4.3.
  - Status checks and the setting openers from design §5.8, including Samsung Sleeping-apps instructions.
  - Full-screen intent per design §5.6.1: `canUseFullScreenIntent()` check, opener for `ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT`, re-check on resume, marked *Required* in `alarm` mode.
  - Done when: each item opens the correct Samsung settings screen, and turning "Full screen notifications" off in Settings shows the warning on returning to the app. Covers FR-52, FR-53.
- [ ] **T4.8 Onboarding screen.** Owner: Dev. Deps: T4.4, T4.7.
  - Name, mode cards, permission checklist, then register. In `alarm` mode, "Done" stays disabled until full-screen intent is granted.
  - Done when: a fresh install registers and a device item appears in DynamoDB. Covers FR-40, FR-41, FR-42.
- [ ] **T4.9 Alert screen (Calm Care).** Owner: Dev. Deps: T4.1a, T4.5, T4.6.
  - Breathing deep-orange gradient and ripple bell (static when "Remove animations" is on), the 48-size `FittedBox` title, and an 88 dp "✓ I've seen it" pill button.
  - Keeps the screen on and loops vibration.
  - Sends the ack. Handles "Seen by <name>" when another phone acknowledges first.
  - Done when: it passes at system font scale 1.0 and at the maximum, with no overflow. Covers FR-45, FR-46, FR-47, NFR-10.
- [ ] **T4.10 Home screen.** Owner: Dev. Deps: T4.4, T4.6.
  - Status card, last ring, paged history with pull-to-refresh, and auto-refresh on push.
  - Done when: history matches DynamoDB. Covers FR-48, FR-49.
- [ ] **T4.11 Settings screen.** Owner: Dev. Deps: T4.8.
  - Name and mode (re-registers on change), test alert, checklist, unregister, version.
  - Done when: each action works. Covers FR-51.
- [ ] **T4.12 Release build.** Owner: Dev. Deps: T4.5 to T4.11.
  - `flutter build apk --release` (or `scripts/build-apk.ps1`); config comes from `lib/app_secrets.dart`.
  - Done when: the APK installs on the Samsung phone and on one other phone.

## Phase 5 — Production firmware

- [x] **T5.1 Scaffold the PlatformIO project** (`firmware/`, board `esp32dev`). Owner: Dev. Deps: T1.3.
  - Libraries, plus `config.example.h` with the Amazon Root CA 1 certificate.
  - Done when: `pio run` succeeds.
- [ ] **T5.2 Write `wifi.cpp` and `led.cpp`.** Owner: Dev. Deps: T5.1.
  - Reconnects automatically, restarts after 5 minutes offline, and shows the LED patterns.
  - Done when: unplugging the router shows a slow blink, and the board recovers once the router is back. Covers FR-09, FR-10.
  - Status: code written and builds (`pio run -e doorbell`); the "done when" check needs the hardware.
- [ ] **T5.3 Write `learn.cpp`.** Owner: Dev. Deps: T5.1.
  - Holding BOOT for 3 s enters a 30 s learn window and saves the code to NVS (up to 4 codes).
  - Done when: a learned code survives a power cycle. Covers FR-04, FR-05.
  - Status: code written and builds (`pio run -e doorbell`); the "done when" check needs the hardware.
- [ ] **T5.4 Write `rf.cpp`.** Owner: Dev. Deps: T5.3.
  - Decodes, logs, matches learned codes, applies the 10 s cooldown, and queues the event.
  - Done when: one press gives one event, and other remotes are ignored. Covers FR-01, FR-02, FR-03, FR-06, FR-11.
  - Status: code written and builds (`pio run -e doorbell`); the "done when" check needs the hardware.
- [ ] **T5.5 Write `notify.cpp`.** Owner: Dev. Deps: T5.4, T3.11.
  - TLS POST to `/ring`, 3 retries with backoff, and a queue of 5.
  - Done when: a press creates a ring in DynamoDB, and the event is sent once Wi-Fi recovers. Covers FR-07, FR-08.
  - Status: code written and builds (`pio run -e doorbell`); the "done when" check needs the hardware.
- [ ] **T5.6 Configure and flash the device.** Owner: You. Deps: T5.5.
  - Fill in `config.h` with Wi-Fi, the API invoke URL and the device key. Flash the board, then learn the doorbell code.
  - Done when: a real press alerts the phones.
- [ ] **T5.7 Keep-alive connection and ping (NFR-01).** Owner: Dev, then You. Deps: T5.5, T3.11.
  - `notify.cpp` keeps one TLS connection open and pings `POST /ring {"ping":true}` every 60 s; `ring_handler` answers a ping by warming its caches (design §3.3). Authorizer cache TTL raised to 3600 s.
  - You: paste the new `lambda_function.py` into `silent-ring-ring` and Deploy; change the authorizer TTL (`docs/aws-setup.md` 7d); flash the board.
  - Done when: serial shows `ring status=200, … kept-open connection` with under 500 ms after the press, and `connection closed after N s` lines (if any) show N above 60.
  - Status (2026-10-17): code written; `pytest` and `ruff` pass, `pio run -e doorbell` builds. Console changes and hardware check are open.

## Phase 6 — End-to-end testing and handover

- [ ] **T6.1 Samsung reliability matrix.** Owner: You. Deps: T4.12, T5.6.
  - Test each case:
    - (a) app in foreground
    - (b) app swiped away
    - (c) phone locked for 1 h
    - (d) `adb shell dumpsys deviceidle force-idle`
    - (e) silent mode
    - (f) Do Not Disturb on
  - Done when: every case alerts within 5 s. Covers NFR-01, NFR-02.
- [ ] **T6.2 Acknowledge test across 2 phones.** Owner: You. Deps: T6.1.
  - Done when: acking on phone A stops phone B within about 2 s, and both show "Seen by A".
- [ ] **T6.3 Reliability run.** Owner: You. Deps: T6.1.
  - Press the real button 20 times, spread over a day. Record latency and success.
  - Done when: at least 19 of 20 succeed, with p95 latency under 5 s. Covers NFR-01, NFR-03.
- [ ] **T6.4 24 h soak test.** Owner: You. Deps: T5.6.
  - Leave the ESP32 running with serial logging.
  - Done when: there are zero false rings. Covers NFR-04.
- [ ] **T6.5 Token pruning check.** Owner: You + Dev. Deps: T6.1.
  - Uninstall the app on one phone, then ring.
  - Done when: that device item is removed from DynamoDB.
- [ ] **T6.6 Final installation.** Owner: You.
  - Mount the ESP32 and receiver in a case near the door, on a permanent USB power supply. Put the phones' permission checklists into their final state.
  - Done when: the system has run for a week with no missed rings.
- [ ] **T6.7 Documentation.** Owner: Dev.
  - Add a README with setup (linking `docs/aws-setup.md` and `docs/firebase-setup.md`), pasting the Lambda code into the console, re-learning the code, rotating keys, and troubleshooting.

---

## Critical path

```
T0.2 → T1.1 → T1.3 → T5.1 … T5.6 ─┐
T2.0 → T2.1 → T2.3 → T3.11 ───────┼→ T6.1 → T6.3
T3.1 → T3.2 … T3.10 ──────────────┤
T4.1 … T4.12 ─────────────────────┘
```

Phases 1, 3 and 4 can run in parallel. **Start with T1.3 (capture the doorbell code).** It's the biggest unknown and confirms that the whole approach works.

## Backlog (version 2)
- ESP32 heartbeat and a "doorbell device offline" alert (`EventBridge Scheduler` + Lambda check).
- A local strobe or LED alert on the ESP32, as a fallback when there's no internet.
- Household code or QR registration, replacing open registration.
- iOS app.
- Multiple doorbells, with names (e.g. "Front door", "Back gate").
