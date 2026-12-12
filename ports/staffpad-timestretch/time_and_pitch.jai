// SPDX-License-Identifier: GPL-2.0-or-later
// A port of StaffPad's TimeAndPitch and Audacity's FormantShifter, from Audacity 3.7.9.
// Upstream: libraries/lib-time-and-pitch/StaffPad/TimeAndPitch.cpp, CircularSampleBuffer.h and FormantShifter.cpp.
// Licensed under the GNU GPL, version 2 or later: see LICENSE and NOTICE.
//
// This is a phase-locked vocoder. Each hop is windowed and transformed; the spectrum's peaks advance by the phase
// their frequency predicts, and the bins around each peak follow it, keeping their phase relation to it. Stereo goes
// through mid/side, with peaks found on mid only and both channels locked to them, so the image holds. Rounding and
// evaluation order follow upstream exactly, so don't simplify the float32 arithmetic here. Comments mark the places
// where something looks odd because upstream does it that way.

Time_And_Pitch :: struct {
    fft_size: int;
    bins: int;
    channels: int;
    max_block_size: int;
    reduce_imaging: bool;

    // `init_formants` turns these on; `shift_formants` then decides per hop. Upstream's callback is this one case.
    has_formant_shifter: bool;
    shift_formants: bool;
    sample_rate: int;
    formant_cutoff_quefrency: float64;

    #as using state: Time_And_Pitch_State;
}

#scope_module

Time_And_Pitch_State :: struct {
    fft: Fft;
    random: Mt19937;

    in_resample: [2] Ring;
    in_ring: [2] Ring;
    out_ring: [2] Ring;
    normalization: Ring;

    timeseries: [2][] float32;
    spectrum: [2][] Complex32;
    power: [] float32;
    phase: [2][] float32;
    last_phase: [2][] float32;
    phase_accum: [2][] float32;
    cos_window: [] float32;
    sq_window: [] float32;
    last_power: [] float32;
    random_phases: [] float32;
    peak_index: [] s32;
    trough_index: [] s32;

    envelope: [] Complex32;
    cepstrum: [] float32;
    envelope_real: [] float32;
    weights: [] float32;
    resampled: [] float32;

    exact_hop_a: float64 = 512;
    hop_a_error: float64 = 0;
    exact_hop_s: float64 = 0;
    next_exact_hop_s: float64 = 512;
    hop_s_error: float64 = 0;

    resample_read_pos: float64 = 0;
    available_output := 0;
    overlap_a := cast(float64) OVERLAP;
    analysis_hop_counter := 0;
    expected_phase_change: float64 = 0.01;
    time_stretch: float64 = 1;
    pitch_factor: float64 = 1;
    out_write_offset := 0;

    memory: *void;
    allocator: Allocator;
}

Complex32 :: struct {
    re, im: float32;
}

OVERLAP :: 4;

// Delay-line storage whose size is a power of two, addressed relative to a moving position.
Ring :: struct {
    data: [] float32;
    position: int;
    mask: int;
}

ring_size_for :: (n: int) -> int {
    size := 1;
    while size < n size *= 2;
    return size;
}

read_block :: (r: *Ring, start: int, target: *float32, n: int) #no_context {
    first := (r.position + start) & r.mask;
    to_end := r.data.count - first;
    if to_end > n {
        memcpy(target, r.data.data + first, n * size_of(float32));
    } else {
        memcpy(target, r.data.data + first, to_end * size_of(float32));
        memcpy(target + to_end, r.data.data, (n - to_end) * size_of(float32));
    }
}

write_block :: (r: *Ring, start: int, source: *float32, n: int) #no_context {
    first := (r.position + start) & r.mask;
    to_end := r.data.count - first;
    if to_end > n {
        memcpy(r.data.data + first, source, n * size_of(float32));
    } else {
        memcpy(r.data.data + first, source, to_end * size_of(float32));
        memcpy(r.data.data, source + to_end, (n - to_end) * size_of(float32));
    }
}

write_add_with_gain :: (r: *Ring, start: int, source: *float32, n: int, gain: float32) #no_context {
    add :: (d: *float32, s: *float32, count: int, gain: float32) #no_context {
        for i: 0..count - 1 d[i] += s[i] * gain;
    }
    first := (r.position + start) & r.mask;
    to_end := r.data.count - first;
    if to_end > n {
        add(r.data.data + first, source, n, gain);
    } else {
        add(r.data.data + first, source, to_end, gain);
        add(r.data.data, source + to_end, n - to_end, gain);
    }
}

clear_block :: (r: *Ring, start: int, n: int) #no_context {
    first := (r.position + start) & r.mask;
    to_end := r.data.count - first;
    if to_end > n {
        memset(r.data.data + first, 0, n * size_of(float32));
    } else {
        memset(r.data.data + first, 0, to_end * size_of(float32));
        memset(r.data.data, 0, (n - to_end) * size_of(float32));
    }
}

ring_reset :: (r: *Ring) #no_context {
    if r.data.count memset(r.data.data, 0, r.data.count * size_of(float32));
    r.position = 0;
}

advance :: inline (r: *Ring, n: int) #no_context {
    r.position = (r.position + n) & r.mask;
}

#scope_export

// Prepares `t` for `fft_size` (a power of two from 32 to 2^20), one or two channels, and feeding or retrieving at most
// `max_block_size` frames per call. Pass `formant_sample_rate` above 0 to enable the formant shifter (see
// `shift_formants`). Everything is allocated here, from `context.allocator`: feeding and retrieving never allocate.
init :: (t: *Time_And_Pitch, fft_size := 4096, channels := 1, max_block_size := 1024, reduce_imaging := true, formant_sample_rate := 0) -> ok: bool, error: string {
    if fft_size < 32 || fft_size > (1 << 20) || (fft_size & (fft_size - 1)) != 0 return false, "fft_size must be a power of two from 32 to 2^20";
    if channels != 1 && channels != 2 return false, "channels must be 1 or 2";
    if max_block_size < 1 return false, "max_block_size must be positive";

    t.* = .{};
    t.fft_size = fft_size;
    t.bins = fft_size / 2 + 1;
    t.channels = channels;
    t.max_block_size = max_block_size;
    t.reduce_imaging = reduce_imaging;
    t.has_formant_shifter = formant_sample_rate > 0;
    t.sample_rate = formant_sample_rate;
    t.formant_cutoff_quefrency = 0.002;
    t.allocator = context.allocator;

    // Measure, allocate as one block, then hand out the pieces.
    total := lay_out(t, null);
    t.memory = alloc(total);
    memset(t.memory, 0, total);
    lay_out(t, t.memory);

    // Upstream's generator is seeded once per setup, and reset() leaves it running.
    seed(*t.random, 0);
    // std::uniform_real_distribution<float>(-pi, pi), with pi as a float32.
    PI_F :: cast(float32) 3.14159265358979323846;
    for *t.random_phases it.* = uniform_float(*t.random, -PI_F, PI_F);

    t.expected_phase_change = TWO_PI_ROUNDED_TO_F32 / cast(float64) fft_size;

    // For perfect integer-factor overlaps the first sample needs to be 0 and the last non-zero.
    for i: 0..fft_size - 1 {
        angle := TWO_PI_ROUNDED_TO_F32 * (cast(float64) cast(float32) i) / (cast(float64) cast(float32) fft_size);
        _, c := sin_cos(cast(float32) angle);
        w := (cast(float32) -0.5) * c + 0.5;
        t.cos_window[i] = w;
        t.sq_window[i] = w * w;
    }

    fft_init(*t.fft, fft_size, t.memory);
    reset(t);
    return true, "";
} @Opens

// Frees everything `init` took. Safe to call twice, or after a failed `init`.
deinit :: (t: *Time_And_Pitch) {
    if t.memory {
        push_allocator(t.allocator);
        free(t.memory);
    }
    t.* = .{};
}

// Discards all buffered audio and starts over. The factors stay, but the phase scrambler's random generator doesn't
// restart, so output with `reduce_imaging` isn't the same as from a fresh `init`, as upstream.
reset :: (t: *Time_And_Pitch) {
    t.analysis_hop_counter = 0;
    t.available_output = 0;
    for ch: 0..t.channels - 1 {
        ring_reset(*t.in_resample[ch]);
        ring_reset(*t.in_ring[ch]);
        ring_reset(*t.out_ring[ch]);
        memset(t.last_phase[ch].data, 0, t.bins * size_of(float32));
        memset(t.phase_accum[ch].data, 0, t.bins * size_of(float32));
    }
    ring_reset(*t.normalization);
    memset(t.last_power.data, 0, t.bins * size_of(float32));
    t.out_write_offset = 0;
    t.hop_a_error = 0;
    t.hop_s_error = 0;
    t.exact_hop_s = 0;
    t.resample_read_pos = 0;
}

// Sets the time and pitch factors, effective from the next hop or so. `time` of 2 means twice as long; `pitch` of 2 means an
// octave up. Upstream was tested in 0.5 to 2 and warns that far outside that it may be noisy.
set_factors :: (t: *Time_And_Pitch, time: float64, pitch: float64) {
    assert(t.memory != null, "init the Time_And_Pitch first");
    assert(time > 0 && pitch > 0);
    t.pitch_factor = pitch;
    t.time_stretch = time * pitch;

    t.overlap_a = cast(float64) OVERLAP;
    overlap_s := cast(float64) OVERLAP;
    if t.time_stretch > 1.0 t.overlap_a *= t.time_stretch;
    else overlap_s /= t.time_stretch;

    t.exact_hop_a = (cast(float64) t.fft_size) / t.overlap_a;
    // Switches after processing the next block, unless it's the first one.
    t.next_exact_hop_s = (cast(float64) t.fft_size) / overlap_s;
    if t.exact_hop_s == 0 t.exact_hop_s = t.next_exact_hop_s;
}

// About how many more input frames until the next analysis hop. Might be 1 or 2 too high. For very small stretch
// ratios, several hops may be needed before any output, so ask again.
samples_to_next_hop :: (t: *Time_And_Pitch) -> int {
    return max(0, (cast(int) ceil(t.exact_hop_a)) - t.analysis_hop_counter + 1);
} @UseResult

// How many frames of processed output are ready to `retrieve`.
available_output :: (t: *Time_And_Pitch) -> int {
    return t.available_output;
} @UseResult

// Feeds up to `max_block_size` frames. Pass `right` only for stereo, with the same length as `left`.
feed :: (t: *Time_And_Pitch, left: [] float32, right: [] float32 = .[]) {
    assert(t.memory != null, "init the Time_And_Pitch first");
    n := left.count;
    assert(n <= t.max_block_size);
    assert(t.channels == 1 || right.count == n);

    write_block(*t.in_resample[0], 0, left.data, n);
    advance(*t.in_resample[0], n);
    if t.channels == 2 {
        write_block(*t.in_resample[1], 0, right.data, n);
        advance(*t.in_resample[1], n);
    }
    t.resample_read_pos -= cast(float64) n;

    // Happens if audio arrives before `set_factors`.
    if t.exact_hop_s == 0 t.exact_hop_s = t.next_exact_hop_s;

    // Integer hop sizes for this feed. The error accumulators make them fluctuate by one to reach arbitrary ratios.
    // They're fixed for the whole feed even if it crosses several hops, which is why block size can matter.
    hop_s := cast(int) (t.exact_hop_s + t.hop_s_error);
    hop_a := cast(int) (t.exact_hop_a + t.hop_a_error);

    step: float64 = 0;
    read_pos := t.resample_read_pos;
    while read_pos < 0 {
        int_pos := cast(int) floor(read_pos);
        frac_pos := cast(float32) (read_pos - cast(float64) int_pos);
        for ch: 0..t.channels - 1 {
            r := *t.in_resample[ch];
            history: [6] float32 = ---;
            for i: 0..5 history[i] = r.data.data[(r.position + int_pos - 6 + i) & r.mask];
            s := ifx frac_pos == 0 then history[2] else lagrange6(*history, frac_pos);
            out := *t.in_ring[ch];
            out.data.data[out.position] = s;
            advance(out, 1);
        }
        t.analysis_hop_counter += 1;
        step += 1;

        if t.analysis_hop_counter >= hop_a {
            t.analysis_hop_counter -= hop_a;
            t.hop_s_error += t.exact_hop_s - cast(float64) hop_s;
            t.hop_a_error += t.exact_hop_a - cast(float64) hop_a;
            for ch: 0..t.channels - 1 read_block(*t.in_ring[ch], -t.fft_size, t.timeseries[ch].data, t.fft_size);
            process_hop(t, hop_a, hop_s);
        }
        read_pos = t.resample_read_pos + step * t.pitch_factor;
    }
    t.resample_read_pos = read_pos;
}

// Takes `left.count` frames of output, up to `max_block_size`. Like upstream it doesn't check that many are available:
// see `available_output`.
retrieve :: (t: *Time_And_Pitch, left: [] float32, right: [] float32 = .[]) {
    assert(t.memory != null, "init the Time_And_Pitch first");
    n := left.count;
    assert(n <= t.max_block_size);
    assert(t.channels == 1 || right.count == n);
    for ch: 0..t.channels - 1 {
        out := ifx ch == 0 then left.data else right.data;
        ring := *t.out_ring[ch];
        read_block(ring, 0, out, n);
        clear_block(ring, 0, n);
        // Approximates 1/x above 1 but fades to 0 near 0, to avoid fade-in clicks.
        normalization := *t.normalization;
        ONE_OVER_CURVE: float32 : 1.0 / 16.0;
        for i: 0..n - 1 {
            x := normalization.data.data[(normalization.position + i) & normalization.mask];
            out[i] *= x / (x * x + ONE_OVER_CURVE);
        }
        advance(ring, n);
    }
    clear_block(*t.normalization, 0, n);
    advance(*t.normalization, n);

    t.out_write_offset -= n;
    t.available_output -= n;
    t.exact_hop_s = t.next_exact_hop_s;
}

// Pitch shift only, in place: `feed` then `retrieve` of the same block. Output is delayed by `latency_samples`.
process_pitch_shift :: (t: *Time_And_Pitch, pitch: float64, left: [] float32, right: [] float32 = .[]) {
    set_factors(t, 1.0, pitch);
    feed(t, left, right);
    retrieve(t, left, right);
}

// Latency in input samples.
latency_samples :: (t: *Time_And_Pitch) -> int {
    return t.fft_size - t.fft_size / OVERLAP + 3; // 3 for resampling
} @UseResult

// Latency in output samples for a given stretch (`time * pitch`). Discarding this many output samples at the start
// aligns the output with the input, as `Stretcher` does.
latency_samples_for_stretch_ratio :: (t: *Time_And_Pitch, stretch: float32) -> int {
    third: float32 = (cast(float32) 1) / 3;
    two_thirds: float32 = (cast(float32) 2) / 3;
    coeff := ifx stretch < 1 then third else two_thirds;
    return cast(int) ((cast(float32) latency_samples(t)) * (stretch * coeff + (1 - coeff)));
} @UseResult

#scope_file

Layout :: struct {
    base: *u8;
    offset: int;
}

take :: (l: *Layout, bytes: int) -> *void {
    l.offset = (l.offset + 63) & ~63;
    p := ifx l.base then l.base + l.offset else null;
    l.offset += bytes;
    return p;
}

floats :: (l: *Layout, out: *[] float32, count: int) {
    out.data = take(l, count * size_of(float32));
    out.count = count;
}

complexes :: (l: *Layout, out: *[] Complex32, count: int) {
    out.data = take(l, count * size_of(Complex32));
    out.count = count;
}

indices :: (l: *Layout, out: *[] s32, count: int) {
    out.data = take(l, count * size_of(s32));
    out.count = count;
}

ring :: (l: *Layout, out: *Ring, wanted: int) {
    size := ring_size_for(wanted);
    floats(l, *out.data, size);
    out.mask = size - 1;
}

lay_out :: (t: *Time_And_Pitch, base: *u8) -> total: int {
    l: Layout;
    l.base = base;

    // The FFT's memory comes first: fft_init works from t.memory.
    l.offset = fft_scratch_bytes(t.fft_size);

    // The size matters: processPitchShift writes behind the read position while starting up, and that audio comes
    // back around when the ring wraps. So this is exactly upstream's size.
    out_size := t.fft_size + 2 * t.max_block_size; // 1 block extra for safety

    for ch: 0..t.channels - 1 {
        ring(*l, *t.in_resample[ch], t.max_block_size + 6);
        ring(*l, *t.in_ring[ch], t.fft_size);
        ring(*l, *t.out_ring[ch], out_size);
        floats(*l, *t.timeseries[ch], t.fft_size);
        complexes(*l, *t.spectrum[ch], t.bins);
        floats(*l, *t.phase[ch], t.bins);
        floats(*l, *t.last_phase[ch], t.bins);
        floats(*l, *t.phase_accum[ch], t.bins);
    }
    ring(*l, *t.normalization, out_size);
    floats(*l, *t.power, t.bins);
    floats(*l, *t.last_power, t.bins);
    floats(*l, *t.random_phases, t.bins);
    floats(*l, *t.cos_window, t.fft_size);
    floats(*l, *t.sq_window, t.fft_size);
    indices(*l, *t.peak_index, t.bins);
    indices(*l, *t.trough_index, t.bins);

    if t.has_formant_shifter {
        complexes(*l, *t.envelope, t.bins);
        floats(*l, *t.cepstrum, t.fft_size);
        floats(*l, *t.envelope_real, t.bins);
        floats(*l, *t.weights, t.bins);
        floats(*l, *t.resampled, t.bins);
    }
    return l.offset + 64;
}

// 6-point Lagrange interpolator (SNR ~ -35.2 dB), between samples 2 and 3 of `smp`, with 0 <= t < 1.
lagrange6 :: inline (smp: *[6] float32, t: float32) -> float32 #no_context {
    // Each of these is a float32 division in upstream, so write them as float32 divisions.
    ONE_THIRD: float32 : #run f32_div(1, 3);
    ONE_30TH: float32 : #run f32_div(1, 30);
    TWO_THIRDS: float32 : #run f32_div(2, 3);
    ONE_24TH: float32 : #run f32_div(1, 24);
    FIVE_12THS: float32 : #run f32_div(5, 12);
    SEVEN_12THS: float32 : #run f32_div(7, 12);
    SEVEN_24THS: float32 : #run f32_div(7, 24);
    ONE_6TH: float32 : #run f32_div(1, 6);
    ONE_120TH: float32 : #run f32_div(1, 120);
    ONE_12TH: float32 : #run f32_div(1, 12);

    ym2 := smp.*[0];
    ym1 := smp.*[1];
    y0 := smp.*[2];
    y1 := smp.*[3];
    y2 := smp.*[4];
    y3 := smp.*[5];

    ym1_y1 := ym1 + y1;
    twentyfourth_ym2_y2 := ONE_24TH * (ym2 + y2);
    c0 := y0;
    c1 := (cast(float32) 0.05) * ym2 - 0.5 * ym1 - ONE_THIRD * y0 + y1 - 0.25 * y2 + ONE_30TH * y3;
    c2 := TWO_THIRDS * ym1_y1 - 1.25 * y0 - twentyfourth_ym2_y2;
    c3 := FIVE_12THS * y0 - SEVEN_12THS * y1 + SEVEN_24THS * y2 - ONE_24TH * (ym2 + ym1 + y3);
    c4 := 0.25 * y0 - ONE_6TH * ym1_y1 + twentyfourth_ym2_y2;
    c5 := ONE_120TH * (y3 - ym2) + ONE_24TH * (ym1 - y2) + ONE_12TH * (y1 - y0);

    // Estrin's scheme
    t2 := t * t;
    return (c0 + c1 * t) + (c2 + c3 * t) * t2 + (c4 + c5 * t) * t2 * t2;
}

f32_div :: (a: float32, b: float32) -> float32 {
    return a / b;
}

// Upstream writes these as 0.15915494309f and 6.283185307f, which round to the same float32 values.
ONE_OVER_TWO_PI: float32 : 0.15915494;
TWO_PI: float32 : 6.2831855;

// 2 pi as a float32, which upstream uses as a double in places. Written out: on the official compiler a float32 constant converted to float64
// seems to keep its literal's own value (round 10: read that way, Jacket gives that compiler's hashes).
TWO_PI_ROUNDED_TO_F32: float64 : 6.283185482025146484375;

// Wraps a phase into -pi..pi.
unwrap_phase :: inline (arg: float32) -> float32 #no_context {
    return arg - round_to_even(arg * ONE_OVER_TWO_PI) * TWO_PI;
}

// Upstream unwraps four values at a time with its float32 SIMD rint. For what's left over, which is only the Nyquist bin
// here, overload resolution finds C's rint(double) instead, so that one bin is computed in float64.
unwrap_phase_tail :: inline (arg: float32) -> float32 #no_context {
    return cast(float32) ((cast(float64) arg) - round_to_even_f64(cast(float64) (arg * ONE_OVER_TWO_PI)) * TWO_PI_ROUNDED_TO_F32);
}

// Rotates an even-sized array by half its size, to align the FFT's phase at the center.
fft_shift :: (v: [] float32) #no_context {
    half := v.count / 2;
    a := v.data;
    b := v.data + half;
    for i: 0..half - 1 {
        tmp := a[i];
        a[i] = b[i];
        b[i] = tmp;
    }
}

lr_to_ms :: (ch1: [] float32, ch2: [] float32) #no_context {
    a := ch1.data;
    b := ch2.data;
    for i: 0..ch1.count - 1 {
        l := a[i];
        r := b[i];
        a[i] = 0.5 * (l + r);
        b[i] = 0.5 * (l - r);
    }
}

ms_to_lr :: (ch1: [] float32, ch2: [] float32) #no_context {
    a := ch1.data;
    b := ch2.data;
    for i: 0..ch1.count - 1 {
        m := a[i];
        s := b[i];
        a[i] = m + s;
        b[i] = m - s;
    }
}

multiply_by :: (v: [] float32, by: [] float32) #no_context {
    a := v.data;
    b := by.data;
    for i: 0..v.count - 1 a[i] *= b[i];
}

// Multiplies each bin by e^(i * theta), with theta being new_phase - old_phase, or new_phase if old_phase is null.
rotate_bins :: (old_phase: *float32, new_phase: *float32, bins: *Complex32, n: int) #no_context {
    for i: 0..n - 1 {
        theta := ifx old_phase then new_phase[i] - old_phase[i] else new_phase[i];
        s, c := sin_cos(theta);
        re := bins[i].re;
        im := bins[i].im;
        bins[i].re = re * c - im * s;
        bins[i].im = re * s + im * c;
    }
}

// Returns the forward transform in Audacity's format: bins complex values, with DC and Nyquist purely real.
forward_real :: (fft: *Fft, input: *float32, spec: [] Complex32) #no_context {
    floats := cast(*float32) spec.data;
    fft_forward(fft, input, floats);
    dc := floats[0];
    nyquist := floats[1];
    spec[0] = .{ dc, 0 };
    spec[spec.count - 1] = .{ nyquist, 0 };
}

// `output` holds fft.size reals. The result is scaled by fft.size.
inverse_real :: (fft: *Fft, spec: [] Complex32, output: *float32) #no_context {
    memcpy(output, spec.data, fft.size * size_of(float32));
    output[0] = spec[0].re;
    output[1] = spec[spec.count - 1].re;
    fft_backward(fft, output, output);
}

time_stretch_hop :: (t: *Time_And_Pitch, a_a: float32, a_s: float32) #no_context {
    alpha := a_s / a_a; // the real stretch factor, based on integer hop sizes

    // For stereo, peaks come from the mid channel only.
    norms := t.power.data;
    norms_last := t.last_power.data;
    bins := t.bins;
    peaks := t.peak_index.data;
    troughs := t.trough_index.data;
    num_peaks := 0;
    num_troughs := 0;

    // These compare the previous frame's centre bin against this frame's neighbours, as upstream does.
    lowest := norms[0];
    trough: s32 = 0;
    if norms_last[0] >= norms[1] {
        peaks[num_peaks] = 0;
        num_peaks += 1;
        troughs[num_troughs] = 0;
        num_troughs += 1;
    }
    for i: 1..bins - 2 {
        if norms_last[i] >= norms[i - 1] && norms_last[i] >= norms[i + 1] {
            peaks[num_peaks] = cast(s32) i;
            num_peaks += 1;
            troughs[num_troughs] = trough;
            num_troughs += 1;
            trough = cast(s32) i;
            lowest = norms[i];
        } else if norms[i] < lowest {
            lowest = norms[i];
            trough = cast(s32) i;
        }
    }
    if norms_last[bins - 1] > norms[bins - 2] {
        peaks[num_peaks] = cast(s32) (bins - 1);
        num_peaks += 1;
        troughs[num_troughs] = trough;
        num_troughs += 1;
    }

    if num_peaks == 0 {
        // Use the largest bin of the last frame.
        max_index := 0;
        max_value := norms_last[0];
        for i: 1..bins - 1 {
            if norms_last[i] > max_value {
                max_value = norms_last[i];
                max_index = i;
            }
        }
        peaks[0] = cast(s32) max_index;
        num_peaks = 1;
    }

    expected_a := a_a * cast(float32) t.expected_phase_change;
    expected_s := a_s * cast(float32) t.expected_phase_change;

    for ch: 0..t.channels - 1 {
        p := t.phase[ch].data;
        p_l := t.last_phase[ch].data;
        acc := t.phase_accum[ch].data;

        // Time integration for all peaks.
        for i: 0..num_peaks - 1 {
            n := peaks[i];
            fn := cast(float32) n;
            fn_expected_a := fn * expected_a;
            fn_expected_s := fn * expected_s;
            acc[n] = acc[n] + alpha * unwrap_phase(p[n] - p_l[n] - fn_expected_a) + fn_expected_s;
        }

        // From the first peak down to 0.
        n := cast(int) peaks[0];
        while n > 0 {
            acc[n - 1] = acc[n] - alpha * unwrap_phase(p[n] - p[n - 1]);
            n -= 1;
        }

        // 'Grow' from pairs of peaks to the lowest norm in between.
        for i: 0..num_peaks - 2 {
            mid := cast(int) troughs[i + 1];
            n = peaks[i];
            while n < mid {
                acc[n + 1] = acc[n] + alpha * unwrap_phase(p[n + 1] - p[n]);
                n += 1;
            }
            n = peaks[i + 1];
            while n > mid + 1 {
                acc[n - 1] = acc[n] - alpha * unwrap_phase(p[n] - p[n - 1]);
                n -= 1;
            }
        }

        // The last peak to the end.
        n = peaks[num_peaks - 1];
        while n < bins - 1 {
            acc[n + 1] = acc[n] + alpha * unwrap_phase(p[n + 1] - p[n]);
            n += 1;
        }
    }

    memcpy(t.last_power.data, t.power.data, bins * size_of(float32));
    for ch: 0..t.channels - 1 memcpy(t.last_phase[ch].data, t.phase[ch].data, bins * size_of(float32));
}

// Upsampling (pitching down) brings spectral components down, including those that were beyond the Nyquist. From
// `begin`, the spectrum is a mirror image, which if not filtered by the resampler can sound like aliasing when what's
// mirrored is a harmonic series. Scrambling the phases there keeps the natural energy fluctuations but sounds like
// noise, which is what one typically gets at those frequencies. Mid or mono only, as upstream.
apply_imaging_reduction :: (t: *Time_And_Pitch) {
    ALIGNMENT :: 16.0; // 64 / sizeof(float)
    half := cast(float64) (t.fft_size / 2);
    begin := cast(int) (ceil((half * t.pitch_factor + 1) / ALIGNMENT) * ALIGNMENT);
    if begin >= t.bins return;

    n := t.bins - begin;
    rotate_bins(null, t.random_phases.data, t.spectrum[0].data + begin, n);

    // Rotating the random phase vector left by a random amount gives pseudo-random sequences of phases.
    middle := uniform_below(*t.random, cast(u32) n);
    reverse :: (v: *float32, count: int) #no_context {
        i := 0;
        j := count - 1;
        while i < j {
            tmp := v[i];
            v[i] = v[j];
            v[j] = tmp;
            i += 1;
            j -= 1;
        }
    }
    p := t.random_phases.data;
    reverse(p, middle);
    reverse(p + middle, n - middle);
    reverse(p, n);
}

// Processes one hop already in `timeseries` and adds the result to the output rings.
process_hop :: (t: *Time_And_Pitch, hop_a: int, hop_s: int) {
    channels := t.channels;
    if t.exact_hop_a != t.exact_hop_s {
        if channels == 2 lr_to_ms(t.timeseries[0], t.timeseries[1]);

        for ch: 0..channels - 1 {
            multiply_by(t.timeseries[ch], t.cos_window);
            fft_shift(t.timeseries[ch]);
        }

        // Norm and phase.
        for ch: 0..channels - 1 forward_real(*t.fft, t.timeseries[ch].data, t.spectrum[ch]);
        spec0 := t.spectrum[0].data;
        for i: 0..t.bins - 1 t.power[i] = spec0[i].re * spec0[i].re + spec0[i].im * spec0[i].im;
        for ch: 0..channels - 1 {
            spec := t.spectrum[ch].data;
            phase := t.phase[ch].data;
            for i: 0..t.bins - 1 phase[i] = atan2_f32(spec[i].im, spec[i].re);
        }

        if t.shift_formants shift_formants(t, 1 / t.pitch_factor);

        if t.reduce_imaging && t.pitch_factor < 1 apply_imaging_reduction(t);

        time_stretch_hop(t, cast(float32) hop_a, cast(float32) hop_s);

        for ch: 0..channels - 1 {
            acc := t.phase_accum[ch].data;
            simd_part := t.bins & ~3;
            for i: 0..simd_part - 1 acc[i] = unwrap_phase(acc[i]);
            for i: simd_part..t.bins - 1 acc[i] = unwrap_phase_tail(acc[i]);
        }

        for ch: 0..channels - 1 rotate_bins(t.phase[ch].data, t.phase_accum[ch].data, t.spectrum[ch].data, t.bins);
        for ch: 0..channels - 1 inverse_real(*t.fft, t.spectrum[ch], t.timeseries[ch].data);

        scale := (cast(float32) 1) / (cast(float32) t.fft_size);
        for ch: 0..channels - 1 {
            ts := t.timeseries[ch].data;
            for i: 0..t.fft_size - 1 ts[i] *= scale;
        }

        if channels == 2 ms_to_lr(t.timeseries[0], t.timeseries[1]);

        for ch: 0..channels - 1 {
            fft_shift(t.timeseries[ch]);
            multiply_by(t.timeseries[ch], t.cos_window);
        }
    } else {
        // Stretch factor 1: just apply the window.
        for ch: 0..channels - 1 multiply_by(t.timeseries[ch], t.sq_window);
    }

    EIGHT_THIRDS_F32: float64 : 2.6666667461395263671875; // 8/3 as a float32: see TWO_PI_ROUNDED_TO_F32
    gain := cast(float32) (t.time_stretch * (EIGHT_THIRDS_F32 / t.overlap_a)); // overlap-add normalization
    for ch: 0..channels - 1 write_add_with_gain(*t.out_ring[ch], t.out_write_offset, t.timeseries[ch].data, t.fft_size, gain);
    write_add_with_gain(*t.normalization, t.out_write_offset, t.sq_window.data, t.fft_size, gain);

    t.out_write_offset += hop_s;
    t.available_output += hop_s;
}

map_to_positive_half_index :: inline (index: int, full_size: int) -> int #no_context {
    i: int;
    if index >= 0 i = index % full_size;
    else i = full_size - (-index % full_size);
    if i > full_size / 2 i = full_size - i;
    return i;
}

// Audacity's FormantShifter::Process, on the mid or mono channel. Takes the cepstrum of the log magnitude, keeps the
// low quefrencies to get the spectral envelope, and weights the bins by the ratio of the envelope moved along the
// frequency axis by `factor` to the envelope itself. Tuned for voice.
shift_formants :: (t: *Time_And_Pitch, factor: float64) {
    if factor <= 0 || t.formant_cutoff_quefrency == 0 return;

    fft_size := t.fft_size;
    bins := t.bins;

    // The log of the normalized magnitude. (This assumes that the window averages to 1.)
    normalizer := fast_log2(cast(float32) fft_size);
    for i: 0..bins - 1 t.envelope[i] = .{ 0.5 * fast_log2(t.power[i]) - normalizer, 0 };

    // The cosine transform of the log magnitude, or the cepstrum.
    inverse_real(*t.fft, t.envelope, t.cepstrum.data);

    // "Lifter" the cepstrum.
    bin_cutoff := cast(int) ((cast(float64) t.sample_rate) * t.formant_cutoff_quefrency * factor);
    if bin_cutoff < fft_size / 2 {
        memset(t.cepstrum.data + bin_cutoff + 1, 0, (fft_size - 2 * bin_cutoff - 1) * size_of(float32));
    }

    // Get the envelope back.
    forward_real(*t.fft, t.cepstrum.data, t.envelope);
    fft_size_f := cast(float32) fft_size;
    for i: 0..bins - 1 t.envelope_real[i] = exp2_f32(t.envelope[i].re / fft_size_f);

    // The weights are the ratio of the desired envelope to the current one.
    for i: 0..bins - 1 {
        env := t.envelope_real[i];
        t.weights[i] = ifx is_normal(env) then (cast(float32) 1) / env else 0;
    }

    last_non_zeroed_bin := resample_freq_domain(t, factor);

    // Limit the weights to 100, or 20 dB. The purpose is adding energy to formants or removing it, which doesn't need
    // more, and this avoids unreasonable amplification.
    for i: 0..bins - 1 {
        w := t.envelope_real[i] * t.weights[i];
        t.weights[i] = ifx (cast(float32) 100) < w then 100 else w;
    }

    // If the signal was downsampled to pitch it up, the factor is below 1 and the resampler had to zero the upper
    // envelope bins. Rather than zero the spectrum there too, keep the original: it sounds better.
    for i: last_non_zeroed_bin..bins - 1 t.weights[i] = 1;

    spec := t.spectrum[0].data;
    for i: 0..bins - 1 {
        w := t.weights[i];
        re := spec[i].re;
        im := spec[i].im;
        spec[i].re = re * w - im * 0;
        spec[i].im = re * 0 + im * w;
    }
}

is_normal :: inline (x: float32) -> bool #no_context {
    exponent := ((cast(*u32) *x).* >> 23) & 255;
    return exponent != 0 && exponent != 255;
}

// Stretches `envelope_real` along the frequency axis, returning the first bin past the part that was filled.
resample_freq_domain :: (t: *Time_And_Pitch, factor: float64) -> int {
    x := t.envelope_real.data;
    tmp := t.resampled.data;
    size := t.bins;
    end := min(size, cast(int) ((cast(float64) size) * factor));
    for i: 0..end - 1 {
        i_f64 := cast(float64) i;
        int_pos := cast(int) (i_f64 / factor);
        one_times_i := cast(float64) (cast(float32) i);
        frac_pos := cast(float32) (one_times_i / factor - cast(float64) int_pos);
        k := map_to_positive_half_index(int_pos, t.fft_size);
        l := map_to_positive_half_index(int_pos + 1, t.fft_size);
        tmp[i] = (1 - frac_pos) * x[k] + frac_pos * x[l];
    }
    memcpy(x, tmp, end * size_of(float32));
    if end < size memset(x + end, 0, (size - end) * size_of(float32));
    return end;
}
