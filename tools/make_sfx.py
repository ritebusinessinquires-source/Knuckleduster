"""Synthesizes Knuckledust's sound effects into one "sound sprite" (a single audio asset).

Every effect is made from scratch here (noise, sines, filters, envelopes): nothing is sampled.
They are laid end to end with silence between them in one mono .ogg, uploaded once, and the game
plays a slice of it per effect (Sound.PlaybackRegion: client/Sfx.luau). One upload instead of
forty keeps well inside Roblox's audio upload limit.

    python3 tools/make_sfx.py OUT_DIR

writes OUT_DIR/kd_sfx.ogg, OUT_DIR/kd_sfx.wav, OUT_DIR/manifest.lua (paste into
src/shared/SfxList.luau) and one .wav per effect for listening. Needs numpy, scipy and ffmpeg.
The random seed is fixed, so the same script makes the same file.
"""

import json
import os
import subprocess
import sys

import numpy as np
from scipy import signal

SR = 44100
GAP = 0.35  # silence between effects (s)
LEAD = 0.3  # silence before the first one
rng = np.random.default_rng(7)


# Building blocks ---------------------------------------------------------------------------

def t_axis(dur):
    return np.arange(int(dur * SR)) / SR


def noise(dur):
    return rng.standard_normal(int(dur * SR))


def band(x, lo, hi, order=2):
    sos = signal.butter(order, [lo, hi], btype="bandpass", fs=SR, output="sos")
    return signal.sosfilt(sos, x)


def low(x, hz, order=2):
    sos = signal.butter(order, hz, btype="lowpass", fs=SR, output="sos")
    return signal.sosfilt(sos, x)


def high(x, hz, order=2):
    sos = signal.butter(order, hz, btype="highpass", fs=SR, output="sos")
    return signal.sosfilt(sos, x)


def sweep_band(x, f0, f1, q=2.0, steps=48):
    """Band-pass noise whose centre glides from f0 to f1 (block-wise, crossfaded)."""
    n = len(x)
    out = np.zeros(n)
    edges = np.linspace(0, n, steps + 1).astype(int)
    for i in range(steps):
        a, b = edges[i], edges[i + 1]
        f = f0 * (f1 / f0) ** (i / max(1, steps - 1))
        lo, hi = f / (1 + 1 / q), min(f * (1 + 1 / q), SR / 2 - 100)
        seg = band(x[max(0, a - 512):b], lo, hi)
        out[a:b] = seg[-(b - a):]
    return out


def tone(dur, f0, f1=None, shape="sine"):
    """A tone gliding exponentially from f0 to f1."""
    t = t_axis(dur)
    f1 = f1 or f0
    f = f0 * (f1 / f0) ** (t / max(dur, 1e-6))
    ph = 2 * np.pi * np.cumsum(f) / SR
    if shape == "sine":
        return np.sin(ph)
    if shape == "square":
        return np.tanh(4 * np.sin(ph))
    if shape == "tri":
        return 2 / np.pi * np.arcsin(np.sin(ph))
    raise ValueError(shape)


def env(n_or_x, attack=0.002, decay=0.1, hold=0.0):
    """Linear attack, optional hold, exponential decay (decay = time to fall to ~1/e)."""
    n = n_or_x if isinstance(n_or_x, int) else len(n_or_x)
    t = np.arange(n) / SR
    e = np.where(t < attack, t / max(attack, 1e-6), 1.0)
    after = np.clip(t - attack - hold, 0, None)
    e = e * np.exp(-after / max(decay, 1e-6))
    # every component ends at zero: a cut-off tail clicks
    k = min(n, int(0.012 * SR))
    if k > 0:
        e[-k:] *= np.linspace(1, 0, k) ** 2
    return e


def fade_out(x, dur=0.01):
    n = min(len(x), int(dur * SR))
    if n > 0:
        x = x.copy()
        x[-n:] *= np.linspace(1, 0, n)
    return x


def mix(*parts):
    """Sums (offset_seconds, signal) pairs."""
    end = max(int(o * SR) + len(s) for o, s in parts)
    out = np.zeros(end)
    for o, s in parts:
        i = int(o * SR)
        out[i:i + len(s)] += s
    return out


def bell(dur, f, partials=((1, 1.0), (2.76, 0.5), (5.4, 0.25), (8.93, 0.12)), decay=0.6):
    t = t_axis(dur)
    out = np.zeros(len(t))
    for ratio, amp in partials:
        out += amp * np.sin(2 * np.pi * f * ratio * t) * np.exp(-t / (decay / (0.6 + ratio * 0.4)))
    return out * env(len(t), 0.001, 10)


def pluck(dur, f, decay=0.25, bright=3):
    """A marimba-ish note: a sine with a short bright overtone."""
    t = t_axis(dur)
    x = np.sin(2 * np.pi * f * t) * np.exp(-t / decay)
    x += 0.35 * np.sin(2 * np.pi * f * bright * t) * np.exp(-t / (decay * 0.25))
    return x * env(len(t), 0.002, 10)


def room(x, size=0.08, wet=0.18):
    """A small, dry room: the signal convolved with a short burst of decaying noise."""
    ir = rng.standard_normal(int(size * 4 * SR)) * np.exp(-t_axis(size * 4) / size)
    ir = low(ir, 5000)
    ir /= np.sqrt(np.sum(ir ** 2))
    tail = signal.fftconvolve(x, ir)[: len(x) + len(ir)]
    out = np.zeros(len(tail))
    out[: len(x)] += x
    return out + wet * tail


def thump(dur, f0, f1, decay):
    return tone(dur, f0, f1) * env(int(dur * SR), 0.001, decay)


def click(dur=0.012, lo=2000, hi=8000):
    return band(noise(dur), lo, hi) * env(int(dur * SR), 0.0005, dur / 4)


def soft_clip(x, drive=1.5):
    return np.tanh(drive * x) / np.tanh(drive)


# The effects ----------------------------------------------------------------------------
# name -> function returning the samples. Grouped as the game uses them.

def swing(dur, f0, f1, amt):
    x = sweep_band(noise(dur), f0, f1, q=1.6)
    n = len(x)
    t = np.arange(n) / n
    shape = np.sin(np.pi * np.clip(t * 1.15, 0, 1)) ** 1.6
    return x * shape * amt


def punch(body_f, decay, snap, weight):
    d = decay * 4 + 0.05
    body = thump(d, body_f, body_f * 0.45, decay) * weight
    smack = low(noise(0.08), 2500) * env(int(0.08 * SR), 0.0005, 0.018)
    snap_ = click(0.02, 1800, 7000) * snap
    knock = tone(0.09, body_f * 3.1, body_f * 2.2) * env(int(0.09 * SR), 0.0005, 0.02) * 0.35
    return room(soft_clip(mix((0, body), (0, smack * 0.8), (0, snap_), (0, knock)), 1.8), 0.05, 0.12)


def fx_swing_light():
    return swing(0.2, 700, 2600, 1.0)


def fx_swing_heavy():
    return swing(0.34, 320, 1500, 1.0) + 0.3 * swing(0.34, 160, 500, 1.0)


def fx_hit_light():
    return punch(150, 0.035, 0.6, 1.0)


def fx_hit_heavy():
    x = punch(105, 0.075, 0.8, 1.3)
    crunch = band(noise(0.12), 500, 3000) * env(int(0.12 * SR), 0.001, 0.03)
    return soft_clip(mix((0, x), (0.004, crunch * 0.5)), 1.4)


def fx_hit_head():
    slap = band(noise(0.06), 1200, 6500) * env(int(0.06 * SR), 0.0005, 0.012)
    body = thump(0.16, 230, 95, 0.04)
    return room(soft_clip(mix((0, slap * 1.3), (0, body)), 2.0), 0.04, 0.12)


def fx_hit_kick():
    x = punch(85, 0.09, 0.5, 1.4)
    return soft_clip(mix((0, x), (0, low(noise(0.2), 900) * env(int(0.2 * SR), 0.002, 0.05) * 0.5)), 1.5)


def fx_block():
    th = thump(0.16, 180, 110, 0.03)
    muff = low(noise(0.1), 900) * env(int(0.1 * SR), 0.001, 0.02)
    return room(mix((0, th), (0, muff * 0.9)), 0.04, 0.1)


def fat_thud(dur, f0, decay):
    a = thump(dur, f0, f0 * 0.55, decay)
    b = low(noise(dur), 500) * env(int(dur * SR), 0.002, decay * 0.7)
    return soft_clip(a + 0.8 * b, 1.6)


def fx_knockdown():
    cloth = band(noise(0.35), 900, 4000) * env(int(0.35 * SR), 0.03, 0.08) * 0.25
    return room(mix((0, fat_thud(0.35, 95, 0.07)), (0.11, fat_thud(0.4, 75, 0.09) * 0.9), (0, cloth)), 0.09, 0.2)


def fx_ko():
    hit = fx_hit_heavy()
    ding = bell(1.4, 1046, decay=0.9) * 0.55
    return mix((0, hit), (0.05, ding))


def fx_slam():
    boom = thump(0.7, 70, 38, 0.18) * 1.2
    crash = low(noise(0.6), 3500) * env(int(0.6 * SR), 0.001, 0.09)
    debris = band(noise(0.5), 1500, 6000) * env(int(0.5 * SR), 0.03, 0.12) * 0.25
    return room(soft_clip(mix((0, boom), (0, crash), (0.04, debris)), 1.6), 0.14, 0.3)


def crack(f):
    d = 0.06
    x = band(noise(d), f * 0.7, f * 1.4) * env(int(d * SR), 0.0003, 0.008)
    return x + tone(d, f, f * 0.8) * env(int(d * SR), 0.0003, 0.01) * 0.4


def fx_break():
    parts = [(0, fat_thud(0.25, 140, 0.04) * 0.7)]
    t = 0.0
    for _ in range(14):
        t += float(rng.uniform(0.008, 0.045))
        parts.append((t, crack(float(rng.uniform(600, 2600))) * float(rng.uniform(0.4, 1.0))))
    creak = band(tone(0.3, 300, 200, "square"), 300, 1400) * env(int(0.3 * SR), 0.02, 0.06) * 0.12
    parts.append((0.02, creak))
    return room(mix(*parts), 0.06, 0.18)


def fx_prop_hit():
    t = t_axis(0.25)
    x = np.zeros(len(t))
    for f, a, d in ((330, 1.0, 0.05), (690, 0.6, 0.035), (1130, 0.35, 0.02), (1720, 0.2, 0.012)):
        x += a * np.sin(2 * np.pi * f * t) * np.exp(-t / d)
    x *= env(len(t), 0.0005, 10)
    return room(mix((0, x * env(len(t), 0.0005, 10)), (0, click(0.012, 1500, 5000) * 0.6)), 0.05, 0.15)


def rustle(dur, amt=1.0, lo=900, hi=5000):
    x = band(noise(dur), lo, hi)
    grains = low(np.abs(noise(dur)), 30)
    grains /= grains.max() + 1e-9
    return x * grains * np.sin(np.pi * np.linspace(0, 1, len(x))) ** 0.7 * amt


def fx_grab():
    return mix((0, rustle(0.22)), (0.02, thump(0.1, 160, 110, 0.02) * 0.6))


def fx_grab_break():
    return mix((0, click(0.02, 1500, 6000) * 1.2), (0.01, swing(0.18, 900, 2200, 0.7)))


def fx_throw():
    return swing(0.42, 220, 1100, 1.0) + 0.35 * rustle(0.42)


def fx_jump():
    return mix((0, swing(0.2, 380, 1300, 0.55)), (0, low(noise(0.05), 1500) * env(int(0.05 * SR), 0.001, 0.01) * 0.6))


def fx_land():
    return room(mix((0, thump(0.22, 95, 55, 0.045)), (0, low(noise(0.1), 600) * env(int(0.1 * SR), 0.001, 0.025) * 0.9)), 0.05, 0.1)


def step(lo, hi, f):
    scuff = band(noise(0.09), lo, hi) * env(int(0.09 * SR), 0.004, 0.018)
    return mix((0, scuff), (0, thump(0.08, f, f * 0.6, 0.015) * 0.6))


def fx_step1():
    return step(250, 2200, 120)


def fx_step2():
    return step(300, 2600, 105)


def fx_slide():
    x = band(noise(0.6), 1200, 3400)
    jitter = 0.6 + 0.4 * low(np.abs(noise(0.6)), 18) / 0.4
    return x * np.clip(jitter, 0, 1.4) * env(int(0.6 * SR), 0.03, 0.22) * 0.8


def fx_trip():
    return mix((0, step(300, 2500, 110)), (0.08, fat_thud(0.3, 90, 0.06)))


def fx_getup():
    return mix((0, rustle(0.4, 0.8)), (0.12, step(250, 2200, 115) * 0.6))


def fx_respawn():
    rise = tone(0.8, 220, 880, "tri") * env(int(0.8 * SR), 0.25, 0.25) * 0.35
    air = sweep_band(noise(0.8), 500, 4000) * np.sin(np.pi * np.linspace(0, 1, int(0.8 * SR))) * 0.5
    sparkle = [(0.35 + i * 0.07, pluck(0.3, f, 0.12) * 0.25) for i, f in enumerate((1318, 1568, 2093))]
    return mix((0, rise), (0, air), *sparkle)


def fx_ui_click():
    t = t_axis(0.05)
    x = np.sin(2 * np.pi * 1700 * t) * np.exp(-t / 0.006) * env(len(t), 0.0005, 10)
    return mix((0, x), (0, click(0.008, 3000, 9000) * 0.4))


def fx_ui_hover():
    t = t_axis(0.035)
    return np.sin(2 * np.pi * 2600 * t) * np.exp(-t / 0.004) * env(len(t), 0.0005, 10) * 0.6


def fx_ui_tab():
    t = t_axis(0.07)
    return mix((0, np.sin(2 * np.pi * 1150 * t) * np.exp(-t / 0.01) * env(len(t), 0.0005, 10)), (0, click(0.008, 2500, 8000) * 0.4))


def fx_ui_open():
    return mix((0, swing(0.22, 600, 2400, 0.45)), (0.05, pluck(0.25, 784, 0.08) * 0.5), (0.1, pluck(0.25, 1175, 0.08) * 0.4))


def fx_ui_close():
    return mix((0, swing(0.18, 2200, 700, 0.4)), (0.02, pluck(0.2, 1046, 0.06) * 0.4), (0.07, pluck(0.2, 698, 0.06) * 0.4))


def fx_reel_tick():
    t = t_axis(0.045)
    x = (np.sin(2 * np.pi * 1450 * t) * np.exp(-t / 0.008) + 0.5 * np.sin(2 * np.pi * 3100 * t) * np.exp(-t / 0.004)) * env(len(t), 0.0005, 10)
    return mix((0, x), (0, click(0.006, 2000, 7000) * 0.5))


NOTE = {"C5": 523.25, "E5": 659.25, "G5": 783.99, "A5": 880.0, "C6": 1046.5, "D6": 1174.7, "E6": 1318.5, "G6": 1568.0, "C7": 2093.0, "E7": 2637.0, "G4": 392.0, "C4": 261.6}


def arp(notes, spacing, decay=0.3, amp=0.5):
    return mix(*[(i * spacing, pluck(decay * 3, NOTE[n], decay) * amp) for i, n in enumerate(notes)])


def fx_reward_common():
    return arp(["C6", "E6"], 0.09)


def fx_reward_rare():
    return arp(["C6", "E6", "G6"], 0.08, 0.32)


def fx_reward_epic():
    a = arp(["C6", "E6", "G6", "C7"], 0.075, 0.35)
    shimmer = high(noise(0.9), 6000) * env(int(0.9 * SR), 0.2, 0.25) * 0.05
    return mix((0, a), (0.1, shimmer))


def fx_reward_legendary():
    low_hit = thump(0.6, 110, 70, 0.15) * 0.8
    a = arp(["C5", "E5", "G5", "C6", "E6", "G6", "C7"], 0.06, 0.38, 0.45)
    chord = mix(*[(0, bell(1.4, NOTE[n], decay=1.0) * 0.18) for n in ("C6", "E6", "G6")])
    shimmer = high(noise(1.5), 6500) * env(int(1.5 * SR), 0.3, 0.4) * 0.06
    return mix((0, low_hit), (0, a), (0.42, chord), (0.2, shimmer))


def fx_points():
    return mix((0, pluck(0.25, 1318.5, 0.07) * 0.6), (0.05, pluck(0.3, 1760, 0.09) * 0.6))


def fx_spin_earned():
    a = arp(["G5", "C6", "E6", "G6", "C7"], 0.055, 0.25, 0.45)
    return mix((0, a), (0.05, high(noise(0.6), 6000) * env(int(0.6 * SR), 0.1, 0.18) * 0.06))


def fx_error():
    a = tone(0.11, 180, shape="square") * env(int(0.11 * SR), 0.003, 0.08)
    b = tone(0.14, 135, shape="square") * env(int(0.14 * SR), 0.003, 0.08)
    return low(mix((0, a), (0.12, b)), 1800) * 0.5


def fx_purchase():
    coins = [(i * 0.045 + float(rng.uniform(0, 0.02)), bell(0.35, float(rng.uniform(2400, 3600)), decay=0.12) * 0.25) for i in range(6)]
    return mix((0, bell(0.9, 1568, decay=0.5) * 0.45), (0.1, bell(0.9, 2093, decay=0.5) * 0.35), *coins)


def fx_toast():
    return mix((0, pluck(0.15, 880, 0.05) * 0.5), (0.06, pluck(0.2, 1318.5, 0.06) * 0.45))


def fx_vote():
    pop = tone(0.06, 400, 900) * env(int(0.06 * SR), 0.001, 0.015)
    return mix((0, pop * 0.6), (0.04, pluck(0.3, 1046.5, 0.08) * 0.5))


def fx_bell():
    one = bell(0.9, 740, decay=0.8)
    return room(mix((0, one * 0.6), (0.32, one * 0.55)), 0.12, 0.2)


def fx_equip():
    return mix((0, click(0.012, 1200, 5000)), (0.05, click(0.015, 800, 3500) * 0.9), (0.05, thump(0.06, 300, 200, 0.012) * 0.4))


def fx_roll():
    parts = []
    t = 0.0
    for i in range(9):
        t += float(rng.uniform(0.03, 0.06)) * (1 + i * 0.12)
        parts.append((t, fx_reel_tick() * float(rng.uniform(0.5, 0.9))))
    return mix(*parts)


def fx_lock_on():
    return tone(0.12, 1000, 1700) * env(int(0.12 * SR), 0.002, 0.03) * 0.5


def fx_lock_off():
    return tone(0.1, 1500, 900) * env(int(0.1 * SR), 0.002, 0.025) * 0.4


EFFECTS = [
    # combat
    ("SwingLight", fx_swing_light),
    ("SwingHeavy", fx_swing_heavy),
    ("HitLight", fx_hit_light),
    ("HitHeavy", fx_hit_heavy),
    ("HitHead", fx_hit_head),
    ("HitKick", fx_hit_kick),
    ("Block", fx_block),
    ("Knockdown", fx_knockdown),
    ("KO", fx_ko),
    ("Slam", fx_slam),
    ("Break", fx_break),
    ("PropHit", fx_prop_hit),
    ("Grab", fx_grab),
    ("GrabBreak", fx_grab_break),
    ("Throw", fx_throw),
    ("Jump", fx_jump),
    ("Land", fx_land),
    ("Step1", fx_step1),
    ("Step2", fx_step2),
    ("Slide", fx_slide),
    ("Trip", fx_trip),
    ("GetUp", fx_getup),
    ("Respawn", fx_respawn),
    # interface
    ("Click", fx_ui_click),
    ("Hover", fx_ui_hover),
    ("Tab", fx_ui_tab),
    ("Open", fx_ui_open),
    ("Close", fx_ui_close),
    ("Tick", fx_reel_tick),
    ("RewardCommon", fx_reward_common),
    ("RewardRare", fx_reward_rare),
    ("RewardEpic", fx_reward_epic),
    ("RewardLegendary", fx_reward_legendary),
    ("Points", fx_points),
    ("SpinEarned", fx_spin_earned),
    ("Error", fx_error),
    ("Purchase", fx_purchase),
    ("Toast", fx_toast),
    ("Vote", fx_vote),
    ("Bell", fx_bell),
    ("Equip", fx_equip),
    ("Roll", fx_roll),
    ("LockOn", fx_lock_on),
    ("LockOff", fx_lock_off),
]


def finish(x):
    x = np.asarray(x, dtype=np.float64)
    x = x - np.mean(x)
    # trim the silent tail, fade the ends, peak at -1 dBFS
    a = np.abs(x)
    thresh = a.max() * 10 ** (-60 / 20)
    idx = np.nonzero(a > thresh)[0]
    if len(idx):
        x = x[: idx[-1] + 1]
    x = fade_out(x, 0.008)
    return x / (np.abs(x).max() + 1e-12) * 0.89


def main():
    out_dir = sys.argv[1] if len(sys.argv) > 1 else "sfx_out"
    os.makedirs(out_dir, exist_ok=True)
    pieces = [np.zeros(int(LEAD * SR))]
    cursor = LEAD
    manifest = []
    import wave

    def write_wav(path, x):
        pcm = (np.clip(x, -1, 1) * 32767).astype("<i2")
        with wave.open(path, "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(SR)
            w.writeframes(pcm.tobytes())

    for name, fn in EFFECTS:
        x = finish(fn())
        write_wav(os.path.join(out_dir, f"{name}.wav"), x)
        dur = len(x) / SR
        manifest.append((name, round(cursor, 4), round(dur, 4)))
        pieces.append(x)
        pieces.append(np.zeros(int(GAP * SR)))
        cursor += dur + int(GAP * SR) / SR
    sprite = np.concatenate(pieces)
    wav = os.path.join(out_dir, "kd_sfx.wav")
    write_wav(wav, sprite)
    ogg = os.path.join(out_dir, "kd_sfx.ogg")
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav, "-c:a", "libvorbis", "-q:a", "6", ogg], check=True)
    lines = ["\t" + f'{name} = {{ {start}, {dur} }},' for name, start, dur in manifest]
    with open(os.path.join(out_dir, "manifest.lua"), "w") as f:
        f.write("\n".join(lines) + "\n")
    with open(os.path.join(out_dir, "manifest.json"), "w") as f:
        json.dump(manifest, f)
    print(f"{len(manifest)} effects, {len(sprite) / SR:.1f} s -> {ogg}")


if __name__ == "__main__":
    main()
