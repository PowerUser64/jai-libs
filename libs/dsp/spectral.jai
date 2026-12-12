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
transform_frame :: (s: *Stft($T), samples: [] T, bins: [] Dsp_Complex(T)) {
    n := s.options.n_fft;
    assert(n > 0, "dsp.transform_frame: the Stft isn't initialized; use init");
    assert(samples.count == n, "dsp.transform_frame: the frame has % samples; n_fft is %", samples.count, n);
    for i: 0..n - 1 s.frame[i] = samples[i] * s.window[i];
    fft_forward(*s.plan, s.frame, bins);
}

// The windowed frame whose spectrum is `bins`: the inverse FFT times the window, ready to overlap-add. Allocates
// nothing.
inverse_frame :: (s: *Stft($T), bins: [] Dsp_Complex(T), samples: [] T) {
    n := s.options.n_fft;
    assert(n > 0, "dsp.inverse_frame: the Stft isn't initialized; use init");
    assert(samples.count == n, "dsp.inverse_frame: the frame has % samples; n_fft is %", samples.count, n);
    fft_inverse(*s.plan, bins, samples);
    for i: 0..n - 1 samples[i] *= s.window[i];
}

// An STFT over a stream, in blocks of any size: it collects samples into frames every `hop`, hands each frame's
// spectrum to your code as `bins`, and with [process] overlap-adds the results back into a stream, normalized by the
// window-square sum, so that leaving `bins` alone gives the input back. `n_fft`, `hop`, `window_length`, `window` and
// `kaiser_beta` of the options apply; `center` and `padding` don't, since a stream has no ends.
//
// [init] refuses a window and hop that can't give the input back. What decides it is the smallest S, over the samples of
// a hop, of the sum of the squares of the windows covering it. Dividing by S brings noise down by sqrt S at best, so
// rounding, and anything your code does to the bins, reaches the worst sample multiplied by about [stream_noise_gain],
// 1 / sqrt S. In float32 that may be up to 1000, for a rounding error around 1e-4 of the signal; in float64, up to 1e6,
// for 2e-10. A periodic Hann window at a hop of n_fft is 0 at its first sample, and can't do it at all. For [analyze] alone,
// nothing needs to add back up, so `analysis_only` lets any hop up to n_fft through.
//
// The output of [process] is the input [stream_latency] samples late: the n_fft - 1 it takes for a sample's last frame
// to arrive when samples come one at a time, whatever the sizes of the blocks. Make it with [init] and release it with
// [close]. The transforms allocate nothing and take no locks.
//
// ```jai
// #import "Math";
// spec: Stft_Stream(float64);
// init(*spec, .{ n_fft = 64, hop = 16 });
// defer close(*spec);
// x: [512] float64;
// for *x it.* = sin(0.1 * it_index);
// y: [512] float64;
// frames := 0;
// process(*spec, x, y, #code { frames += 1; }); // Change spec.bins here to filter
// assert(frames == 32);
// late := stream_latency(spec);
// assert(late == 63 && abs(y[400] - x[400 - late]) < 1.0e-12);
// ```
Stft_Stream :: struct(T: Type = float32) {
    #assert(T == float32 || T == float64) "dsp.Stft_Stream: T must be float32 or float64";
    bins: [] Dsp_Complex(T); // n_fft / 2 + 1: the current frame's spectrum, yours to read and change

    // Private to the module.
    stft: Stft(T);
    input: [] T; // n_fft: samples so far, oldest first
    analysis_only: bool;
    filled: int;
    overlap: [] T; // n_fft: output being built, starting at the frame's first sample
    frame: [] T; // n_fft: the inverse transform
    scale: [] T; // hop: 1 / the window-square sum at each place in a hop
    emitted: int; // samples of `overlap` already played, up to hop
    frame_waiting: bool; // this sample's frame is transformed and its code has run, and it needs inverting
    allocator: Allocator;
}

// The largest [stream_noise_gain] that [init] accepts, for each sample type.
STREAM_NOISE_LIMIT_FLOAT32 :: 1000.0;
STREAM_NOISE_LIMIT_FLOAT64 :: 1.0e6;

// How much a stream with these options amplifies rounding, and changes to its bins, at its worst sample: 1 / sqrt S, with
// S the smallest sum of squares of the windows covering any sample. Infinity means some sample isn't covered at all.
// Allocates and frees a window from `context.allocator`.
//
// ```jai
// #import "Math";
// assert(stream_noise_gain(.{ n_fft = 64, hop = 64, window = .RECTANGULAR }) == 1);
// assert(stream_noise_gain(.{ n_fft = 64, hop = 16 }) < 1);
// assert(stream_noise_gain(.{ n_fft = 64, hop = 64 }) == FLOAT64_INFINITY); // Hann is 0 at its first sample
// ```
stream_noise_gain :: (options: Stft_Options) -> float64 {
    assert(options.n_fft >= 1 && options.hop >= 1 && options.hop <= options.n_fft, "dsp.stream_noise_gain: n_fft is % and hop %; hop must be from 1 to n_fft", options.n_fft, options.hop);
    window := stft_window(float64, options);
    defer array_free(window);
    smallest: float64 = FLOAT64_INFINITY;
    for phase: 0..options.hop - 1 {
        sum: float64;
        i := phase;
        while i < window.count {
            sum += window[i] * window[i];
            i += options.hop;
        }
        smallest = min(smallest, sum);
    }
    if smallest <= 0 return FLOAT64_INFINITY;
    return 1 / sqrt(smallest);
}

// Makes `s` ready for a stream. Allocates about 5 n_fft values and a plan from `context.allocator`; release them with
// [close]. Calling it again re-initializes it. Stops with an assertion naming them if the window and hop can't give the
// input back in this sample type, leaving `s` closed, unless `analysis_only`, which is then for [analyze] and not [process].
init :: (s: *Stft_Stream($T), options: Stft_Options, analysis_only := false) {
    close(s);
    if !(options.hop >= 1 && options.hop <= options.n_fft) {
        assert(false, "dsp.init: an Stft_Stream's hop must be from 1 to n_fft, not % with n_fft %", options.hop, options.n_fft);
        return;
    }
    if !analysis_only {
        noise := stream_noise_gain(options);
        limit := ifx T == float32 then STREAM_NOISE_LIMIT_FLOAT32 else STREAM_NOISE_LIMIT_FLOAT64;
        if !(noise == noise && noise <= limit) {
            assert(false, "dsp.init: an Stft_Stream(%) with a % window, n_fft % and hop % can't give its input back: its worst sample amplifies noise by %, and the limit is %. Use a smaller hop, or analysis_only = true if it's only for analyze", T, options.window, options.n_fft, options.hop, noise, limit);
            return;
        }
    }
    s.allocator = context.allocator;
    s.analysis_only = analysis_only;
    init(*s.stft, options);
    n := options.n_fft;
    hop := options.hop;
    s.bins = NewArray(n / 2 + 1, Dsp_Complex(T));
    s.input = NewArray(n, T);
    s.overlap = NewArray(n, T);
    s.frame = NewArray(n, T, false);
    s.scale = NewArray(hop, T);
    if !analysis_only {
        for s.stft.window s.scale[it_index % hop] += it * it;
        for *s.scale it.* = 1 / it.*;
    }
    reset(s);
}

// Releases an Stft_Stream's memory and zeroes it. Safe on a zero one and twice.
close :: (s: *Stft_Stream) {
    if !s.input.data return;
    push_allocator(s.allocator);
    close(*s.stft);
    array_free(s.bins);
    array_free(s.input);
    array_free(s.overlap);
    array_free(s.frame);
    array_free(s.scale);
    s.* = .{};
}

// Clears the stream, as if it had only ever been given silence. Allocates nothing.
reset :: (s: *Stft_Stream) {
    for *s.input it.* = 0;
    for *s.overlap it.* = 0;
    s.filled = s.stft.options.n_fft - s.stft.options.hop;
    s.emitted = s.stft.options.hop;
    s.frame_waiting = false;
}

// How late [process]'s output is, in samples.
stream_latency :: (s: Stft_Stream) -> int {
    return s.stft.options.n_fft - 1;
} @UseResult

// Runs `input` through the stream into `output`, which must be as long and may be the same slice; `on_frame` runs once
// per frame with `s.bins` holding its spectrum, ready to change. As in any `#expand`, a `return` inside the code
// returns from the procedure around it. Allocates nothing.
process :: (s: *Stft_Stream($T), input: [] T, output: [] T, on_frame: Code) #expand {
    assert(input.count == output.count, "dsp.process: input has % samples and output %", input.count, output.count);
    assert(!s.analysis_only, "dsp.process: this Stft_Stream was made with analysis_only, for analyze");
    __dsp_index := 0;
    while stream_advance(s, input, output, *__dsp_index) {
        #insert on_frame;
        s.frame_waiting = true;
    }
}

// Runs `input` through the stream for analysis alone, with no output: `on_frame` runs once per frame with `s.bins`
// holding its spectrum. Don't mix it with [process] on one stream. Allocates nothing.
analyze :: (s: *Stft_Stream($T), input: [] T, on_frame: Code) #expand {
    __dsp_index := 0;
    while stream_advance(s, input, .[], *__dsp_index) {
        #insert on_frame;
    }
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
stft :: (x: [] $T, options := Stft_Options.{}) -> Dsp_Frames(Dsp_Complex(T)) #modify {
    return T == float32 || T == float64, "dsp.stft: x must be float32 or float64";
} {
    result: Dsp_Frames(Dsp_Complex(T));
    result.allocator = context.allocator;
    n := options.n_fft;
    result.width = n / 2 + 1;
    result.count = stft_frame_count(x.count, options);
    result.data = NewArray(result.count * result.width, Dsp_Complex(T), false);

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
istft :: (frames: Dsp_Frames(Complex32), options := Stft_Options.{}, length := -1) -> [] float32 {
    return inverse_of_frames(frames.data, frames.count, frames.width, options, length);
} @UseResult

istft :: (frames: Dsp_Frames(Complex64), options := Stft_Options.{}, length := -1) -> [] float64 {
    return inverse_of_frames(frames.data, frames.count, frames.width, options, length);
} @UseResult

// Two procedures above, and one here that takes the frames' parts: the official compiler doesn't match a Dsp_Frames(Complex64) with a parameter
// of type `Dsp_Frames(Dsp_Complex(T))` ("Type wanted: Dsp_Frames; type given: Dsp_Complex(T=float64)", round 10).
inverse_of_frames :: (data: [] Dsp_Complex($T), frame_count: int, width: int, options: Stft_Options, length: int) -> [] T {
    n := options.n_fft;
    hop := options.hop;
    assert(frame_count == 0 || width == n / 2 + 1, "dsp.istft: the frames have % bins; n_fft % needs %", width, n, n / 2 + 1);
    total := ifx frame_count then n + hop * (frame_count - 1) else 0;
    y := NewArray(total, T);
    defer array_free(y);
    norm := NewArray(total, T);
    defer array_free(norm);

    s: Stft(T);
    init(*s, options);
    defer close(*s);
    samples := NewArray(n, T, false);
    defer array_free(samples);
    for t: 0..frame_count - 1 {
        bins: [] Dsp_Complex(T);
        bins.data = data.data + t * width;
        bins.count = width;
        inverse_frame(*s, bins, samples);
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
        else result.data[it_index] = cast(T) pow_f64(cast(float64) p, power / 2);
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

#scope_module

// Takes samples of `input` from `index.*`, writing their output, until a frame is ready, and then returns true with its
// spectrum in `s.bins`. The caller runs its code and comes back. Returns false when `input` runs out.
stream_advance :: (s: *Stft_Stream($T), input: [] T, output: [] T, index: *int) -> bool {
    if s.input.count == 0 {
        assert(false, "dsp: init the Stft_Stream first");
        for *output it.* = 0;
        return false;
    }
    n := s.stft.options.n_fft;
    hop := s.stft.options.hop;
    i := index.*;
    while true {
        if s.frame_waiting {
            s.frame_waiting = false;
            inverse_frame(*s.stft, s.bins, s.frame);
            // The new frame's first sample is the next one to play: last hop's frames move along by a hop.
            for j: 0..n - hop - 1 s.overlap[j] = s.overlap[j + hop];
            for j: n - hop..n - 1 s.overlap[j] = 0;
            for j: 0..n - 1 s.overlap[j] += s.frame[j];
            s.emitted = 0;
            if output.count {
                output[i] = s.overlap[0] * s.scale[0];
                s.emitted = 1;
                i += 1;
            }
        }
        if i >= input.count break;
        s.input[s.filled] = input[i];
        s.filled += 1;
        if s.filled == n {
            transform_frame(*s.stft, s.input, s.bins);
            for j: 0..n - hop - 1 s.input[j] = s.input[j + hop];
            s.filled = n - hop;
            if !output.count i += 1;
            index.* = i;
            return true;
        }
        if output.count {
            output[i] = ifx s.emitted < hop then s.overlap[s.emitted] * s.scale[s.emitted] else 0;
            if s.emitted < hop s.emitted += 1;
        }
        i += 1;
    }
    index.* = i;
    return false;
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
