#!/usr/bin/env python3
"""Generate LittleLaw's short, original two-tone message chime (mono WAV)."""
from __future__ import annotations

import math
import struct
import wave
from pathlib import Path

RATE = 44100
DURATION = 0.52
OUT = Path(__file__).resolve().parents[1] / "assets" / "audio" / "message.wav"


def envelope(t: float, start: float, length: float) -> float:
    local = t - start
    if local < 0 or local >= length:
        return 0.0
    attack = min(1.0, local / 0.012)
    release = max(0.0, 1.0 - local / length)
    return attack * release * release


def main() -> None:
    OUT.parent.mkdir(parents=True, exist_ok=True)
    frames = bytearray()
    for index in range(int(RATE * DURATION)):
        t = index / RATE
        first = envelope(t, 0.0, 0.25) * (
            math.sin(2 * math.pi * 659.25 * t)
            + 0.22 * math.sin(2 * math.pi * 1318.5 * t)
        )
        second = envelope(t, 0.17, 0.35) * (
            math.sin(2 * math.pi * 880.0 * (t - 0.17))
            + 0.18 * math.sin(2 * math.pi * 1760.0 * (t - 0.17))
        )
        sample = int(max(-1.0, min(1.0, 0.30 * (first + second))) * 32767)
        frames.extend(struct.pack("<h", sample))
    with wave.open(str(OUT), "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(RATE)
        wav.writeframes(frames)
    print(f"{OUT} ({OUT.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
