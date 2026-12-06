// Short-time Fourier transforms, Welch's power spectral density and spectrograms.
//
// [stft] and [istft] follow librosa's `stft` and `istft` (framing, centring, window normalization), with frames as
// rows: `frames[t]` is the spectrum of frame t, `n_fft / 2 + 1` bins. [welch_psd] follows `scipy.signal.welch`.
// For streaming, [Stft] transforms one frame at a time without allocating.

// A matrix of `count` frames of `width` values each, row after row in `data`: `frames[t]` is frame t, a slice into
// `data`. Returned by [stft], [spectrogram] and the feature extractors; release it with [free_frames].
Dsp_Frames :: struct(E: Type) {
    data: [] E;
    count: int; // frames
    width: int; // values per frame: bins, mel bands or coefficients
    allocator: Allocator;
}

// Frame `t` of `frames`, borrowed from it.
operator [] :: (frames: Dsp_Frames($E), t: int) -> [] E {
    assert(t >= 0 && t < frames.count, "dsp: frame % of %", t, frames.count);
    result: [] E = ---;
    result.data = frames.data.data + t * frames.width;
    result.count = frames.width;
    return result;
}

// Releases a frame matrix's memory and zeroes it. Safe on a zero one and twice.
free_frames :: (frames: *Dsp_Frames) {
    if frames.data.data {
        push_allocator(frames.allocator);
        array_free(frames.data);
    }
    frames.* = .{};
}

// How a centred STFT pads the signal's ends by n_fft / 2: `ZEROS` (librosa's default, `pad_mode="constant"`) or
// `REFLECT` (mirrored about the end samples, as `torch.stft` and Whisper do).
Dsp_Stft_Padding :: enum u8 {
    ZEROS;
    REFLECT;
}

// The framing of an STFT. The defaults are librosa's.
Stft_Options :: struct {
    n_fft := 2048; // samples per frame, and the FFT size
    hop := 512; // samples between frames
    window_length := 0; // the window's length if shorter than n_fft (centred in it, zero outside); 0 is n_fft
    window := Dsp_Window.HANN; // periodic
    kaiser_beta: float64 = 8.6;
    center := true; // pad by n_fft / 2 at each end, so frame t is centred on sample t hop
    padding := Dsp_Stft_Padding.ZEROS;
}

// One-frame STFT state for streaming: a real FFT plan, the window and scratch. Make it with [init], release it with
// [close].
Stft :: struct(T: Type) #modify {
    return T == float32 || T == float64, "dsp.Stft: T must be float32 or float64";
} {
    options: Stft_Options;
    window: [] T; // n_fft points, zero outside the window's length

    // Private to the module.
    plan: Real_Fft_Plan(T);
    frame: [] T;
    allocator: Allocator;
}

// Makes `s` ready for frames of `options.n_fft` samples. Allocates a plan and about 2 n_fft values from
// `context.allocator`; release them with [close].
init :: (s: *Stft($T), options: Stft_Options) {
    assert(options.n_fft >= 1 && options.hop >= 1, "dsp.init: an Stft needs n_fft and hop of at least 1, not % and %", options.n_fft, options.hop);
    close(s);
    s.allocator = context.allocator;
    s.options = options;
    n := options.n_fft;
    s.plan = make_real_fft_plan(T, n);
    s.window = stft_window(T, options);
    s.frame = NewArray(n, T, false);
}

// Releases an Stft's memory and zeroes it. Safe on a zero one and twice.
close :: (s: *Stft) {
    if !s.frame.data return;
    push_allocator(s.allocator);
    close(*s.plan);
    array_free(s.window);
    array_free(s.frame);
    s.* = .{};
}

// The spectrum of one frame of `n_fft` samples, windowed, into `bins` (n_fft / 2 + 1 of them). Allocates nothing.
transform_frame :: (s: *Stft($T), samples: [] T, bins: [] Complex(T)) {
    n := s.options.n_fft;
    assert(n > 0, "dsp.transform_frame: the Stft isn't initialized; use init");
    assert(samples.count == n, "dsp.transform_frame: the frame has % samples; n_fft is %", samples.count, n);
    for i: 0..n - 1 s.frame[i] = samples[i] * s.window[i];
    fft_forward(*s.plan, s.frame, bins);
}

// The windowed frame whose spectrum is `bins`: the inverse FFT times the window, ready to overlap-add. Allocates
// nothing.
inverse_frame :: (s: *Stft($T), bins: [] Complex(T), samples: [] T) {
    n := s.options.n_fft;
    assert(n > 0, "dsp.inverse_frame: the Stft isn't initialized; use init");
    assert(samples.count == n, "dsp.inverse_frame: the frame has % samples; n_fft is %", samples.count, n);
    fft_inverse(*s.plan, bins, samples);
    for i: 0..n - 1 samples[i] *= s.window[i];
}

// How many frames [stft] makes of `sample_count` samples.
stft_frame_count :: (sample_count: int, options: Stft_Options) -> int {
    padded := sample_count + ifx options.center then 2 * (options.n_fft / 2) else 0;
    if padded < options.n_fft return 0;
    return 1 + (padded - options.n_fft) / options.hop;
}

// The short-time Fourier transform of `x`, as `librosa.stft(x, n_fft, hop_length, win_length, window, center,
// pad_mode)` transposed: one row of n_fft / 2 + 1 bins per frame. Allocates the result from `context.allocator`.
//
// ```jai
// #import "Math";
// rate :: 8000.0;
// x := NewArray(4000, float64);
// defer array_free(x);
// for *x it.* = sin(TAU64 * 1000 * it_index / rate);
// s := stft(x, .{ n_fft = 256, hop = 64 });
// defer free_frames(*s);
// assert(s.width == 129);
// peak := 0;
// for s[10] if abs(it) > abs(s[10][peak]) peak = it_index;
// assert(peak == 32); // 1000 Hz is bin 1000 / (8000 / 256)
// ```
stft :: (x: [] $T, options := Stft_Options.{}) -> Dsp_Frames(Complex(T)) #modify {
    return T == float32 || T == float64, "dsp.stft: x must be float32 or float64";
} {
    result: Dsp_Frames(Complex(T));
    result.allocator = context.allocator;
    n := options.n_fft;
    result.width = n / 2 + 1;
    result.count = stft_frame_count(x.count, options);
    result.data = NewArray(result.count * result.width, Complex(T), false);

    s: Stft(T);
    init(*s, options);
    defer close(*s);
    samples := NewArray(n, T, false);
    defer array_free(samples);
    offset := ifx options.center then n / 2 else 0;
    for t: 0..result.count - 1 {
        start := t * options.hop - offset;
        for i: 0..n - 1 samples[i] = padded_sample(x, start + i, options.padding);
        transform_frame(*s, samples, result[t]);
    }
    return result;
}

// The signal whose STFT is `frames`, by windowed overlap-add divided by the summed squared window, as
// `librosa.istft(frames, hop_length, win_length, window, center, length)`. `length`, if not negative, is the number
// of samples to return (cut or padded with zeros); otherwise as many as the frames cover, less the centring pad.
// Allocates the result from `context.allocator`.
istft :: (frames: Dsp_Frames(Complex($T)), options := Stft_Options.{}, length := -1) -> [] T {
    n := options.n_fft;
    hop := options.hop;
    assert(frames.count == 0 || frames.width == n / 2 + 1, "dsp.istft: the frames have % bins; n_fft % needs %", frames.width, n, n / 2 + 1);
    total := ifx frames.count then n + hop * (frames.count - 1) else 0;
    y := NewArray(total, T);
    defer array_free(y);
    norm := NewArray(total, T);
    defer array_free(norm);

    s: Stft(T);
    init(*s, options);
    defer close(*s);
    samples := NewArray(n, T, false);
    defer array_free(samples);
    for t: 0..frames.count - 1 {
        inverse_frame(*s, frames[t], samples);
        start := t * hop;
        for i: 0..n - 1 {
            y[start + i] += samples[i];
            norm[start + i] += s.window[i] * s.window[i];
        }
    }
    // librosa divides wherever the squared-window sum is above the type's smallest normal number.
    tiny :: #run smallest_normal(T);
    for i: 0..total - 1 if norm[i] > tiny y[i] /= norm[i];

    start := ifx options.center then n / 2 else 0;
    count: int;
    if length >= 0 count = length;
    else count = max(0, total - start - (ifx options.center then n / 2 else 0));
    result := NewArray(count, T);
    available := min(count, max(0, total - start));
    if available > 0 memcpy(result.data, y.data + start, available * size_of(T));
    return result;
}

// |STFT|^power of `x`: power 2 (the default) gives power, 1 magnitude. Allocates the result from
// `context.allocator`.
spectrogram :: (x: [] $T, options := Stft_Options.{}, power: float64 = 2) -> Dsp_Frames(T) #modify {
    return T == float32 || T == float64, "dsp.spectrogram: x must be float32 or float64";
} {
    s := stft(x, options);
    defer free_frames(*s);
    result: Dsp_Frames(T);
    result.allocator = context.allocator;
    result.count = s.count;
    result.width = s.width;
    result.data = NewArray(s.data.count, T, false);
    for s.data {
        p := abs_squared(it);
        if power == 2 result.data[it_index] = p;
        else if power == 1 result.data[it_index] = sqrt(p);
        else result.data[it_index] = cast(T) pow(cast(float64) p, power / 2);
    }
    return result;
}

// Whether windows of `window` placed every `hop` samples sum to a constant, within `tolerance`, as
// `scipy.signal.check_COLA(window, len(window), len(window) - hop)`: the condition for plain overlap-add to
// reconstruct a signal. A periodic Hann window passes at hops of n/2 and n/4.
check_cola :: (window: [] $T, hop: int, tolerance: float64 = 1.0e-10) -> bool {
    return overlap_sums_are_constant(window, hop, tolerance, false);
}

// Whether the squared windows at `hop` never sum to zero, as `scipy.signal.check_NOLA`: the condition for [istft] to
// invert an STFT.
check_nola :: (window: [] $T, hop: int, tolerance: float64 = 1.0e-10) -> bool {
    assert(hop >= 1, "dsp.check_nola: hop must be at least 1");
    for phase: 0..min(hop, window.count) - 1 {
        sum: float64 = 0;
        i := phase;
        while i < window.count {
            sum += cast(float64) window[i] * window[i];
            i += hop;
        }
        if sum <= tolerance return false;
    }
    return true;
}

// What [welch_psd] removes from each segment before its FFT.
Dsp_Detrend :: enum u8 {
    NONE;
    CONSTANT; // the mean (SciPy's default)
    LINEAR; // the least-squares line
}

// Whether [welch_psd] gives a density (V²/Hz) or a power spectrum (V²).
Dsp_Psd_Scaling :: enum u8 {
    DENSITY;
    SPECTRUM;
}

// The options of [welch_psd]. The defaults are `scipy.signal.welch`'s.
Welch_Options :: struct {
    segment_length := 256; // nperseg
    overlap := -1; // noverlap; -1 is half a segment
    n_fft := 0; // 0 is segment_length; larger zero-pads each segment
    window := Dsp_Window.HANN; // periodic
    kaiser_beta: float64 = 8.6;
    detrend := Dsp_Detrend.CONSTANT;
    scaling := Dsp_Psd_Scaling.DENSITY;
}

// Welch's estimate of the one-sided power spectral density of `x` sampled at `rate` Hz: the mean of windowed,
// overlapping segments' periodograms, as `scipy.signal.welch(x, rate, window, nperseg, noverlap, nfft, detrend)`.
// Returns the n_fft / 2 + 1 frequencies and their densities, both allocated from `context.allocator`. A signal
// shorter than a segment is analysed as one segment of its length, as SciPy does.
welch_psd :: (x: [] $T, rate: float64, options := Welch_Options.{}) -> frequencies: [] T, psd: [] T #modify {
    return T == float32 || T == float64, "dsp.welch_psd: x must be float32 or float64";
} {
    segment := min(options.segment_length, x.count);
    assert(segment >= 1, "dsp.welch_psd: x is empty");
    overlap := ifx options.overlap >= 0 then options.overlap else segment / 2;
    assert(overlap < segment, "dsp.welch_psd: the overlap (%) must be less than the segment length (%)", overlap, segment);
    n_fft := ifx options.n_fft > 0 then options.n_fft else segment;
    assert(n_fft >= segment, "dsp.welch_psd: n_fft (%) must be at least the segment length (%)", n_fft, segment);
    step := segment - overlap;
    bins := n_fft / 2 + 1;

    w := NewArray(segment, float64, false);
    defer array_free(w);
    fill_window(w, options.window, beta = options.kaiser_beta);
    sum_w, sum_w2: float64;
    for w {
        sum_w += it;
        sum_w2 += it * it;
    }
    scale: float64;
    if options.scaling == .DENSITY scale = 1 / (rate * sum_w2);
    else scale = 1 / (sum_w * sum_w);

    plan := make_real_fft_plan(float64, n_fft);
    defer close(*plan);
    buffer := NewArray(n_fft, float64);
    defer array_free(buffer);
    spectrum := NewArray(bins, Complex64, false);
    defer array_free(spectrum);
    accumulated := NewArray(bins, float64);
    defer array_free(accumulated);

    segments := (x.count - segment) / step + 1;
    for k: 0..segments - 1 {
        start := k * step;
        for i: 0..segment - 1 buffer[i] = cast(float64) x[start + i];
        detrend(array_view(buffer, 0, segment), options.detrend);
        for i: 0..segment - 1 buffer[i] *= w[i];
        for i: segment..n_fft - 1 buffer[i] = 0;
        fft_forward(*plan, buffer, spectrum);
        for spectrum accumulated[it_index] += abs_squared(it);
    }

    frequencies := NewArray(bins, T, false);
    psd := NewArray(bins, T, false);
    for k: 0..bins - 1 {
        p := accumulated[k] * scale / segments;
        // One-sided: every bin but DC, and Nyquist for even n_fft, stands for its negative twin too.
        if k > 0 && !(n_fft % 2 == 0 && k == n_fft / 2) p *= 2;
        psd[k] = cast(T) p;
        frequencies[k] = cast(T) (k * rate / n_fft);
    }
    return frequencies, psd;
}

#scope_module

// The analysis window of an STFT: `window_length` points of `options.window`, centred in n_fft, as librosa pads it.
stft_window :: ($T: Type, options: Stft_Options) -> [] T {
    n := options.n_fft;
    length := ifx options.window_length > 0 then min(options.window_length, n) else n;
    w := NewArray(n, T);
    offset := (n - length) / 2;
    fill_window(array_view(w, offset, length), options.window, beta = options.kaiser_beta);
    return w;
}

// Sample i of `x`, or of its padding beyond the ends.
padded_sample :: inline (x: [] $T, i: int, padding: Dsp_Stft_Padding) -> T {
    if i >= 0 && i < x.count return x[i];
    if padding == .ZEROS || x.count == 1 return 0;
    // Reflection about the end samples, without repeating them, as numpy.pad(mode="reflect"); it repeats for pads
    // longer than the signal.
    period := 2 * (x.count - 1);
    j := i % period;
    if j < 0 j += period;
    if j >= x.count j = period - j;
    return x[j];
}

smallest_normal :: ($T: Type) -> T {
    #if T == float32 return FLOAT32_MIN;
    else return FLOAT64_MIN;
}

#scope_file

overlap_sums_are_constant :: (window: [] $T, hop: int, tolerance: float64, squared: bool) -> bool {
    assert(hop >= 1, "dsp.check_cola: hop must be at least 1");
    first: float64;
    for phase: 0..hop - 1 {
        sum: float64 = 0;
        i := phase;
        while i < window.count {
            v := cast(float64) window[i];
            sum += ifx squared then v * v else v;
            i += hop;
        }
        if phase == 0 first = sum;
        else if abs(sum - first) > tolerance return false;
    }
    return true;
}

detrend :: (x: [] float64, kind: Dsp_Detrend) {
    n := x.count;
    if kind == .NONE || n == 0 return;
    mean: float64 = 0;
    for x mean += it;
    mean /= n;
    if kind == .CONSTANT || n == 1 {
        for *x it.* -= mean;
        return;
    }
    // Least squares against t = i - (n - 1) / 2, which is centred, so the slope and offset separate.
    centre := (n - 1) / cast(float64) 2;
    sxy, sxx: float64;
    for x {
        t := it_index - centre;
        sxy += t * (it - mean);
        sxx += t * t;
    }
    slope := sxy / sxx;
    for *x it.* -= mean + slope * (it_index - centre);
}
