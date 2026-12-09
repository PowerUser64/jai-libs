// A port of opus_compare, upstream's quality metric for the RFC 6716 and RFC 8251 test vectors: a pseudo noise-to-mask
// ratio over Bark-like bands, between a reference decoding and one under test. It follows src/opus_compare.c of
// libopus 1.6.1 step for step, except that each window's spectrum comes from an FFT in double precision rather than
// upstream's direct DFT in single precision, which is about 30 times faster and agrees with upstream's results to the
// printed digit (see the README). It reads 16-bit samples already in memory rather than files.
//
// Copyright (c) 2011-2012 Xiph.Org Foundation, Mozilla Corporation
// Written by Jean-Marc Valin and Timothy B. Terriberry
//
// Redistribution and use in source and binary forms, with or without modification, are permitted provided that the
// following conditions are met:
//
// - Redistributions of source code must retain the above copyright notice, this list of conditions and the following
//   disclaimer.
//
// - Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the
//   following disclaimer in the documentation and/or other materials provided with the distribution.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS ``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES,
// INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
// DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
// SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
// SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY,
// WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
#import "Basic";
#import "Math";

Compare_Result :: struct {
    quality: float;     // upstream's "Opus quality metric", in percent; the vector passes when it isn't negative
    error: float64;     // its "internal weighted error"
    failure: string;    // set when the inputs can't be compared, as for a length mismatch
}

// `reference` is the vector's .dec file, always interleaved stereo at 48 kHz; `decoded` has `channels` (1 or 2)
// at `rate`. As `opus_compare [-s] -r rate reference decoded`.
opus_compare :: (reference: [] s16, decoded: [] s16, channels: int, rate := 48000) -> Compare_Result {
    NBANDS :: 21;
    NFREQS :: 240;
    BANDS :: int.[0, 2, 4, 6, 8, 10, 12, 14, 16, 20, 24, 28, 32, 40, 48, 56, 68, 80, 96, 120, 156, 200];
    TEST_WIN_SIZE :: 480;
    TEST_WIN_STEP :: 120;

    downsample := 48000 / rate;
    ybands := NBANDS;
    if rate == {
        case 8000;  ybands = 13;
        case 12000; ybands = 15;
        case 16000; ybands = 17;
        case 24000; ybands = 19;
    }
    yfreqs := NFREQS / downsample;

    xlength := reference.count / 2;
    ylength := decoded.count / channels;
    if xlength != ylength * downsample return .{failure = tprint("sample counts do not match (% != %)", xlength, ylength * downsample)};
    if xlength < TEST_WIN_SIZE return .{failure = tprint("insufficient sample data (% < %)", xlength, TEST_WIN_SIZE)};
    // Everything below is temporary, and gone on return: it's tens of megabytes for a test vector.
    mark := get_temporary_storage_mark();
    defer set_temporary_storage_mark(mark);
    x := NewArray(xlength * 2, float32,, temp);
    for reference x[it_index] = cast(float32) it;
    if channels == 1 for xi: 0..xlength - 1 x[xi] = cast(float32) (0.5 * (x[2 * xi] + x[2 * xi + 1]));
    y := NewArray(decoded.count, float32,, temp);
    for decoded y[it_index] = cast(float32) it;

    nframes := (xlength - TEST_WIN_SIZE + TEST_WIN_STEP) / TEST_WIN_STEP;
    xb := NewArray(nframes * NBANDS * channels, float32,, temp);
    X := NewArray(nframes * NFREQS * channels, float32,, temp);
    Y := NewArray(nframes * yfreqs * channels, float32,, temp);
    band_energy(xb, X, BANDS, NBANDS, x, channels, nframes, TEST_WIN_SIZE, TEST_WIN_STEP, 1);
    band_energy(.[], Y, BANDS, ybands, y, channels, nframes, TEST_WIN_SIZE / downsample, TEST_WIN_STEP / downsample, downsample);

    for xi: 0..nframes - 1 {
        // Frequency masking (low to high): 10 dB/Bark slope.
        for bi: 1..NBANDS - 1 for ci: 0..channels - 1
            xb[(xi * NBANDS + bi) * channels + ci] += 0.1 * xb[(xi * NBANDS + bi - 1) * channels + ci];
        // Frequency masking (high to low): 15 dB/Bark slope.
        for < bi: NBANDS - 2..0 for ci: 0..channels - 1
            xb[(xi * NBANDS + bi) * channels + ci] += 0.03 * xb[(xi * NBANDS + bi + 1) * channels + ci];
        if xi > 0 {
            // Temporal masking: -3 dB/2.5ms slope.
            for bi: 0..NBANDS - 1 for ci: 0..channels - 1
                xb[(xi * NBANDS + bi) * channels + ci] += 0.5 * xb[((xi - 1) * NBANDS + bi) * channels + ci];
        }
        // Allowing some cross-talk.
        if channels == 2 for bi: 0..NBANDS - 1 {
            l := xb[(xi * NBANDS + bi) * channels + 0];
            r := xb[(xi * NBANDS + bi) * channels + 1];
            xb[(xi * NBANDS + bi) * channels + 0] += 0.01 * r;
            xb[(xi * NBANDS + bi) * channels + 1] += 0.01 * l;
        }
        // Apply masking.
        for bi: 0..ybands - 1 for xj: BANDS[bi]..BANDS[bi + 1] - 1 for ci: 0..channels - 1 {
            X[(xi * NFREQS + xj) * channels + ci] += 0.1 * xb[(xi * NBANDS + bi) * channels + ci];
            Y[(xi * yfreqs + xj) * channels + ci] += 0.1 * xb[(xi * NBANDS + bi) * channels + ci];
        }
    }

    // Average of consecutive frames to make comparison slightly less sensitive.
    for bi: 0..ybands - 1 for xj: BANDS[bi]..BANDS[bi + 1] - 1 for ci: 0..channels - 1 {
        xtmp := X[xj * channels + ci];
        ytmp := Y[xj * channels + ci];
        for xi: 1..nframes - 1 {
            xtmp2 := X[(xi * NFREQS + xj) * channels + ci];
            ytmp2 := Y[(xi * yfreqs + xj) * channels + ci];
            X[(xi * NFREQS + xj) * channels + ci] += xtmp;
            Y[(xi * yfreqs + xj) * channels + ci] += ytmp;
            xtmp = xtmp2;
            ytmp = ytmp2;
        }
    }

    // At a lower sampling rate, the last 300 Hz don't count, to allow for different transition bands. At 12 kHz
    // nothing is skipped, because the last band already skips 400 Hz.
    max_compare: int;
    if rate == 48000 max_compare = BANDS[NBANDS];
    else if rate == 12000 max_compare = BANDS[ybands];
    else max_compare = BANDS[ybands] - 3;
    err: float64 = 0;
    for xi: 0..nframes - 1 {
        Ef: float64 = 0;
        for bi: 0..ybands - 1 {
            Eb: float64 = 0;
            xj := BANDS[bi];
            while xj < BANDS[bi + 1] && xj < max_compare {
                for ci: 0..channels - 1 {
                    re: float32 = Y[(xi * yfreqs + xj) * channels + ci] / X[(xi * NFREQS + xj) * channels + ci];
                    im: float32 = cast(float32) (re - log(cast(float64) re) - 1);
                    // Less sensitive around the SILK/CELT cross-over, to allow for mode freedom in the filters.
                    if xj >= 79 && xj <= 81 im *= 0.1;
                    if xj == 80 im *= 0.1;
                    Eb += im;
                }
                xj += 1;
            }
            Eb /= (BANDS[bi + 1] - BANDS[bi]) * channels;
            Ef += Eb * Eb;
        }
        // A fixed normalization means accepting slightly lower quality at lower sampling rates.
        Ef /= NBANDS;
        Ef *= Ef;
        err += Ef * Ef;
    }
    err = pow(err / nframes, 1.0 / 16);
    Q := cast(float32) (100 * (1 - 0.5 * log(1 + err) / log(1.13)));
    return .{quality = Q, error = err};
}

#scope_file

band_energy :: (out: [] float32, ps: [] float32, bands: [] int, nbands: int, input: [] float32, channels: int, nframes: int, window_sz: int, step: int, downsample: int) #no_abc {
    window := NewArray(window_sz, float64,, temp);
    for xj: 0..window_sz - 1 window[xj] = 0.5 - 0.5 * cos((TAU64 / (window_sz - 1)) * xj);
    plan := make_fft_plan(window_sz);
    re := NewArray(window_sz, float64,, temp);
    im := NewArray(window_sz, float64,, temp);
    out_re := NewArray(window_sz, float64,, temp);
    out_im := NewArray(window_sz, float64,, temp);
    ps_sz := window_sz / 2;
    for xi: 0..nframes - 1 {
        for ci: 0..channels - 1 {
            for xk: 0..window_sz - 1 {
                re[xk] = window[xk] * input[(xi * step + xk) * channels + ci];
                im[xk] = 0;
            }
            fft(*plan, re.data, im.data, 1, window_sz, out_re.data, out_im.data, 0);
            for xj: 0..bands[nbands] - 1 {
                r := cast(float32) (out_re[xj] * downsample);
                i := cast(float32) (out_im[xj] * downsample);
                ps[(xi * ps_sz + xj) * channels + ci] = r * r + i * i + 100000;
            }
        }
        if out.count for bi: 0..nbands - 1 for ci: 0..channels - 1 {
            p: float32;
            for xj: bands[bi]..bands[bi + 1] - 1 p += ps[(xi * ps_sz + xj) * channels + ci];
            out[(xi * nbands + bi) * channels + ci] = p / (bands[bi + 1] - bands[bi]);
        }
    }
}

// A mixed-radix FFT (radices 2, 3 and 5, which every window size here factors into), forward: X[k] = sum x[n] e^(-2 pi i nk/N).
Fft_Plan :: struct {
    n: int;
    factors: [..] int;
    cos_table: [] float64;
    sin_table: [] float64;
}

make_fft_plan :: (n: int) -> Fft_Plan {
    plan: Fft_Plan;
    plan.n = n;
    plan.factors.allocator = temp;
    rest := n;
    for p: int.[5, 3, 2] while rest % p == 0 { array_add(*plan.factors, p); rest /= p; }
    assert(rest == 1, "opus_compare: a window of % doesn't factor into 2, 3 and 5", n);
    plan.cos_table = NewArray(n, float64,, temp);
    plan.sin_table = NewArray(n, float64,, temp);
    for 0..n - 1 { plan.cos_table[it] = cos(TAU64 * it / n); plan.sin_table[it] = sin(TAU64 * it / n); }
    return plan;
}

fft :: (plan: *Fft_Plan, in_re: *float64, in_im: *float64, stride: int, n: int, out_re: *float64, out_im: *float64, level: int) #no_abc {
    if n == 1 { out_re[0] = in_re[0]; out_im[0] = in_im[0]; return; }
    p := plan.factors[level];
    m := n / p;
    for r: 0..p - 1 fft(plan, in_re + r * stride, in_im + r * stride, stride * p, m, out_re + r * m, out_im + r * m, level + 1);
    // Butterflies: X[k + q m] = sum over r of W_n^(r (k + q m)) Y_r[k].
    scale := plan.n / n;
    tr: [5] float64;
    ti: [5] float64;
    for k: 0..m - 1 {
        for r: 0..p - 1 { tr[r] = out_re[r * m + k]; ti[r] = out_im[r * m + k]; }
        for q: 0..p - 1 {
            sr, si: float64;
            j := k + q * m;
            for r: 0..p - 1 {
                index := (r * j * scale) % plan.n;
                c := plan.cos_table[index];
                s := plan.sin_table[index];
                sr += tr[r] * c + ti[r] * s;
                si += ti[r] * c - tr[r] * s;
            }
            out_re[j] = sr;
            out_im[j] = si;
        }
    }
}
