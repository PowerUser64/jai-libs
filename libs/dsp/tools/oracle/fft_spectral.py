"""Golden data for dsp's FFT, window, Hilbert, convolution, correlation, STFT, Welch and mel-feature tests.

Maintainer-only: the tests read the committed output and never need Python. To regenerate, from libs/dsp:

    uv venv /path/to/scratch/venv
    VIRTUAL_ENV=/path/to/scratch/venv uv pip install numpy scipy librosa
    /path/to/scratch/venv/bin/python -I tools/oracle/fft_spectral.py tests/golden/fft_spectral.txt

The output is plain text: for each array a line `name count`, then its values, one per line, as repr() writes them
(17 significant digits, so float64 values round-trip exactly). Complex arrays are stored as re, im pairs. Inputs are
stored too, so the tests don't depend on a random generator.
"""
import sys

import librosa
import numpy as np
import scipy
import scipy.signal as signal

out = []


def put(name, values):
    a = np.asarray(values)
    if np.iscomplexobj(a):
        a = np.stack([a.real, a.imag], axis=-1)
    a = np.asarray(a, dtype=np.float64).ravel()
    out.append(f"{name} {a.size}")
    out.extend(repr(float(v)) for v in a)


rng = np.random.default_rng(20261206)

put("versions", [int(x) for x in np.__version__.split(".")[:2]] + [int(x) for x in scipy.__version__.split(".")[:2]]
    + [int(x) for x in librosa.__version__.split(".")[:2]])

# FFTs (numpy.fft, float64).
for n in [8, 12, 97, 1000, 1024]:
    x = rng.standard_normal(n) + 1j * rng.standard_normal(n)
    put(f"fft.{n}.input", x)
    put(f"fft.{n}.forward", np.fft.fft(x))
    if n > 1024:
        continue
    put(f"fft.{n}.inverse", np.fft.ifft(x))
    if n > 100:
        continue
    put(f"fft.{n}.ortho", np.fft.fft(x, norm="ortho"))
    put(f"fft.{n}.forward_norm", np.fft.fft(x, norm="forward"))
for n in [1, 2, 15, 16, 100, 1023, 1024]:
    x = rng.standard_normal(n)
    put(f"rfft.{n}.input", x)
    put(f"rfft.{n}.forward", np.fft.rfft(x))
    spectrum = rng.standard_normal(n // 2 + 1) + 1j * rng.standard_normal(n // 2 + 1)
    put(f"irfft.{n}.input", spectrum)
    put(f"irfft.{n}.output", np.fft.irfft(spectrum, n))
    put(f"irfft.{n}.ortho", np.fft.irfft(spectrum, n, norm="ortho"))

# Windows (scipy.signal.get_window).
windows = [("rectangular", "boxcar"), ("hann", "hann"), ("hamming", "hamming"), ("blackman", "blackman"),
           ("blackman_harris", "blackmanharris"), ("flat_top", "flattop"), ("kaiser6", ("kaiser", 6.0)),
           ("kaiser14", ("kaiser", 14.0)), ("tukey03", ("tukey", 0.3)), ("tukey05", ("tukey", 0.5))]
for name, spec in windows:
    for n in [1, 2, 16, 17]:
        put(f"window.{name}.{n}.periodic", signal.get_window(spec, n, fftbins=True))
        put(f"window.{name}.{n}.symmetric", signal.get_window(spec, n, fftbins=False))

# Hilbert (scipy.signal.hilbert).
for n in [100, 101]:
    x = rng.standard_normal(n)
    put(f"hilbert.{n}.input", x)
    put(f"hilbert.{n}.analytic", signal.hilbert(x))

# Convolution and correlation (scipy.signal).
for na, nb in [(50, 7), (7, 20), (300, 120)]:
    a = rng.standard_normal(na)
    b = rng.standard_normal(nb)
    put(f"convolve.{na}.{nb}.a", a)
    put(f"convolve.{na}.{nb}.b", b)
    for mode in ["full", "same", "valid"]:
        put(f"convolve.{na}.{nb}.{mode}", signal.convolve(a, b, mode=mode, method="direct"))
        put(f"correlate.{na}.{nb}.{mode}", signal.correlate(a, b, mode=mode, method="direct"))
    put(f"correlate.{na}.{nb}.lags_full", signal.correlation_lags(na, nb, "full"))
    put(f"correlate.{na}.{nb}.lags_valid", signal.correlation_lags(na, nb, "valid"))

# STFT and ISTFT (librosa), stored frame-major as dsp's Dsp_Frames.
x = rng.standard_normal(1000)
put("stft.input", x)
cases = {
    "default": dict(n_fft=256, hop_length=64),
    "short_window": dict(n_fft=256, hop_length=50, win_length=200),
    "reflect": dict(n_fft=128, hop_length=32, pad_mode="reflect"),
    "uncentred": dict(n_fft=256, hop_length=100, center=False),
    "hamming": dict(n_fft=200, hop_length=50, window="hamming"),
}
for name, kw in cases.items():
    s = librosa.stft(x, **kw)
    put(f"stft.{name}.frames", s.T)
    put(f"stft.{name}.shape", s.T.shape)
    ikw = {k: v for k, v in kw.items() if k != "pad_mode"}
    put(f"istft.{name}.output", librosa.istft(s, **ikw))
    put(f"istft.{name}.length700", librosa.istft(s, length=700, **ikw))

# Welch (scipy.signal.welch).
x = rng.standard_normal(3000) + np.sin(2 * np.pi * 50 * np.arange(3000) / 1000)
put("welch.input", x)
f, p = signal.welch(x, 1000.0)
put("welch.default.frequencies", f)
put("welch.default.psd", p)
f, p = signal.welch(x, 1000.0, window="hamming", nperseg=100, noverlap=25, nfft=128, detrend="linear",
                    scaling="spectrum")
put("welch.custom.frequencies", f)
put("welch.custom.psd", p)
f, p = signal.welch(x[:200], 1000.0, detrend=False)
put("welch.short.psd", p)

# Mel filterbanks (librosa.filters.mel).
put("mel.whisper80", librosa.filters.mel(sr=16000, n_fft=400, n_mels=80, dtype=np.float64))
put("mel.default22050", librosa.filters.mel(sr=22050, n_fft=256, n_mels=32, dtype=np.float64))
put("mel.htk", librosa.filters.mel(sr=22050, n_fft=512, n_mels=24, htk=True, norm=None, fmin=100, fmax=8000, dtype=np.float64))
put("mel.hz_to_mel", librosa.hz_to_mel(np.array([0.0, 440.0, 999.0, 1000.0, 1001.0, 4000.0, 11025.0])))
put("mel.hz_to_mel_htk", librosa.hz_to_mel(np.array([0.0, 440.0, 1000.0, 11025.0]), htk=True))

# Mel spectrogram, log-mel and MFCC (librosa.feature) of a chirp plus noise at 16 kHz.
sr = 16000
t = np.arange(sr // 2) / sr
y = 0.5 * np.sin(2 * np.pi * (200 + 1500 * t) * t) + 0.05 * rng.standard_normal(sr // 2)
put("features.input", y)
kw = dict(sr=sr, n_fft=512, hop_length=160, n_mels=40)
mel = librosa.feature.melspectrogram(y=y, **kw)
put("features.mel", mel.T)
put("features.log_mel", librosa.power_to_db(mel).T)
put("features.mfcc", librosa.feature.mfcc(y=y, n_mfcc=13, **kw).T)
put("features.mfcc_lifter", librosa.feature.mfcc(y=y, n_mfcc=13, lifter=22, **kw).T)

# Whisper's log_mel_spectrogram (whisper/audio.py), with NumPy in float32 where Whisper uses torch float32.
y32 = y.astype(np.float32)
stft = librosa.stft(y32, n_fft=400, hop_length=160, window="hann", center=True, pad_mode="reflect")
magnitudes = np.abs(stft[:, :-1]) ** 2
filters = librosa.filters.mel(sr=16000, n_fft=400, n_mels=80).astype(np.float32)
mel_spec = filters @ magnitudes.astype(np.float32)
log_spec = np.log10(np.maximum(mel_spec, 1e-10))
log_spec = np.maximum(log_spec, log_spec.max() - 8.0)
log_spec = (log_spec + 4.0) / 4.0
put("whisper.log_mel", log_spec.T)

with open(sys.argv[1], "w") as f:
    f.write("\n".join(out) + "\n")
