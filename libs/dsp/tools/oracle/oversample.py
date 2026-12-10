# Golden data for tests/oversample.jai and the Fir_Filter test, printed as Jai array literals, from SciPy.
# Maintainers only: uv venv /path/to/scratch/venv; VIRTUAL_ENV=/path/to/scratch/venv uv pip install numpy scipy;
# /path/to/scratch/venv/bin/python -I tools/oracle/oversample.py
import numpy as np
from scipy import signal


def jai(name, values):
    print(f"{name} :: float64.[")
    for v in values:
        print(f"    {float(v):.17g},")
    print("];")


# A half-band stage as dsp's Oversampler makes it: 60 dB, flat up to 0.9 Nyquist, so a transition of 0.1 of the input
# rate at twice that rate, rounded up to 4m + 3 taps.
numtaps, beta = signal.kaiserord(60, 0.1 / 1.0)
m = (numtaps - 3 + 3) // 4
taps = 4 * m + 3
h = signal.firwin(taps, 0.5, window=("kaiser", beta))
even = h[0::2]
h2 = np.zeros(taps)
h2[0::2] = even * 0.5 / even.sum()
h2[taps // 2] = 0.5
print(f"// {taps} taps, beta {beta}")
x = np.array([1.0, -0.5, 0.25, 0.75, -1.0, 0.125, 0.5, -0.25])
jai("UP_2X_60DB", signal.upfirdn(2 * h2, x, up=2)[: 2 * len(x) + 40])
# Down: the filter then every second sample, starting with the first, as upfirdn(down=2) does.
pairs = signal.upfirdn(2 * h2, x, up=2)[: 2 * len(x) + 40]
jai("ROUND_2X_60DB", signal.upfirdn(h2, pairs, down=2)[: len(pairs) // 2])


# Each stage of a factor: Kaiser's design, stepped up 1 dB at a time until the stopband is met; its latency in base-rate
# samples, both ways. Same steps as make_halfband, with SciPy's kaiserord and firwin and a direct evaluation.
def stage_taps(rate, edge, attenuation):
    design = attenuation
    wanted = 10 ** (-(attenuation + 0.01) / 20)
    transition = rate - 2 * edge
    while True:
        count, beta = signal.kaiserord(design, transition / rate)
        count = 4 * (count // 4) + 3
        h = signal.firwin(count, 0.5, window=("kaiser", beta))
        even = h[0::2]
        full = np.zeros(count)
        full[0::2] = even * 0.5 / even.sum()
        full[count // 2] = 0.5
        spectrum = np.abs(np.fft.rfft(full, 64 * count))
        first = int(np.floor((rate - edge) / rate * (len(spectrum) - 1)))
        if spectrum[first:].max() <= wanted:
            return count
        design += 1


print("OVERSAMPLE_LATENCY :: ([4] float64).[")
for factor in (2, 4, 8, 16):
    for attenuation, passband in ((100, 0.9), (60, 0.9), (120, 0.8)):
        latency, rate, stage = 0.0, 1.0, 0
        while (1 << stage) < factor:
            latency += (stage_taps(rate, 0.5 * passband, attenuation) - 1) / (1 << (stage + 1))
            rate *= 2
            stage += 1
        print(f"    .[{factor}, {attenuation}, {passband}, {latency}],")
print("];")

fir = signal.firwin(15, 3000, window=("kaiser", 5.0), fs=16000)
jai("FIR_TAPS", fir)
xs = np.sin(0.3 * np.arange(40)) + 0.25 * np.cos(1.1 * np.arange(40))
jai("FIR_INPUT", xs)
jai("FIR_OUTPUT", signal.lfilter(fir, [1.0], xs))
