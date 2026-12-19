# Silent Ring — Hardware wiring guide

Step-by-step guide to connecting the 433 MHz receiver to the ESP32 (task T1.1), testing it (T1.3–T1.5) and placing the finished device. The design reference is [design §2](../docs/design.md#2-hardware-design). Photos of the actual parts are in [docs/hardware-components/](../docs/hardware-components/).

**You only need 3 wires and 1 antenna.** No breadboard and no soldering on the ESP32 itself.

---

## 1. What you need

| ✓ | Part | Notes |
|---|------|-------|
| ☐ | ESP32-DevKitC clone, 38-pin (ESP-WROOM-32, CP2102, micro-USB) | The black board |
| ☐ | Red RXB12-style 433 MHz receiver | The red board with the `RX12 434M` crystal |
| ☐ | 3 × **female-to-female** jumper wires (Dupont), 10–20 cm | Both boards have male pins, so these push straight on |
| ☐ | 17.3 cm of **solid-core** wire, about 0.5–1 mm thick | The antenna. Solid core stays straight; stranded wire works but droops. |
| ☐ | Micro-USB cable **that carries data** | Some cheap cables are charge-only and the COM port never appears |
| ☐ | 5 V USB phone charger | For permanent use after testing (NFR-13) |
| ☐ | Soldering iron + solder | Only for the antenna (see §5 for a no-solder option) |
| ☐ | Ruler or measuring tape | For the antenna length |
| ☐ | Optional: multimeter | To identify the receiver's pins if they aren't labelled |
| ☐ | Optional: 10 kΩ + 20 kΩ resistors | Only if range is poor at 3.3 V (§8) |
| ☐ | Optional: LED + 330 Ω resistor | Only if the board has no LED on GPIO 2 (§7) |

> **Breadboard warning:** the 38-pin ESP32 is too wide for a standard breadboard. It covers every hole on both sides, so nothing else can plug in. Use female-to-female jumpers directly on the header pins instead.

---

## 2. Before you start

1. **Unplug the USB cable** whenever you connect or move a wire.
2. Touch a grounded metal object (a tap or a radiator) before handling the boards, to discharge static.
3. Never connect anything to these ESP32 pins:
   - `SD0`, `SD1`, `SD2`, `SD3`, `CMD`, `CLK`: wired to the internal flash. Touching them crashes or bricks the board until it's reflashed.
   - `TXD`, `RXD`: the USB serial log.
4. **Never feed 5 V into an ESP32 GPIO pin.** The ESP32's inputs are 3.3 V only. The standard wiring below powers the receiver from 3.3 V, so its DATA output is safe.
5. Getting VCC and GND the wrong way round can destroy the receiver. Check §4 twice.

---

## 3. Know the ESP32 pins

Hold the board with the **metal ESP-32 module (antenna end) at the top** and the micro-USB socket at the bottom. Pin names are printed on the board next to each pin.

```
              ┌─────────────────────────────┐
              │   ESP-32 module (antenna)   │
   ┌──────────┴─────────────────────────────┴──────────┐
 1 │● 3V3   ◄── receiver VCC                     GND ●│
 2 │● EN                                         G23 ●│
 3 │● SP                                         G22 ●│
 4 │● SN                                         TXD ●│  don't use
 5 │● G34                                        RXD ●│  don't use
 6 │● G35                                        G21 ●│
 7 │● G32                                        GND ●│
 8 │● G33                                        G19 ●│
 9 │● G25                                        G18 ●│
10 │● G26                                         G5 ●│
11 │● G27   ◄── receiver DATA                    G17 ●│
12 │● G14                                        G16 ●│
13 │● G12                                         G4 ●│
14 │● GND   ◄── receiver GND                      G0 ●│  BOOT button
15 │● G13                                         G2 ●│  onboard LED
16 │● SD2   don't use                            G15 ●│
17 │● SD3   don't use                            SD1 ●│  don't use
18 │● CMD   don't use                            SD0 ●│  don't use
19 │● V5    (5 V option, §8)                     CLK ●│  don't use
   │          [RST]    [micro-USB]    [BOOT]          │
   └────────────────────────────────────────────────────┘
```

All three connections are on the **left** header, counting down from the antenna end:

| ESP32 pin | Left-header position | Connects to |
|-----------|----------------------|-------------|
| `3V3` | 1 (top) | Receiver VCC |
| `G27` | 11 | Receiver DATA |
| `GND` | 14 (between `G12` and `G13`) | Receiver GND |

The firmware expects DATA on GPIO 27 (`RF_PIN` in `firmware/platformio.ini`). GPIO 27 isn't a strapping pin, so it doesn't interfere with booting.

---

## 4. Identify the receiver pins

The receiver has 8 pins in two groups of 4, one group at each end of the board.

### Step 4a — look for labels

Check **both sides** of the red board, including the underside, for printed labels such as `GND`, `DATA`/`DAT`/`DO`, `VCC`/`+5V` and `ANT`. If you find labels, use them and skip to §5.

### Step 4b — the usual RXB12 / RXB6 layout

Most modules of this type are laid out like this:

```
   Group A ("data end")            Group B ("antenna end")
   ┌─────┬──────┬──────┬─────┐     ┌─────┬─────┬─────┬─────┐
   │ GND │ DATA │ DATA │ VCC │     │ VCC │ GND │ GND │ ANT │
   └─────┴──────┴──────┴─────┘     └─────┴─────┴─────┴─────┘
```

- The two DATA pins are the same signal; use either one.
- Both VCC pins and all three GND pins are connected internally. You only need **one** VCC and **one** GND.
- ANT is an **outer** pin of group B.

### Step 4c — confirm with a multimeter (if there are no labels)

Set the multimeter to continuity (beep) mode. **Nothing should be powered.**

| Test | Expected result |
|------|-----------------|
| The 2 middle pins of one group | Beep: these are **DATA + DATA** → that's group A |
| The 2 middle pins of the other group | Beep: these are **GND + GND** → that's group B |
| A group-B middle pin to each outer pin of group A | Beeps with one of them → that outer pin is **GND**; the other outer pin of group A is **VCC** |
| Group-A VCC to each outer pin of group B | Beeps with one → that's group-B **VCC**; the remaining outer pin of group B is **ANT** |

If the results don't match this pattern, stop and look up your module's datasheet, or share a photo of both sides before wiring.

Write down what you found:

| Receiver pin | Group / position | Confirmed by (label / multimeter) |
|--------------|------------------|-----------------------------------|
| VCC | | |
| DATA | | |
| GND | | |
| ANT | | |

---

## 5. Wire it up

USB unplugged. Use three different jumper colours if you can (red = VCC, black = GND, yellow = DATA).

| Step | From (receiver) | Wire | To (ESP32) |
|------|-----------------|------|------------|
| 1 | **GND** | black | **`GND`**, left pin 14 |
| 2 | **VCC** | red | **`3V3`**, left pin 1 |
| 3 | **DATA** (either one) | yellow | **`G27`**, left pin 11 |

```
  RXB12 receiver                      ESP32 (left header)
  ┌──────────────┐
  │          VCC ●──── red ─────────► ● 3V3  (pin 1)
  │         DATA ●──── yellow ──────► ● G27  (pin 11)
  │          GND ●──── black ───────► ● GND  (pin 14)
  │          ANT ●──┐
  └──────────────┘  │
                    │  17.3 cm straight wire
                    │
                    ▼
```

Push each jumper fully onto its pin. It should feel firm and not wobble.

### Antenna

The antenna makes the biggest difference to range. A quarter wavelength at 433.92 MHz is **17.3 cm**.

1. Cut a piece of solid-core wire a little longer than 17.3 cm.
2. Strip about 3 mm from one end and solder it to the **ANT** pin.
3. Measure **17.3 cm from the solder joint** to the tip, and cut it there. Don't strip the far end.
4. Keep it **straight**. Don't coil or fold it.

**No-solder option:** push the stripped end into a spare female jumper's socket and slide that onto ANT. Then measure 17.3 cm from the ANT pin, **counting the jumper's own wire**, and trim the antenna wire so the total is 17.3 cm. Soldering is more reliable for permanent use.

---

## 6. Check before powering up

| ✓ | Check |
|---|-------|
| ☐ | Receiver VCC goes to `3V3` (left pin 1), **not** `V5` (left pin 19) |
| ☐ | Receiver GND goes to `GND` (left pin 14) |
| ☐ | Receiver DATA goes to `G27` (left pin 11), **not** `G26` or `G14` next to it |
| ☐ | Nothing is connected to `SD0–SD3`, `CMD`, `CLK`, `TXD` or `RXD` |
| ☐ | No bare wire ends or pins are touching each other |
| ☐ | The antenna is soldered to ANT, 17.3 cm long, and straight |

---

## 7. First power-up and test

### 7a — connect and flash the sniffer

1. Install the **Silicon Labs CP210x VCP driver** if you haven't already (task T0.2).
2. Plug the ESP32 into the PC. A new COM port should appear in Device Manager → *Ports (COM & LPT)* as "Silicon Labs CP210x USB to UART Bridge". If nothing appears, try another cable (many are charge-only).
3. From the `firmware/` folder:
   ```
   pio run -e sniffer -t upload
   ```
   If it stalls at `Connecting……`, **hold BOOT** until the upload starts, then let go.
4. Open the serial monitor:
   ```
   pio device monitor -b 115200
   ```
   Press **RST** on the board. You should see `Silent Ring sniffer (rc-switch decode mode)`.

### 7b — check the LED (T1.5)

At boot the sniffer **blinks GPIO 2 three times**.

- **You see 3 blinks:** the board has a user LED on GPIO 2. Nothing more to do.
- **No blinks (only the power LED is on):** fit an external LED:
  ```
  G2 (right header) ──[330 Ω]──►|── GND
                              LED: long leg (+) toward the resistor
  ```
  G2 is a strapping pin, but it's fine as an output, and a resistor + LED to GND keeps it low at boot, which is what the ESP32 expects.

### 7c — capture the doorbell code (T1.3)

1. Hold the doorbell button about 1–2 m from the receiver.
2. Press it 10 times, a few seconds apart.
3. Each press should print several identical lines, for example:
   ```
   #1 ms=5321 value=5592405 hex=0x555555 bits=24 protocol=1 pulse=350us bin=0101...
   ```
4. Record the results in [docs/rf-capture.md](../docs/rf-capture.md).

If nothing prints, check §10, then try the raw build: `pio run -e sniffer_raw -t upload`.

### 7d — range test at the mounting spot (T1.4)

Put the ESP32 where it will live (§9), powered by the USB charger or a long cable to the PC, and press the doorbell 10 times **from where the button is actually mounted**. You need 10 out of 10. If you get fewer, try moving the device or the antenna first, then §8.

---

## 8. Optional: 5 V receiver power for more range

Superheterodyne receivers are specified for 5 V. They usually work at 3.3 V, but with less range. Only make this change if T1.4 fails.

At 5 V the DATA output swings up to 5 V, which would damage the ESP32 input. A **voltage divider** brings it down to about 3.3 V (5 V × 20 k / (10 k + 20 k) ≈ 3.33 V).

USB unplugged, then:

1. Move the receiver's **VCC** wire from `3V3` (left pin 1) to **`V5`** (left pin 19).
2. Remove the DATA jumper and build the divider:

```
Receiver DATA ──[10 kΩ]──┬──► G27 (left pin 11)
                         │
                      [20 kΩ]
                         │
                        GND (left pin 14, shared with the receiver GND)
```

Use a small piece of stripboard or solder the resistors in-line with heat-shrink. Without a breadboard, a common approach is:
- solder the 10 kΩ in series in the DATA wire,
- solder one leg of the 20 kΩ to the G27 side of that joint,
- connect its other leg to a GND wire.

**Check with a multimeter before connecting to G27:** with the receiver powered and the divider output disconnected from G27, DATA should read no more than about 3.4 V at the divider output, even while pressing the doorbell.

Note in [docs/rf-capture.md](../docs/rf-capture.md) that the receiver is on V5 with the divider.

---

## 9. Placement and permanent install

| Do | Don't |
|----|-------|
| Indoors, within about **10 m** of the doorbell button, with as few walls between them as possible | Inside a metal box, behind a fridge or TV, or next to a microwave |
| Antenna **vertical** and straight (the button transmits with a vertical antenna in most units) | Coil the antenna, or run it along a metal surface |
| Antenna **away from the ESP32's own antenna** (the metal module end): a few cm at least | Lay the antenna across the ESP32 module |
| In reach of a strong **2.4 GHz** Wi-Fi signal | Rely on a 5 GHz-only network; the ESP32 can't use it |
| Powered from a reliable **5 V USB phone charger** into the micro-USB socket | Power it from a laptop that sleeps, or a USB port that turns off |
| Somewhere the LED is visible and the **BOOT** button is reachable (for learn mode) | Glue the board down before the T1.4 range test passes |

For a tidy install, a small plastic project box with a hole for the antenna and one for the USB cable works well. Plastic doesn't block 433 MHz; metal does. Fix the jumper wires with a dab of hot glue on the plastic housings (not on the pins) so they can't wiggle loose.

---

## 10. Troubleshooting

| Symptom | Likely cause | Fix |
|---------|--------------|-----|
| No COM port appears | Missing CP210x driver, or a charge-only cable | Install the Silicon Labs CP210x driver; try another cable |
| Upload stalls at `Connecting……` | Board not entering download mode | Hold **BOOT** when it says `Connecting`, release once writing starts |
| Board keeps rebooting, or nothing in the serial log | A wire on a flash pin (`SD0–SD3`, `CMD`, `CLK`), or a short | Unplug and re-check §6 |
| Sniffer runs but nothing decodes | DATA on the wrong pin, receiver not powered, or the doorbell uses an unusual encoding | Confirm DATA is on `G27`; measure ~3.3 V between receiver VCC and GND; then try `sniffer_raw` |
| Decodes up close but not from the button's location | Range | Straighten the antenna and make it vertical, move the device, then §8 (5 V + divider) |
| Random codes appear with no button pressed | Normal: neighbours' remotes, weather sensors and noise | The firmware ignores codes it hasn't learned. Note them in `docs/rf-capture.md` (other codes). |
| Receiver gets hot | VCC and GND swapped | Unplug immediately and re-check §4. The module may be damaged. |
| LED never blinks at boot | No user LED on GPIO 2 on this clone | Fit an external LED (§7b) |

---

## 11. What's next

Once T1.1–T1.5 pass:
- Fill in `firmware/include/config.h` (Wi-Fi, API URL, device key).
- Flash the production firmware with `pio run -e doorbell -t upload`.
- Hold **BOOT** for 3 s (the LED blinks fast), then press the doorbell to teach it the code (T5.6).

LED meanings in the production firmware:

| LED | Meaning |
|-----|---------|
| Solid | Wi-Fi connected, ready |
| Slow blink (1 s) | Wi-Fi down, reconnecting (restarts after 5 minutes) |
| Fast blink | Learn mode (30 s): press the doorbell now |
| Off–on–off flash | Ring sent to the phones |
