#!/usr/bin/env python3
"""The film's soundtrack, made from scratch: plucked wood like the app's own sounds, no samples.
96 BPM, E major, 80 seconds, so a bar is 2.5 s and every cut lands on one.
python3 Tools/film/music.py out.wav   (needs numpy)"""
import sys, wave
import numpy as np

R, BEAT, BAR, LEN = 48000, 0.625, 2.5, 80.0
N = int(LEN * R)
rng = np.random.default_rng(9)
hz = lambda m: 440 * 2 ** ((m - 69) / 12)
dry, wet = np.zeros((N, 2)), np.zeros((N, 2))   # `wet` also goes to the room

def put(x, at, gain, pan=0.0, room=0.3):
    s = int(at * R)
    if s >= N or s < 0: return
    x = x[:N - s]
    st = np.stack([x * np.cos((pan + 1) * np.pi / 4), x * np.sin((pan + 1) * np.pi / 4)], 1) * gain * 1.414
    dry[s:s + len(x)] += st
    wet[s:s + len(x)] += st * room

def t(sec): return np.arange(int(sec * R)) / R
def lowpass(x, k):   # a moving average, run twice
    for _ in range(2): x = np.convolve(x, np.ones(k) / k, "same")
    return x

def wood(m, sec=1.1, bright=1.0):
    x, f = t(sec), hz(m)
    y = np.sin(2 * np.pi * f * x) * np.exp(-x * 5.5) + 0.26 * bright * np.sin(2 * np.pi * f * 3.93 * x) * np.exp(-x * 20) + 0.07 * bright * np.sin(2 * np.pi * f * 9.2 * x) * np.exp(-x * 55)
    y += lowpass(rng.uniform(-1, 1, len(x)), 5) * np.exp(-x * 130) * 0.5
    return y * np.minimum(x / 0.002, 1)

def bass(m, sec):
    x, f = t(sec), hz(m)
    y = np.sin(2 * np.pi * f * x) + 0.35 * np.sin(4 * np.pi * f * x) * np.exp(-x * 5) + 0.12 * np.sin(6 * np.pi * f * x) * np.exp(-x * 9)
    return np.tanh(y * 1.2) * np.minimum(x / 0.006, 1) * np.exp(-x * 1.4) * np.clip((sec - x) / 0.05, 0, 1)

def pad(notes, sec):
    x = t(sec); y = np.zeros(len(x))
    for m in notes:
        for d in (-0.05, 0.04): y += sum(np.sin(2 * np.pi * hz(m + d) * h * x + m) / h ** 2.2 for h in (1, 2, 3))
    return y / len(notes) * np.clip(x / 0.5, 0, 1) * np.clip((sec - x) / 0.5, 0, 1)

def kick():
    x = t(0.32); return np.sin(2 * np.pi * (48 * x + 70 / 28 * (1 - np.exp(-28 * x)))) * np.exp(-x * 11) * np.minimum(x / 0.001, 1)
def clap():
    x = t(0.22); n = rng.uniform(-1, 1, len(x)); n -= lowpass(n, 24)
    return n * (np.exp(-x * 26) + 0.7 * np.exp(-np.abs(x - 0.012) * 300) + 0.5 * np.exp(-np.abs(x - 0.024) * 300)) * 0.55
def shaker(l=0.06):
    x = t(l); n = rng.uniform(-1, 1, len(x)); return (n - lowpass(n, 4)) * np.sin(np.pi * np.minimum(x / l, 1)) ** 2
def thud():        # a piece of cloth landing
    x = t(0.25); n = lowpass(rng.uniform(-1, 1, len(x)), 26)
    return (n * 3.2 + 0.7 * np.sin(2 * np.pi * 82 * x)) * np.exp(-x * 24)
def tick(p=1.0):   # one stitch
    x = t(0.03); return (np.sin(2 * np.pi * 2600 * p * x) * 0.6 + rng.uniform(-1, 1, len(x)) * 0.3) * np.exp(-x * 220)
def sew(at, gain=1.0):
    put(thud(), at, 0.62 * gain, 0, 0.2)
    for i in range(6): put(tick(1 + i * 0.03), at + 0.18 + i * 0.075, 0.13 * gain, -0.4 + i * 0.16, 0.25)

# E, C#m, A, B: root, voicing, and the tune's notes above it
CH = [(40, [64, 68, 71], [76, 80, 83, 87]), (37, [61, 68, 71], [76, 80, 83, 85]), (33, [61, 64, 69], [76, 81, 85, 83]), (35, [63, 66, 71], [75, 78, 83, 82 + 1])]
swing = lambda b: b * BEAT + (0.045 if round(b * 2) % 2 else 0)
PAT = [(0, 0), (0.75, 1), (1.5, 2), (2, 1), (2.75, 3), (3.5, 2)]
ALT = [(0, 2), (0.5, 1), (1.5, 3), (2.5, 2), (3, 1), (3.5, 0)]

def drums(b): return b >= 3 and b not in (9, 29, 30, 31)
for b in range(32):
    at, (root, voic, tune) = b * BAR, CH[b % 4]
    if b == 31: root, voic, tune = CH[0]
    full = 13 <= b < 28
    if b < 3:                                    # words alone, then the quilt arrives
        for i, m in enumerate([71, 76, 80] if b == 0 else [71, 76, 80, 83][:b + 2]): put(wood(m), at + i * BEAT, 0.34, -0.3 + 0.2 * i)
    elif b < 30:
        soft = 9 <= b < 13
        for beat, n in (ALT if b % 4 == 3 or (full and b % 2) else PAT):
            v = 0.36 if not soft else 0.24
            put(wood(tune[n] - (12 if soft else 0)), at + swing(beat), v * rng.uniform(0.85, 1.05), 0.35 * np.sin(b + beat), 0.38)
        if full and b % 2 == 0: 
            for beat, m in ((2, tune[2] + 12), (3, tune[1] + 12)): put(wood(m, 1.3, 0.5), at + beat * BEAT, 0.12, 0.5, 0.6)
    for beat in (0.5, 1.5, 2.5, 3.5) if 3 <= b < 29 else ():
        for m in voic: put(wood(m, 0.35, 0.4), at + swing(beat), 0.075, 0.25, 0.2)
    if b >= 1 and b != 31: put(pad([m - 12 for m in voic] + voic, BAR + 0.5), at, 0.05 if b < 13 else 0.075, 0, 0.5)
    if 3 <= b < 30:
        put(bass(root, 0.95), at, 0.40); put(bass(root, 0.4), at + 1.5 * BEAT, 0.28); put(bass(root + (7 if b % 2 else 12), 0.7), at + swing(2.5), 0.30)
    if drums(b):
        for beat in (0, 1.5, 2) if full else (0, 2): put(kick(), at + beat * BEAT, 0.62 if beat != 1.5 else 0.4, 0, 0.05)
        for beat in (1, 3): put(clap(), at + beat * BEAT, 0.30 if full else 0.2, 0.05, 0.4)
        for i in range(8 if not full else 16):
            st = 0.5 if not full else 0.25
            put(shaker(), at + i * st * BEAT + (0.02 if i % 2 else 0), (0.10 if i % 2 else 0.055) * (1.1 if full else 0.8), -0.35, 0.15)

# What's on screen: the first piece, eight more on the half beats, then a piece at every change of section.
sew(0.55, 0.8)
for i in range(8): put(thud(), 2.5 + i * BEAT / 2, 0.5, -0.5 + i / 7, 0.2); put(tick(1 + i * 0.04), 2.5 + i * BEAT / 2 + 0.1, 0.14, 0.5 - i / 7)
for s in (5, 7.5, 12.5, 17.5, 20, 22.5, 32.5, 37.5, 42.5, 46.25, 50, 55, 57.5, 60, 65, 70, 75): sew(s, 0.75)
# The end: the app's two notes, then the whole chord.
for i, m in enumerate((76, 83)): put(wood(m, 2.5), 75 + i * 0.11, 0.42, 0, 0.7)
for i, m in enumerate((40, 52, 59, 64, 68, 71, 76)): put(wood(m, 4.5, 0.6), 76.25 + i * 0.03, 0.26, -0.3 + i * 0.1, 0.8)
put(bass(40, 3.4), 76.25, 0.36); put(pad([52, 59, 64, 68], 3.7), 76.0, 0.07, 0, 0.5)

# A small wooden room: decaying noise, by FFT.
x = t(1.3); size = 1 << int(np.ceil(np.log2(N + len(x)))); room = np.zeros((N, 2))
for c in range(2):
    ir = lowpass(rng.normal(size=len(x)), 5) * np.exp(-x * 5.2); ir[:int(0.012 * R)] = 0; ir /= np.sqrt((ir ** 2).sum())
    room[:, c] = np.fft.irfft(np.fft.rfft(wet[:, c], size) * np.fft.rfft(ir, size), size)[:N]
mix = dry + room * 0.55
mix -= mix.mean(0)
mix *= 0.9 / np.percentile(np.abs(mix), 99.7)
mix = np.tanh(mix * 0.95)
end = np.clip((LEN - np.arange(N) / R) / 1.2, 0, 1)[:, None]
mix = mix * end / np.abs(mix).max() * 0.84
with wave.open(sys.argv[1], "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(R); w.writeframes((mix * 32767).astype("<i2").tobytes())
