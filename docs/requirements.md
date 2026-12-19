# Silent Ring — Requirements

## 1. Background

An elderly person in the house is hearing impaired and cannot hear the wireless doorbell.

The house has a wireless doorbell:
- An outdoor push button sends a 433 MHz radio signal when pressed.
- An indoor receiver hears that signal and plays a chime.

**Silent Ring** listens for the same radio signal with an ESP32 microcontroller and a 433 MHz receiver module. When it hears the doorbell, it sends a push notification through the cloud to every registered Android phone. On the elder's phone the alert is impossible to miss: it covers the full screen, flashes, rings and vibrates.

The existing doorbell is not modified. Silent Ring only listens.

## 2. Goals

| ID | Goal |
|----|------|
| G1 | The hearing-impaired person notices every doorbell press within a few seconds, even if the phone is locked or idle. |
| G2 | Other family members can also be notified, and can see whether the elder has seen the alert. |
| G3 | Running cost is close to zero. Hardware cost is minimal, using parts the household already owns. |
| G4 | Nothing on the existing doorbell is changed. |

## 3. Users

| User | Description | Needs |
|------|-------------|-------|
| **Elder** (primary) | Hearing-impaired. May have reduced eyesight and limited comfort with technology. Uses a Samsung Android phone. | A big visual alert they can't miss, strong vibration, one big button, no complicated screens. |
| **Family member** | Lives in or away from the house. | An optional notification when the bell rings, and a way to see whether the elder has seen it. |
| **Installer / admin** | The person building the system. | Simple setup, a way to learn the doorbell's code, easy diagnostics. |

## 4. Scope

### In scope (version 1)
- An ESP32 device that receives and decodes the doorbell's 433 MHz signal.
- A serverless AWS backend that records rings and sends push notifications.
- A Flutter Android app with registration, alerting, acknowledgement and ring history.

### Out of scope (version 1)
- An iOS app.
- A local-only (no internet) alert path.
- ESP32 heartbeat and "device offline" alerts.
- A physical strobe light or buzzer attached to the ESP32.
- Play Store publishing. The APK is sideloaded.
- AWS WAF.
- User accounts and logins.
- Household separation. Version 1 supports one household.

## 5. Functional requirements

### 5.1 Doorbell detection (ESP32 device)

| ID | Requirement | Priority |
|----|-------------|----------|
| FR-01 | The device shall receive 433.92 MHz OOK/ASK signals with the RXB12-style superheterodyne receiver module. | Must |
| FR-02 | The device shall decode the doorbell button's code. Expected format: EV1527 / PT2262 fixed code. | Must |
| FR-03 | The device shall trigger a ring only for learned codes and ignore all other 433 MHz codes. | Must |
| FR-04 | The device shall provide a **learn mode**: hold the BOOT button for 3 s, then press the doorbell, and the received code is saved to non-volatile memory (NVS). | Must |
| FR-05 | The device shall store up to 4 learned codes, so a second doorbell button can be added. | Should |
| FR-06 | One physical button press, which sends many repeated radio frames, shall produce exactly one ring event. Further matches within a **10 s cooldown** are ignored. | Must |
| FR-07 | On a ring, the device shall send an HTTPS request to the backend's `POST /ring` endpoint, authenticated with a device key. | Must |
| FR-08 | If sending fails, the device shall retry at least 3 times with backoff (1 s, 2 s, 4 s). | Must |
| FR-09 | The device shall reconnect to Wi-Fi automatically. It shall restart itself if Wi-Fi stays down for 5 minutes. | Must |
| FR-10 | The device shall show its state on an LED: <br>- solid: Wi-Fi OK <br>- slow blink: Wi-Fi down <br>- fast blink: learn mode <br>- single flash: ring sent | Should |
| FR-11 | The device shall log every decoded code to the USB serial port, for diagnostics. | Should |

### 5.2 Backend (AWS)

| ID | Requirement | Priority |
|----|-------------|----------|
| FR-20 | The backend shall expose an HTTPS API for the device and the app. | Must |
| FR-21 | `POST /ring` shall accept only requests carrying the **device key**. | Must |
| FR-22 | The backend shall ignore a ring that arrives within 10 s of the previous ring, as a server-side duplicate guard. | Must |
| FR-23 | The backend shall store each ring with its timestamp, its status (`ringing` / `acked`), and the acknowledgement details. | Must |
| FR-24 | On a ring, the backend shall send a high-priority **FCM data message** to every registered phone. | Must |
| FR-25 | Push messages shall expire after **60 s**. A doorbell alert that arrives late is not useful. | Must |
| FR-26 | The backend shall remove a registered phone when FCM reports its token as invalid or unregistered. | Must |
| FR-27 | `POST /devices` shall register or update a phone: device ID, FCM token, name, alert mode. | Must |
| FR-28 | `DELETE /devices/{deviceId}` shall unregister a phone. | Must |
| FR-29 | `GET /rings` shall return ring history, newest first, with paging. | Must |
| FR-30 | `POST /rings/{ringId}/ack` shall mark a ring as acknowledged by a named phone. Only the first acknowledgement is recorded. | Must |
| FR-31 | On acknowledgement, the backend shall push an `ack` message to all other registered phones. | Must |
| FR-32 | Rings shall be deleted automatically after **90 days**. | Should |

### 5.3 Mobile app (Flutter, Android)

| ID | Requirement | Priority |
|----|-------------|----------|
| FR-40 | **Open registration.** On first launch the app registers itself with the backend. No login is required. | Must |
| FR-41 | During onboarding the user enters a **name for the phone** (e.g. "Grandma", "Ravi") and picks an **alert mode**. | Must |
| FR-42 | **Alert modes**, chosen per phone: <br>- **Full alarm** <br>- **Normal notification** | Must |
| FR-43 | **Full alarm** shall: <br>- show a full-screen alert over the lock screen <br>- turn the screen on <br>- animate a high-visibility orange background (breathing gradient and ripple rings, "Calm Care" design) <br>- play a loud tone at alarm volume, even if the ringer is silent <br>- vibrate <br>The sound and vibration last **7 s** (changed from 60 s on 2026-11-22) and then stop. The alert stays on screen until acknowledged; the notification stays up until acknowledged or for 60 s. | Must |
| FR-44 | **Normal notification** shall show a standard high-priority notification with sound and vibration. | Must |
| FR-45 | The alert screen shall show "SOMEONE IS AT THE DOOR", the ring time, and one large **"I'VE SEEN IT"** button. | Must |
| FR-46 | Pressing "I'VE SEEN IT" shall stop the sound and vibration on this phone and send the acknowledgement to the backend. | Must |
| FR-47 | When another phone acknowledges, this phone shall stop its alarm and show "Seen by <name>". | Must |
| FR-48 | The home screen shall show a status card and the ring history. Each ring shows its time, plus who saw it and when, or "Not acknowledged". | Must |
| FR-49 | History shall refresh when the app opens, on pull-to-refresh, and when a ring or ack push arrives. | Must |
| FR-50 | The app shall re-register when FCM issues a new token, and on every app start. | Must |
| FR-51 | **Settings** shall allow: <br>- changing the name and mode <br>- sending a local test alert <br>- viewing the permission checklist <br>- unregistering <br>- viewing the app version | Must |
| FR-52 | Onboarding and settings shall include a **permission checklist**, with a guided link to each setting: <br>- notifications <br>- full-screen intent <br>- battery "Unrestricted" <br>- Samsung "Sleeping apps" exclusion <br>- Do Not Disturb override | Must |
| FR-53 | The home status card shall show a warning if any required permission is missing. | Should |

## 6. Non-functional requirements

| ID | Category | Requirement |
|----|----------|-------------|
| NFR-01 | Latency | Button press to phone alert: **under 5 s** (95th percentile), with normal Wi-Fi and mobile data. |
| NFR-02 | Reliability | The alert must be delivered when: <br>- the app is closed or swiped away <br>- the phone is locked <br>- the phone is in Doze <br>- the ringer is silent or Do Not Disturb is on |
| NFR-03 | Reliability | At least **19 out of 20** real button presses reach the elder's phone during end-to-end testing. |
| NFR-04 | Accuracy | **Zero** false rings from unrelated 433 MHz signals over a 24 h soak test. |
| NFR-05 | Security | Separate keys for the device and the app. The app key can't trigger rings. |
| NFR-06 | Security | Secrets (Firebase service account, API keys) are stored only in AWS SSM Parameter Store as SecureStrings. They are never committed to git or built into the app. |
| NFR-07 | Security | Each Lambda function has a least-privilege IAM role. |
| NFR-08 | Security | API throttling limits abuse: 5 requests/s, burst of 10. |
| NFR-09 | Cost | Cloud running cost about ₹0 a month, within the AWS and Firebase free tiers. |
| NFR-10 | Accessibility | Alert text at about 48 logical px, auto-shrinking to fit (`FittedBox`) when the system font size is large. <br>Body text contrast at least 7:1. <br>Alert title contrast at least 4.4:1 (large bold text). <br>Touch targets at least 72 dp tall on the alert screen. <br>Animations respect Android's "Remove animations" setting. |
| NFR-11 | Maintainability | Cloud resources are created by hand in the AWS and Firebase consoles; no infrastructure as code is used. Step-by-step checklists (`docs/aws-setup.md`, `docs/firebase-setup.md`) list every resource's exact name and settings, so the setup can be repeated. All Lambda code is one Python file (`backend/src/lambda_function.py`), pasted into the Lambda console code editor for each function, with no third-party dependencies to package. |
| NFR-12 | Observability | CloudWatch logs for every function, and an FCM delivery-failure metric. No alarms or alert emails in version 1 (the user's choice). |
| NFR-13 | Power | The device runs on a standard 5 V USB phone charger. |

## 7. Constraints

| ID | Constraint |
|----|------------|
| C-01 | Doorbell frequency: **433 MHz**, as labelled on the unit. |
| C-02 | Receiver: the user's red **RXB12-style superheterodyne** 433 MHz module. |
| C-03 | Microcontroller: the user's **38-pin ESP32-DevKitC clone** (ESP-WROOM-32, CP2102, micro-USB). |
| C-04 | Cloud: **AWS serverless**. API Gateway HTTP API, Lambda, DynamoDB, SSM. |
| C-05 | Push: **Firebase Cloud Messaging**, called directly from Lambda through the FCM HTTP v1 API. No AWS SNS. The Firebase project stays on the free Spark plan. |
| C-08 | Lambda functions are written in **Python** (runtime `python3.13`). |
| C-06 | App: **Flutter**, Android only for version 1. |
| C-07 | The elder's phone is a **Samsung** (One UI). |

## 8. Assumptions

| ID | Assumption |
|----|------------|
| A-01 | The doorbell uses a fixed (non-rolling) code. Most cheap wireless doorbells do. |
| A-02 | Home Wi-Fi reaches the ESP32's mounting spot, and the house has a working internet connection. |
| A-03 | The ESP32 can be placed within about 10 m of the doorbell button. |
| A-04 | Registered phones have internet access (Wi-Fi or mobile data). |
| A-05 | The user accepts that, with open registration, anyone holding the APK can register a phone. |

## 9. Acceptance criteria (summary)

1. Ten presses of the real doorbell button produce exactly 10 rings, and the elder's phone shows the full-screen alarm each time.
2. The alarm appears within 5 s with the app swiped away, the phone locked, and in forced Doze.
3. The alarm is audible with the ringer on silent.
4. Acknowledging on one phone stops the alarm on the other phones within about 2 s, and every phone shows "Seen by <name>".
5. Ring history shows every ring with its acknowledgement status.
6. A request to `/ring` with the app key or a wrong key is rejected with 403, and a request with no key with 401.
7. No false rings over a 24 h soak test.
