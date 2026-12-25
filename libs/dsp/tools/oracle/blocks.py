#!/usr/bin/env python3
"""Golden data for the tests of dsp's effects and filters (dynamics, modulation, crossovers, ladder), from SciPy and
from plain reference versions and direct evaluations of transfer functions written here from the published definitions. Maintainer-only: CI and users never run it.

    uv venv /path/to/venv && VIRTUAL_ENV=/path/to/venv uv pip install scipy numpy
    /path/to/venv/bin/python -I tools/oracle/blocks.py      # from libs/dsp

Writes tests/golden/blocks.jai: Jai constants the tests #load.
"""
import math
import os
import numpy as np
import scipy
from scipy import signal

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "..", "tests", "golden", "blocks.jai")
RATE = 48000.0


def f(x):
    x = float(x)
    if x == 0:
        return "0"
    r = repr(x)
    if "e" in r:
        mant, exp = r.split("e")
        if "." not in mant:
            mant += ".0"
        r = mant + "e" + exp
    return r


def arr(xs):
    return "float64.[" + ", ".join(f(x) for x in xs) + "]"


def test_input(n, seed):
    """A signal with loud and quiet parts: noise from a fixed generator, under a stepped envelope, plus a tone."""
    rng = np.random.default_rng(seed)
    noise = rng.uniform(-1, 1, n)
    env = np.where((np.arange(n) // 300) % 3 == 0, 0.05, np.where((np.arange(n) // 300) % 3 == 1, 0.5, 1.5))
    tone = 0.3 * np.sin(2 * np.pi * 700 * np.arange(n) / RATE)
    return env * noise + tone


# ---- Dynamics: Giannoulis, Massberg and Reiss (2012), eq. 4 for the curve; a one-pole peak detector that switches
# between attack and release coefficients exp(-1 / (time * rate)).

def coefficient(ms):
    return 0.0 if ms <= 0 else math.exp(-1000.0 / (ms * RATE))


def curve_db(level_db, threshold, ratio, knee):
    over = level_db - threshold
    if knee > 0 and 2 * abs(over) <= knee:
        return (1 / ratio - 1) * (over + knee / 2) ** 2 / (2 * knee)
    if over > 0:
        return (1 / ratio - 1) * over
    return 0.0


def compressor(x, key, attack, release, threshold, ratio, knee, makeup, lookahead):
    ca, cr = coefficient(attack), coefficient(release)
    state = 0.0
    y = np.zeros(len(x))
    for n in range(len(x)):
        v = abs(key[n])
        c = ca if v > state else cr
        state = v + c * (state - v)
        level_db = 20 * math.log10(state) if state > 1e-10 else -200.0
        g = 10 ** ((curve_db(level_db, threshold, ratio, knee) + makeup) / 20)
        delayed = x[n - lookahead] if n >= lookahead else 0.0
        y[n] = delayed * g
    return y


def limiter(x, ceiling, lookahead, release):
    """The limiter as its comment defines it: the gain each sample asks for, its minimum over the lookahead and the
    sample, released with a one-pole, averaged over lookahead + 1 samples, applied to the input lookahead samples back."""
    cr = coefficient(release)
    n = len(x)
    wanted = np.array([min(1.0, ceiling / abs(v)) if abs(v) > ceiling else 1.0 for v in x])
    released = 1.0
    window = [1.0] * (lookahead + 1)
    y = np.zeros(n)
    for i in range(n):
        held = min(wanted[max(0, i - lookahead): i + 1])
        released = held if held < released else held + cr * (released - held)
        window = window[1:] + [released]
        gain = sum(window) / len(window)
        delayed = x[i - lookahead] if i >= lookahead else 0.0
        y[i] = delayed * gain
    return y


# ---- Chorus: a delay swept by a sine, read with third-order Lagrange interpolation before the write.

def lagrange(buf, n, d):
    """Third-order Lagrange read of the written samples buf[0..n-1] at delay d (1 <= d), counting back from buf[n-1]."""
    w = math.floor(d)
    t = d - w

    def at(k):
        i = n - 1 - k
        return buf[i] if i >= 0 else 0.0
    return (-t * (t - 1) * (t - 2) / 6 * at(w - 1) + (t + 1) * (t - 1) * (t - 2) / 2 * at(w)
            - (t + 1) * t * (t - 2) / 2 * at(w + 1) + (t + 1) * t * (t - 1) / 6 * at(w + 2))


def chorus(x, delay_ms, depth_ms, rate_hz, feedback, mix, max_delay_ms, phase_offset=0.0):
    written = []
    y = np.zeros(len(x))
    longest = int(max_delay_ms * 0.001 * RATE) + 4
    increment = rate_hz / RATE
    phase = 0.0
    for n in range(len(x)):
        lfo = math.sin(2 * math.pi * (phase - phase_offset))
        d = max((delay_ms + depth_ms * lfo) * 0.001 * RATE, 2.0) - 1
        d = min(max(d, 1.0), longest)
        wet = lagrange(written, len(written), d)
        written.append(x[n] + feedback * wet)
        y[n] = (1 - mix) * x[n] + mix * wet
        phase += increment
        if phase >= 1:
            phase -= 1
    return y


# ---- Phaser: with its sweep stopped, a chain of first-order allpasses, each the bilinear transform (prewarped) of
# (wc - s) / (wc + s), in a loop with a one-sample delay and the feedback gain; mixed with the input.

FREQUENCIES = [20 * (1000 ** (i / 31)) for i in range(32)]  # 20 Hz to 20 kHz


def bilinear_s(frequency):
    """The analog s that the bilinear transform at RATE maps e^(j w) to: j 2 RATE tan(w / 2)."""
    return 1j * 2 * RATE * math.tan(math.pi * frequency / RATE)


def phaser_static(corner, stages, feedback, mix):
    """The response at FREQUENCIES, evaluated directly: with the poles all at one place, a polynomial of this order
    is too ill-conditioned to filter with. A = (wc - s) / (wc + s) per stage, wc prewarped to the corner."""
    wc = 2 * RATE * math.tan(math.pi * corner / RATE)
    out = []
    for fr in FREQUENCIES:
        s = bilinear_s(fr)
        chain = ((wc - s) / (wc + s)) ** stages
        z1 = np.exp(-2j * math.pi * fr / RATE)
        out.append((1 - mix) + mix * chain / (1 - feedback * z1 * chain))
    return out


def phaser(x, low, high, rate_hz, stages, feedback, mix):
    """The swept phaser, sample by sample, from the definition: corner = low (high/low)^((1 + sin)/2)."""
    s = [0.0] * stages
    last = 0.0
    phase = 0.0
    y = np.zeros(len(x))
    for n in range(len(x)):
        lfo = math.sin(2 * math.pi * phase)
        corner = low * (high / low) ** (0.5 * (1 + lfo))
        g = math.tan(math.pi * corner / RATE)
        G = g / (1 + g)
        u = x[n] + feedback * last
        for i in range(stages):
            v = (u - s[i]) * G
            lp = v + s[i]
            s[i] = lp + v
            u = 2 * lp - u
        last = u
        y[n] = (1 - mix) * x[n] + mix * u
        phase += rate_hz / RATE
        if phase >= 1:
            phase -= 1
    return y


# ---- Linkwitz-Riley: Butterworth sections from SciPy, squared. LR2's high band is negated.

def lr(order, fc, n):
    impulse = np.zeros(n)
    impulse[0] = 1
    half = order // 2
    low = signal.butter(half, fc, "lowpass", output="sos", fs=RATE)
    high = signal.butter(half, fc, "highpass", output="sos", fs=RATE)
    lo = signal.sosfilt(np.vstack([low, low]), impulse)
    hi = signal.sosfilt(np.vstack([high, high]), impulse)
    if order == 2:
        hi = -hi
    return lo, hi


# ---- Ladder: the analog ladder, through the bilinear transform with wc prewarped to the cutoff.

def ladder(mode, fc, resonance):
    """The response at FREQUENCIES of the analog ladder H = M(L) / (1 + k L^4), L = wc / (s + wc), at the s that the
    bilinear transform maps each frequency to, wc prewarped to the cutoff."""
    wc = 2 * RATE * math.tan(math.pi * fc / RATE)
    k = 4 * resonance
    out = []
    for fr in FREQUENCIES:
        L = wc / (bilinear_s(fr) + wc)
        m = {"LOWPASS_24": L ** 4, "LOWPASS_12": L ** 2, "BANDPASS_12": 2 * (L - L * L),
             "HIGHPASS_12": (1 - L) ** 2, "HIGHPASS_24": (1 - L) ** 4}[mode]
        out.append(m / (1 + k * L ** 4))
    return out


def carr(zs):
    return "Complex64.[" + ", ".join("." + "{" + f(z.real) + ", " + f(z.imag) + "}" for z in zs) + "]"


def main():
    out = []
    w = out.append
    w(f"// Generated by tools/oracle/blocks.py with SciPy {scipy.__version__} and NumPy {np.__version__}. Don't edit.\n")
    w("\n// Compressor: the input, the sidechain key and the output of the reference, per case.\n")
    x = test_input(1800, 1)
    key = test_input(1800, 2)
    w(f"GOLDEN_DYNAMICS_INPUT :: {arr(x)};\n")
    w(f"GOLDEN_DYNAMICS_KEY :: {arr(key)};\n")
    cases = [
        ("peak, soft knee", 1, 50, -20, 4, 6, 3, 0, False),
        ("peak, hard knee, sidechain", 0.5, 20, -12, 8, 0, 0, 0, True),
        ("lookahead 48", 2, 100, -30, 2, 10, 6, 48, False),
    ]
    w("Golden_Compressor_Case :: struct { name: string; attack_ms: float64; release_ms: float64; threshold_db: float64; ratio: float64; knee_db: float64; makeup_db: float64; lookahead: int; sidechain: bool; output: [] float64; }\n")
    w("GOLDEN_COMPRESSOR :: Golden_Compressor_Case.[\n")
    for name, a, r, t, ratio, knee, makeup, la, side in cases:
        y = compressor(x, key if side else x, a, r, t, ratio, knee, makeup, la)
        w(f'    .{{"{name}", {f(a)}, {f(r)}, {f(t)}, {f(ratio)}, {f(knee)}, {f(makeup)}, {la}, {"true" if side else "false"}, {arr(y)}}},\n')
    w("];\n")

    w("\n// Limiter: ceiling 0.5, lookahead 24, release 10 ms, on the same input.\n")
    w(f"GOLDEN_LIMITER :: {arr(limiter(x, 0.5, 24, 10))};\n")

    w("\n// Chorus and flanger on the first 1500 samples of the input: delay, depth, rate, feedback, mix, max delay.\n")
    w("Golden_Chorus_Case :: struct { delay_ms: float64; depth_ms: float64; rate_hz: float64; feedback: float64; mix: float64; output: [] float64; }\n")
    w("GOLDEN_CHORUS :: Golden_Chorus_Case.[\n")
    for d, depth, rate, fb, mix in [(15, 3, 0.5, 0, 0.5), (2, 1.5, 3, 0.7, 0.5), (3, 2, 5, -0.6, 1.0)]:
        y = chorus(x[:1500], d, depth, rate, fb, mix, 50)
        w(f"    .{{{f(d)}, {f(depth)}, {f(rate)}, {f(fb)}, {f(mix)}, {arr(y)}}},\n")
    w("];\n")

    w(f"\n// The frequencies, in Hz, of the responses below.\nGOLDEN_FREQUENCIES :: {arr(FREQUENCIES)};\n")
    w("\n// Phaser with the sweep stopped (low = high): its response at GOLDEN_FREQUENCIES.\n")
    w("Golden_Phaser_Case :: struct { corner: float64; stages: int; feedback: float64; mix: float64; response: [] Complex64; }\n")
    w("GOLDEN_PHASER_STATIC :: Golden_Phaser_Case.[\n")
    for corner, stages, fb, mix in [(500, 4, 0, 0.5), (1200, 6, 0.5, 0.5), (3000, 12, -0.7, 0.8), (200, 1, 0.3, 1.0)]:
        w(f"    .{{{f(corner)}, {stages}, {f(fb)}, {f(mix)}, {carr(phaser_static(corner, stages, fb, mix))}}},\n")
    w("];\n")
    w("// And swept: 200 to 4000 Hz at 2 Hz, 6 stages, feedback 0.6, mix 0.5, on the first 1500 samples of the input.\n")
    w(f"GOLDEN_PHASER_SWEPT :: {arr(phaser(x[:1500], 200, 4000, 2, 6, 0.6, 0.5))};\n")

    w("\n// Linkwitz-Riley impulse responses: order, frequency, low band, high band.\n")
    w("Golden_Crossover_Case :: struct { order: int; frequency: float64; low: [] float64; high: [] float64; }\n")
    w("GOLDEN_CROSSOVER :: Golden_Crossover_Case.[\n")
    for order, fc in [(4, 1000), (4, 80), (4, 12000), (2, 1000), (2, 5000)]:
        lo, hi = lr(order, fc, 400)
        w(f"    .{{{order}, {f(fc)}, {arr(lo)}, {arr(hi)}}},\n")
    w("];\n")

    w("\n// Ladder responses at GOLDEN_FREQUENCIES: mode, cutoff, resonance, response.\n")
    w("Golden_Ladder_Case :: struct { mode: Dsp_Ladder_Mode; cutoff: float64; resonance: float64; response: [] Complex64; }\n")
    w("GOLDEN_LADDER :: Golden_Ladder_Case.[\n")
    for mode, fc, res in [("LOWPASS_24", 1000, 0), ("LOWPASS_24", 2000, 0.7), ("LOWPASS_24", 15000, 0.95), ("LOWPASS_12", 800, 0.5),
                          ("BANDPASS_12", 3000, 0.3), ("HIGHPASS_12", 500, 0.6), ("HIGHPASS_24", 4000, 0.8)]:
        w(f"    .{{.{mode}, {f(fc)}, {f(res)}, {carr(ladder(mode, fc, res))}}},\n")
    w("];\n")
    with open(OUT, "w") as fh:
        fh.write("".join(out))
    print("wrote", OUT)


if __name__ == "__main__":
    main()
