#!/usr/bin/env python3
"""Makes the app's two sounds from scratch: plucked wood, no samples. Run from the project folder.
message: two notes up. timer: three, twice over and pushed louder, so it carries over a gym's music."""
import math, random, struct, subprocess, tempfile, wave, os
RATE = 44100

def pluck(out, at, freq, loud, length):
    """A struck wooden bar: a round fundamental, two inharmonic overtones that die fast, and a soft tap."""
    rnd = random.Random(int(freq)); start = int(at * RATE); tap = 0.0
    for i in range(int(length * RATE)):
        if start + i >= len(out): break
        t = i / RATE
        rise = min(t / 0.003, 1)
        s = math.sin(2 * math.pi * freq * t) * math.exp(-t * 6.5)
        s += 0.28 * math.sin(2 * math.pi * freq * 3.93 * t) * math.exp(-t * 22)
        s += 0.08 * math.sin(2 * math.pi * freq * 9.2 * t) * math.exp(-t * 55)
        tap = tap * 0.8 + rnd.uniform(-1, 1) * 0.2
        s += tap * math.exp(-t * 120)
        out[start + i] += s * rise * loud

def make(name, seconds, notes, push=1.0):
    out = [0.0] * int(seconds * RATE)
    for n in notes: pluck(out, *n)
    # A small room: two quiet reflections.
    for gap, g in ((0.031, 0.16), (0.057, 0.09)):
        d = int(gap * RATE)
        for i in range(len(out) - 1, d - 1, -1): out[i] += out[i - d] * g
    fade = int(0.08 * RATE)
    for i in range(fade): out[-1 - i] *= i / fade
    top = max(map(abs, out))
    # Pushed past full and rounded off: louder all the way through, not only at the first knock.
    if push > 1: out = [math.tanh(s / top * push) for s in out]; top = max(map(abs, out)) * 0.7 / 0.97
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, "s.wav")
        with wave.open(p, "wb") as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
            w.writeframes(b"".join(struct.pack("<h", int(s / top * 0.7 * 32767)) for s in out))
        subprocess.run(["afconvert", "-f", "caff", "-d", "ima4", p, f"App/Resources/Sounds/{name}.caf"], check=True)

E5, B5, FS5, CS6 = 659.26, 987.77, 739.99, 1108.73
make("message", 0.75, [(0.0, E5, 0.8, 0.7), (0.11, B5, 1.0, 0.64)])
TIMER = [(0.0, FS5, 0.9, 0.6), (0.16, B5, 0.9, 0.6), (0.32, CS6, 1.0, 1.1)]
make("timer", 2.4, TIMER + [(at + 0.85, *n) for at, *n in TIMER], push=2.5)
