# Silent Ring — RF capture log

Results of task T1.3 (capture the doorbell code) and T1.4 (range test). Fill this in from the sniffer's serial output (`pio device monitor -b 115200`).

## Doorbell details

| Field | Value |
|-------|-------|
| Doorbell make / model | |
| Frequency on label | 433 MHz |
| Receiver power | 3V3 (no divider) |
| Date captured | 2026-10-02 |

## Decoded code (env `sniffer`)

| Field | Value |
|-------|-------|
| value (decimal) | 10509090 |
| hex | 0xA05B22 |
| bits | 24 (binary `101000000101101100100010`) |
| protocol | 1 (rc-switch; EV1527 / PT2262-style fixed code) |
| pulse (µs) | 301–302 |
| Frames per press (approx.) | Usually 13–19 decoded over ~1.0–1.5 s; one press (4) gave only 3. Frames are ~78 ms apart; gaps of ~117/155 ms are missed frames. |

## T1.3 — 10 presses near the ESP32

| Press | Value seen | Notes |
|-------|------------|-------|
| 1 | 10509090 | 16 frames, ms 11475–12911 |
| 2 | 10509090 | 17 frames, ms 31005–32441 |
| 3 | 10509090 | 13 frames, ms 79041–80399 |
| 4 | 10509090 | only 3 frames, ms 96240–97016 (quick tap or weak reception?) |
| 5 | 10509090 | 10 frames, ms 125205–126486 |
| 6 | 10509090 | 19 frames, ms 382258–383694 |
| 7 | 10509090 | 17 frames, ms 395686–397160 |
| 8 | 10509090 | 16 frames, ms 407478–408953 |
| 9 | 10509090 | 19 frames, ms 419865–421340 |
| 10 | 10509090 | 16 frames, ms 431468–432865 |
| 11 | 10509090 | 15 frames, ms 469555–470797 (extra press) |

Result: **11 / 11** decoded with the same value (161 frames, all `10509090`, no corrupted values). No other codes were seen during the ~8 minute capture.

## T1.4 — 10 presses at the mounting spot

Mounting spot: ______. Distance to the button: ___ m.

Result: __ / 10 decoded.

## Other codes seen while idle

Unrelated 433 MHz codes picked up in the house (neighbours' remotes, weather sensors). Useful for checking FR-03 / NFR-04.

| Value | bits | protocol | Likely source |
|-------|------|----------|---------------|
| | | | |

## Raw capture (only if nothing decodes)

Paste a few frames from env `sniffer_raw` here.

```
```
