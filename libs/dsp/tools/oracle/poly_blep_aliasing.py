# Maintainer-only check of tests/oscillator.jai's aliasing figures, independent of the Jai code: the textbook
# PolyBLEP saw (Välimäki and Huovilainen 2007) against the naive saw, by a plain DFT. Python 3, no packages.
#
#     python3 tools/oracle/poly_blep_aliasing.py [frequency]      # default 5000 Hz, at 48 kHz
import math
import sys

RATE = 48000.0
N = 960                      # 50 Hz bins: every line of a 5 kHz wave at 48 kHz falls on one
F = float(sys.argv[1]) if len(sys.argv) > 1 else 5000.0
HZ = RATE / N


def poly_blep(t, dt):
    if t < dt:
        t /= dt
        return t + t - t * t - 1
    if t > 1 - dt:
        t = (t - 1) / dt
        return t * t + t + t + 1
    return 0.0


def power_spectrum(x):
    n = len(x)
    out = []
    for k in range(n // 2 + 1):
        re = sum(x[i] * math.cos(2 * math.pi * k * i / n) for i in range(n))
        im = sum(x[i] * math.sin(2 * math.pi * k * i / n) for i in range(n))
        out.append(re * re + im * im)
    return out


dt = F / RATE
naive, blep = [], []
phase = 0.0
for _ in range(N):
    naive.append(2 * phase - 1)
    blep.append(2 * phase - 1 - poly_blep(phase, dt))
    phase += dt
    if phase >= 1:
        phase -= 1
pn, pb = power_spectrum(naive), power_spectrum(blep)


def aliases(p, lo, hi):
    return sum(p[k] for k in range(lo, hi) if (k * HZ) % F != 0)


half = int(RATE / 4 / HZ) + 1
print("above Nyquist/2: %.1f dB less aliasing" % (10 * math.log10(aliases(pn, half, len(pn)) / aliases(pb, half, len(pb)))))
print("below Nyquist/2: %.1f dB less aliasing" % (10 * math.log10(aliases(pn, 1, half) / aliases(pb, 1, half))))
k1 = int(F / HZ)
print("fundamental %.5f, ideal 2/pi %.5f" % (2 * math.sqrt(pb[k1]) / N, 2 / math.pi))
