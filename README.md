# Silent Ring

Alerts a hearing-impaired person when the wireless doorbell rings.

An ESP32 with a 433 MHz receiver listens for the doorbell button's radio signal and calls an AWS serverless backend. The backend sends a Firebase Cloud Messaging alert to every registered Android phone, and the Flutter app shows a full-screen alarm with sound and vibration. The existing doorbell is not modified.

```
[Doorbell button] ~433 MHz~> [ESP32 + RXB12] --HTTPS--> [API Gateway → Lambda → DynamoDB]
                                                                     │
                                         [Android app] <--FCM push---┘
```

## Repository layout

| Folder | Contents |
|--------|----------|
| `docs/` | Requirements, design, task list, UI options and prototype |
| `firmware/` | PlatformIO + Arduino firmware for the ESP32 (`sniffer` env for RF discovery) |
| `backend/` | Python 3.13 Lambda functions and tests |
| `app/` | Flutter Android app |
| `scripts/` | PowerShell helpers |
| `hardware/` | Wiring, parts list, enclosure |

## Getting started

See [docs/tasks.md](docs/tasks.md) for the build order. All cloud resources are created by hand in the AWS and Firebase consoles; there is no infrastructure as code.

### RF sniffer (find the doorbell's code)

1. Wire the receiver: VCC → `3V3`, GND → `GND`, DATA → `G27`, plus a 17.3 cm antenna. Step-by-step guide: [hardware/wiring.md](hardware/wiring.md).
2. From `firmware/`:
   - `pio run -e sniffer -t upload` (hold BOOT if it stalls at "Connecting…")
   - `pio device monitor -b 115200`
3. Press the doorbell and note the `value / bits / protocol / pulse` line.
4. If nothing decodes, flash the raw-timing build instead: `pio run -e sniffer_raw -t upload`.

Record the result in [docs/rf-capture.md](docs/rf-capture.md).

Full setup, deployment and troubleshooting notes will be added as each part is built (task T6.7).

## Secrets

Never commit `firmware/include/config.h`, `google-services.json`, Firebase service-account JSON, or the device and app keys. They live in AWS SSM Parameter Store.
