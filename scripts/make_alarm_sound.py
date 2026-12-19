"""Generate app/android/app/src/main/res/raw/doorbell_alarm_7s.wav.

A loud two-tone "ding-dong" chime (2.4 s), repeated to fill exactly 7 s. The
doorbell_alarm_v2 channel plays it once (no insistent flag), so the alarm rings
for 7 s and then goes quiet (FR-43). Standard library only:
py -3.13 scripts/make_alarm_sound.py
"""

import math
import struct
import wave
from pathlib import Path

RATE = 22050
OUT = Path(__file__).resolve().parents[1] / "app/android/app/src/main/res/raw/doorbell_alarm_7s.wav"
LENGTH = 7.0  # seconds of ringing (FR-43)


def tone(freq: float, start: float, length: float, total: float) -> list[float]:
    """A bell-like tone: fundamental plus two partials with exponential decay."""
    out = [0.0] * int(total * RATE)
    for i in range(int(length * RATE)):
        t = i / RATE
        env = math.exp(-3.0 * t) * min(1.0, t / 0.005)
        s = (
            math.sin(2 * math.pi * freq * t)
            + 0.5 * math.sin(2 * math.pi * freq * 2.0 * t)
            + 0.25 * math.sin(2 * math.pi * freq * 3.0 * t)
        )
        j = int(start * RATE) + i
        if j < len(out):
            out[j] = env * s
    return out


def main() -> None:
    total = 2.4
    ding = tone(659.25, 0.0, 1.2, total)  # E5
    dong = tone(523.25, 0.6, 1.8, total)  # C5
    chime = [a + b for a, b in zip(ding, dong)]
    mix = (chime * math.ceil(LENGTH / total))[: int(LENGTH * RATE)]
    fade = int(0.05 * RATE)  # avoid a click where the last chime is cut off
    for i in range(fade):
        mix[-fade + i] *= 1 - i / fade
    peak = max(abs(x) for x in mix)
    frames = b"".join(struct.pack("<h", int(32000 * x / peak)) for x in mix)
    OUT.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(OUT), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(frames)
    print(f"wrote {OUT} ({len(frames)} bytes)")


if __name__ == "__main__":
    main()
