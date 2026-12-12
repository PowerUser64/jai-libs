// Mel filterbanks, mel spectrograms, log-mel features and MFCCs, matching librosa, and Whisper's log-mel front end.
//
// The defaults are librosa's: Slaney's mel scale (linear below 1 kHz, logarithmic above) with Slaney's area
// normalization; `htk = true` gives the HTK scale, 2595 log10(1 + f/700). [whisper_log_mel] reproduces OpenAI
// Whisper's `log_mel_spectrogram` for a 16 kHz signal.

// How [make_mel_filterbank] scales each triangle: `SLANEY` (librosa's default) divides by its width in Hz so each
// has the same area; `NONE` leaves them with a peak of 1.
Dsp_Mel_Norm :: enum u8 {
    SLANEY;
    NONE;
}

// Triangular filters mapping the n_fft / 2 + 1 bins of a power spectrum to `mel_count` mel bands, as
// `librosa.filters.mel`. Make it with [make_mel_filterbank], apply it with [apply_mel_filterbank], release it with
// [close].
Mel_Filterbank :: struct(T: Type) #modify {
    return T == float32 || T == float64, "dsp.Mel_Filterbank: T must be float32 or float64";
} {
    mel_count: int;
    bin_count: int;
    weights: [] T; // mel_count rows of bin_count weights, as librosa's matrix
    first_bin: [] int; // each band's first and one past its last nonzero bin
    end_bin: [] int;
    allocator: Allocator;
}

// The mel bank for a sample rate of `rate` Hz and FFTs of `n_fft`, with bands from `fmin` to `fmax` Hz (`fmax`
// negative is rate / 2). Computed in float64. Allocates about mel_count (n_fft / 2 + 1) values from
// `context.allocator`; release them with [close]. Works in `#run`.
//
// ```jai
// #import "Math";
// bank := make_mel_filterbank(float32, rate = 16000, n_fft = 400, mel_count = 80);
// defer close(*bank);
// assert(bank.mel_count == 80 && bank.bin_count == 201);
// ```
make_mel_filterbank :: ($T: Type, rate: float64, n_fft: int, mel_count := 128, fmin: float64 = 0, fmax: float64 = -1, htk := false, norm := Dsp_Mel_Norm.SLANEY) -> Mel_Filterbank(T) #modify {
    return T == float32 || T == float64, "dsp.make_mel_filterbank: T must be float32 or float64";
} {
    assert(mel_count >= 1 && n_fft >= 1, "dsp.make_mel_filterbank: mel_count and n_fft must be at least 1");
    if fmax < 0 fmax = rate / 2;
    bank: Mel_Filterbank(T);
    bank.allocator = context.allocator;
    bank.mel_count = mel_count;
    bins := n_fft / 2 + 1;
    bank.bin_count = bins;
    bank.weights = NewArray(mel_count * bins, T);
    bank.first_bin = NewArray(mel_count, int);
    bank.end_bin = NewArray(mel_count, int);

    // mel_count + 2 edges equally spaced in mels.
    edges := NewArray(mel_count + 2, float64, false);
    defer array_free(edges);
    low := hz_to_mel(fmin, htk);
    high := hz_to_mel(fmax, htk);
    for *edges it.* = mel_to_hz(low + (high - low) * it_index / cast(float64) (mel_count + 1), htk);

    for m: 0..mel_count - 1 {
        left := edges[m];
        centre := edges[m + 1];
        right := edges[m + 2];
        scale: float64 = 1;
        if norm == .SLANEY scale = 2 / (right - left);
        first := bins;
        end := 0;
        for k: 0..bins - 1 {
            f := k * rate / n_fft;
            lower := (f - left) / (centre - left);
            upper := (right - f) / (right - centre);
            w := min(lower, upper);
            if w <= 0 continue;
            bank.weights[m * bins + k] = cast(T) (w * scale);
            if k < first first = k;
            end = k + 1;
        }
        if end == 0 first = 0;
        bank.first_bin[m] = first;
        bank.end_bin[m] = end;
    }
    return bank;
} @Opens

// Releases a filterbank's memory and zeroes it. Safe on a zero one and twice.
close :: (bank: *Mel_Filterbank) {
    if bank.mel_count == 0 return;
    push_allocator(bank.allocator);
    array_free(bank.weights);
    array_free(bank.first_bin);
    array_free(bank.end_bin);
    bank.* = .{};
}

// The mel bands of one power spectrum: `out[m] = sum_k weights[m][k] spectrum[k]`. Allocates nothing.
apply_mel_filterbank :: (bank: *Mel_Filterbank($T), spectrum: [] T, out: [] T) {
    assert(spectrum.count == bank.bin_count, "dsp.apply_mel_filterbank: the spectrum has % bins; the bank takes %", spectrum.count, bank.bin_count);
    assert(out.count == bank.mel_count, "dsp.apply_mel_filterbank: out has % values; the bank has % bands", out.count, bank.mel_count);
    for m: 0..bank.mel_count - 1 {
        row := bank.weights.data + m * bank.bin_count;
        sum: T = 0;
        for k: bank.first_bin[m]..bank.end_bin[m] - 1 sum += row[k] * spectrum[k];
        out[m] = sum;
    }
}

// A frequency in Hz on the mel scale: Slaney's (librosa's default) or, with `htk`, HTK's.
hz_to_mel :: (hz: float64, htk := false) -> float64 {
    if htk return 2595 * log10(1 + hz / 700);
    F_SP :: cast(float64) 200 / 3;
    MIN_LOG_HZ :: cast(float64) 1000;
    MIN_LOG_MEL :: MIN_LOG_HZ / F_SP;
    if hz < MIN_LOG_HZ return hz / F_SP;
    return MIN_LOG_MEL + log(hz / MIN_LOG_HZ) / slaney_log_step();
} @UseResult

// The inverse of [hz_to_mel].
mel_to_hz :: (mel: float64, htk := false) -> float64 {
    if htk return 700 * (pow_f64(10, mel / 2595) - 1);
    F_SP :: cast(float64) 200 / 3;
    MIN_LOG_HZ :: cast(float64) 1000;
    MIN_LOG_MEL :: MIN_LOG_HZ / F_SP;
    if mel < MIN_LOG_MEL return mel * F_SP;
    return MIN_LOG_HZ * exp(slaney_log_step() * (mel - MIN_LOG_MEL));
} @UseResult

// The options of [mel_spectrogram], [log_mel] and [mfcc]. The defaults are librosa's.
Mel_Options :: struct {
    stft: Stft_Options;
    mel_count := 128;
    fmin: float64 = 0;
    fmax: float64 = -1; // rate / 2
    htk := false;
    norm := Dsp_Mel_Norm.SLANEY;
    power: float64 = 2; // of the STFT's magnitude: 2 power, 1 magnitude
}

// The mel spectrogram of `x` sampled at `rate` Hz: one row of `mel_count` band powers per STFT frame, as
// `librosa.feature.melspectrogram`. Allocates the result from `context.allocator`.
mel_spectrogram :: (x: [] $T, rate: float64, options := Mel_Options.{}) -> Dsp_Frames(T) #modify {
    return T == float32 || T == float64, "dsp.mel_spectrogram: x must be float32 or float64";
} {
    spec := spectrogram(x, options.stft, options.power);
    defer free_frames(*spec);
    bank := make_mel_filterbank(T, rate, options.stft.n_fft, options.mel_count, options.fmin, options.fmax, options.htk, options.norm);
    defer close(*bank);
    result: Dsp_Frames(T);
    result.allocator = context.allocator;
    result.count = spec.count;
    result.width = options.mel_count;
    result.data = NewArray(result.count * result.width, T, false);
    for t: 0..spec.count - 1 apply_mel_filterbank(*bank, spec[t], result[t]);
    return result;
}

// Power to decibels in place, as `librosa.power_to_db(S, ref, amin, top_db)`: `10 log10(max(amin, x) / ref)`, then
// nothing more than `top_db` below the largest value (no floor if `top_db` is negative). Allocates nothing.
power_to_db :: (values: [] $T, ref: float64 = 1, amin: float64 = 1.0e-10, top_db: float64 = 80) {
    offset := 10 * log10(max(amin, ref));
    peak := -FLOAT64_MAX;
    for *values {
        db := 10 * log10(max(amin, cast(float64) it.*)) - offset;
        it.* = cast(T) db;
        if db > peak peak = db;
    }
    if top_db < 0 return;
    floor_db := cast(T) (peak - top_db);
    for *values if it.* < floor_db it.* = floor_db;
}

// The log-mel spectrogram of `x`: [mel_spectrogram] in decibels by [power_to_db] with librosa's defaults (ref 1,
// amin 1e-10, top_db 80). Allocates the result from `context.allocator`.
log_mel :: (x: [] $T, rate: float64, options := Mel_Options.{}, top_db: float64 = 80) -> Dsp_Frames(T) #modify {
    return T == float32 || T == float64, "dsp.log_mel: x must be float32 or float64";
} {
    result := mel_spectrogram(x, rate, options);
    power_to_db(result.data, top_db = top_db);
    return result;
}

// Mel-frequency cepstral coefficients of `x`, as `librosa.feature.mfcc(y=x, sr=rate, n_mfcc=coefficient_count,
// lifter=lifter, ...)`: the orthonormal DCT-II of each [log_mel] frame, first `coefficient_count` terms, liftered if
// `lifter` is positive. Allocates the result from `context.allocator`.
mfcc :: (x: [] $T, rate: float64, coefficient_count := 20, options := Mel_Options.{}, lifter: float64 = 0) -> Dsp_Frames(T) #modify {
    return T == float32 || T == float64, "dsp.mfcc: x must be float32 or float64";
} {
    db := log_mel(x, rate, options);
    defer free_frames(*db);
    return mfcc_from_log_mel(db, coefficient_count, lifter);
}

// MFCCs from log-mel frames made any way (for instance by [whisper_log_mel]): the orthonormal DCT-II of each frame,
// first `coefficient_count` terms, liftered by `1 + (lifter / 2) sin(π (n + 1) / lifter)` if `lifter` is positive.
// Allocates the result from `context.allocator`.
mfcc_from_log_mel :: (log_mel_frames: Dsp_Frames($T), coefficient_count := 20, lifter: float64 = 0) -> Dsp_Frames(T) {
    bands := log_mel_frames.width;
    assert(coefficient_count >= 1 && coefficient_count <= bands, "dsp.mfcc: % coefficients from % mel bands", coefficient_count, bands);
    basis := NewArray(coefficient_count * bands, float64, false);
    defer array_free(basis);
    for k: 0..coefficient_count - 1 {
        scale := ifx k == 0 then sqrt(1 / cast(float64) bands) else sqrt(2 / cast(float64) bands);
        if lifter > 0 scale *= 1 + (lifter / 2) * sin(PI64 * (k + 1) / lifter);
        for i: 0..bands - 1 basis[k * bands + i] = scale * cos(PI64 * k * (2 * i + 1) / cast(float64) (2 * bands));
    }
    result: Dsp_Frames(T);
    result.allocator = context.allocator;
    result.count = log_mel_frames.count;
    result.width = coefficient_count;
    result.data = NewArray(result.count * coefficient_count, T, false);
    for t: 0..result.count - 1 {
        frame := log_mel_frames[t];
        out := result[t];
        for k: 0..coefficient_count - 1 {
            sum: float64 = 0;
            row := basis.data + k * bands;
            for i: 0..bands - 1 sum += row[i] * frame[i];
            out[k] = cast(T) sum;
        }
    }
    return result;
}

// Whisper's log-mel front end for `samples` at 16 kHz, as `whisper.audio.log_mel_spectrogram(samples, n_mels)`
// without its padding: a 400-point periodic Hann STFT every 160 samples, centred with reflection, its last frame
// dropped; power through librosa's Slaney mel bank (`mel_count` 80, or 128 for large-v3); log10 floored at 1e-10
// and at 8 below the peak; then (x + 4) / 4. Whisper's models expect 30 s, 3000 frames: pad or cut the samples to
// 480000 first. Allocates the result from `context.allocator`.
whisper_log_mel :: (samples: [] float32, mel_count := 80) -> Dsp_Frames(float32) {
    options: Stft_Options;
    options.n_fft = 400;
    options.hop = 160;
    options.padding = .REFLECT;
    spec := spectrogram(samples, options);
    defer free_frames(*spec);
    bank := make_mel_filterbank(float32, 16000, 400, mel_count);
    defer close(*bank);

    result: Dsp_Frames(float32);
    result.allocator = context.allocator;
    result.count = max(0, spec.count - 1);
    result.width = mel_count;
    result.data = NewArray(result.count * mel_count, float32, false);
    peak: float32 = -FLOAT32_MAX;
    for t: 0..result.count - 1 {
        out := result[t];
        apply_mel_filterbank(*bank, spec[t], out);
        for *out {
            v := cast(float32) log10(cast(float64) max(it.*, 1.0e-10));
            it.* = v;
            if v > peak peak = v;
        }
    }
    for *result.data it.* = (max(it.*, peak - 8) + 4) / 4;
    return result;
}

#scope_file

// ln(6.4) / 27: Slaney's scale has 27 mels per factor of 6.4 above 1 kHz.
slaney_log_step :: () -> float64 {
    return LOG_STEP;
}

LOG_STEP :: cast(float64) 0.06875177742094912;

log10 :: (x: float64) -> float64 {
    return log(x) / NATURAL_LOG_OF_10;
}

NATURAL_LOG_OF_10 :: 2.302585092994045684017991454684364208;
