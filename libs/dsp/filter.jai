// Streaming filters, in float32 or float64: a biquad, a cascade of sections, a state-variable filter whose cutoff may
// change every sample, a one-pole lowpass or highpass and a DC blocker. Each is a plain struct holding its state:
// `init` and `set_*` compute coefficients, and `tick` and `process` never allocate, lock or print. Every zero value
// passes signal through unchanged.
//
// ```jai
// #import "Math";
// f: Sos_Filter(float32);
// init(*f, #run design_butterworth(2, cutoff = 100, rate = 48000));
// block: [256] float32;
// for *block it.* = 1;
// process(*f, block); // In place; process(*f, input, output) writes elsewhere
// assert(abs(block[255] - 1) < 0.01); // A lowpass passes DC
// ```
//
// Denormals: these filters decay towards zero, and on x64 numbers that small are slow. Flush them to zero around the
// audio callback, or add a tiny offset.
//
// Offline, [lfilter], [sosfilt] and [filtfilt] filter a whole signal in float64, as SciPy's procedures of the same
// names, and allocate their result.

// A biquad section in transposed direct form II, which keeps rounding noise low in float32. The zero value passes
// signal through.
Biquad :: struct(T: Type = float32) {
    #assert(T == float32 || T == float64) "dsp.Biquad: T must be float32 or float64";
    b0: T = 1;
    b1: T;
    b2: T;
    a1: T;
    a2: T;
    z1: T; // State
    z2: T;
}

// Sets the coefficients and clears the state.
init :: (f: *Biquad($T), c: Biquad_Coefficients) {
    set_coefficients(f, c);
    reset(f);
}

// Sets the coefficients and keeps the state, for changing a filter while it runs. A change made between two samples
// takes effect at the next. Doesn't allocate.
set_coefficients :: (f: *Biquad($T), c: Biquad_Coefficients) {
    f.b0 = cast(T) c.b0;
    f.b1 = cast(T) c.b1;
    f.b2 = cast(T) c.b2;
    f.a1 = cast(T) c.a1;
    f.a2 = cast(T) c.a2;
}

// Clears the state, as if the input had been silent forever.
reset :: (f: *Biquad($T)) {
    f.z1 = 0;
    f.z2 = 0;
}

// Filters one sample.
tick :: inline (f: *Biquad($T), x: T) -> T {
    y := f.b0 * x + f.z1;
    f.z1 = (f.b1 * x + f.z2) - f.a1 * y; // Off the critical path but the last step, as SciPy orders it
    f.z2 = f.b2 * x - f.a2 * y;
    return y;
}

// Filters `input` into `output`, which must be as long; they may be the same.
process :: (f: *Biquad($T), input: [] T, output: [] T) {
    assert(input.count == output.count, "dsp.process: input and output differ in length");
    b0, b1, b2, a1, a2 := f.b0, f.b1, f.b2, f.a1, f.a2;
    z1, z2 := f.z1, f.z2;
    for i: 0..input.count - 1 {
        x := input[i];
        y := b0 * x + z1;
        z1 = (b1 * x + z2) - a1 * y;
        z2 = b2 * x - a2 * y;
        output[i] = y;
    }
    f.z1, f.z2 = z1, z2;
}

// Filters `buffer` in place.
process :: (f: *Biquad($T), buffer: [] T) {
    process(f, buffer, buffer);
}

// A cascade of up to [MAX_SOS_SECTIONS] biquads, held inline: it never allocates. The zero value passes signal through.
Sos_Filter :: struct(T: Type = float32) {
    #assert(T == float32 || T == float64) "dsp.Sos_Filter: T must be float32 or float64";
    sections: [MAX_SOS_SECTIONS] Biquad(T);
    count: int;
}

// Sets the sections and clears the state.
init :: (f: *Sos_Filter($T), sos: Sos) {
    f.* = .{};
    set_coefficients(f, sos);
}

// Sets the sections and keeps the state of those already running, for changing a filter while it runs. Sections
// added by a longer cascade start from silence.
set_coefficients :: (f: *Sos_Filter($T), sos: Sos) {
    for i: f.count..sos.count - 1 reset(*f.sections[i]);
    for sos set_coefficients(*f.sections[it_index], it);
    f.count = sos.count;
}

// Clears the state of every section.
reset :: (f: *Sos_Filter($T)) {
    for i: 0..f.count - 1 reset(*f.sections[i]);
}

// Filters one sample through every section.
tick :: (f: *Sos_Filter($T), x: T) -> T {
    y := x;
    for i: 0..f.count - 1 y = tick(*f.sections[i], y);
    return y;
}

// Filters `input` into `output`, which must be as long; they may be the same. Each sample goes through every section
// before the next, so the sections' recursions overlap in the processor.
process :: (f: *Sos_Filter($T), input: [] T, output: [] T) {
    assert(input.count == output.count, "dsp.process: input and output differ in length");
    count := f.count;
    for x, i: input {
        y := x;
        for s: 0..count - 1 {
            q := *f.sections[s];
            out := q.b0 * y + q.z1;
            q.z1 = (q.b1 * y + q.z2) - q.a1 * out;
            q.z2 = q.b2 * y - q.a2 * out;
            y = out;
        }
        output[i] = y;
    }
}

// Filters `buffer` in place.
process :: (f: *Sos_Filter($T), buffer: [] T) {
    process(f, buffer, buffer);
}

// A state-variable filter, trapezoidal-integrated (Zavalishin's topology-preserving transform, in Simper's form): its
// cutoff can change every sample without clicks or blowing up. It gives the response of [design_rbj] with the same
// arguments, for every [Dsp_Filter_Kind]. The zero value passes signal through.
//
// ```jai
// s: Svf(float64);
// init(*s, .LOWPASS, cutoff = 500, rate = 48000, q = 4);
// y := tick(*s, 1);
// set_cutoff(*s, 2000); // Smoothly, mid-stream
// ```
Svf :: struct(T: Type = float32) {
    #assert(T == float32 || T == float64) "dsp.Svf: T must be float32 or float64";
    kind: Dsp_Filter_Kind;
    rate: float64;
    q: float64 = SQRTH;
    gain_db: float64;
    k: T;
    a1: T = 1;
    a2: T;
    a3: T;
    m0: T = 1; // The output mixes the input, band and low outputs
    m1: T;
    m2: T;
    ic1eq: T; // State
    ic2eq: T;
}

// Sets the kind, cutoff (Hz), rate, Q and, for `.PEAKING` and the shelves, the gain, and clears the state.
init :: (s: *Svf($T), kind: Dsp_Filter_Kind, cutoff: float64, rate: float64, q: float64 = SQRTH, gain_db: float64 = 0.0) {
    s.* = .{};
    s.kind = kind;
    s.rate = rate;
    s.q = q;
    s.gain_db = gain_db;
    set_cutoff(s, cutoff);
}

// Changes the cutoff and keeps the state, so it may be called every sample. The cutoff is clamped to between 0.01 Hz
// below and just under half the rate. Doesn't allocate.
set_cutoff :: (s: *Svf($T), cutoff: float64) {
    assert(s.rate > 0, "dsp.set_cutoff: call init on the Svf first");
    fc := clamp(cutoff, 0.01, 0.4999 * s.rate);
    g := tan(PI64 * fc / s.rate);
    k := 1 / s.q;
    m0, m1, m2: float64;
    A: float64 = 1.0;
    if s.kind == .PEAKING || s.kind == .LOW_SHELF || s.kind == .HIGH_SHELF A = pow(cast(float64) 10, s.gain_db / 40);
    if s.kind == {
        case .LOWPASS; m2 = 1;
        case .HIGHPASS;
            m0 = 1;
            m1 = -k;
            m2 = -1;
        case .BANDPASS; m1 = k;
        case .BANDSTOP;
            m0 = 1;
            m1 = -k;
        case .ALLPASS;
            m0 = 1;
            m1 = -2 * k;
        case .PEAKING;
            k = 1 / (s.q * A);
            m0 = 1;
            m1 = k * (A * A - 1);
        case .LOW_SHELF;
            g /= sqrt(A);
            m0 = 1;
            m1 = k * (A - 1);
            m2 = A * A - 1;
        case .HIGH_SHELF;
            g *= sqrt(A);
            m0 = A * A;
            m1 = k * (1 - A) * A;
            m2 = 1 - A * A;
    }
    a1 := 1 / (1 + g * (g + k));
    a2 := g * a1;
    s.k = cast(T) k;
    s.a1 = cast(T) a1;
    s.a2 = cast(T) a2;
    s.a3 = cast(T) (g * a2);
    s.m0 = cast(T) m0;
    s.m1 = cast(T) m1;
    s.m2 = cast(T) m2;
}

// Clears the state.
reset :: (s: *Svf($T)) {
    s.ic1eq = 0;
    s.ic2eq = 0;
}

// Filters one sample, giving the output the filter's kind selects.
tick :: inline (s: *Svf($T), x: T) -> T {
    v3 := x - s.ic2eq;
    v1 := s.a1 * s.ic1eq + s.a2 * v3;
    v2 := s.ic2eq + s.a2 * s.ic1eq + s.a3 * v3;
    s.ic1eq = 2 * v1 - s.ic1eq;
    s.ic2eq = 2 * v2 - s.ic2eq;
    return s.m0 * x + s.m1 * v1 + s.m2 * v2;
}

// Filters one sample, giving the lowpass, bandpass (unity gain at the centre) and highpass outputs at once. These are
// the kind-independent outputs: the shelves' and the peaking filter's gain doesn't apply.
tick_outputs :: (s: *Svf($T), x: T) -> low: T, band: T, high: T {
    v3 := x - s.ic2eq;
    v1 := s.a1 * s.ic1eq + s.a2 * v3;
    v2 := s.ic2eq + s.a2 * s.ic1eq + s.a3 * v3;
    s.ic1eq = 2 * v1 - s.ic1eq;
    s.ic2eq = 2 * v2 - s.ic2eq;
    return v2, s.k * v1, x - s.k * v1 - v2;
}

// Filters `input` into `output`, which must be as long; they may be the same.
process :: (s: *Svf($T), input: [] T, output: [] T) {
    assert(input.count == output.count, "dsp.process: input and output differ in length");
    for input output[it_index] = tick(s, it);
}

// Filters `input` into `output` with the cutoff (Hz) for each sample taken from `cutoff`; all three must be as long.
process :: (s: *Svf($T), input: [] T, output: [] T, cutoff: [] T) {
    assert(input.count == output.count && input.count == cutoff.count, "dsp.process: input, output and cutoff differ in length");
    for input {
        set_cutoff(s, cutoff[it_index]);
        output[it_index] = tick(s, it);
    }
}

// Filters `buffer` in place.
process :: (s: *Svf($T), buffer: [] T) {
    process(s, buffer, buffer);
}

// A one-pole lowpass or highpass, trapezoidal-integrated, so it's exactly -3 dB at the cutoff and the lowpass has a
// zero at Nyquist. The zero value passes signal through.
One_Pole :: struct(T: Type = float32) {
    #assert(T == float32 || T == float64) "dsp.One_Pole: T must be float32 or float64";
    kind := Dsp_Filter_Kind.HIGHPASS; // With a cutoff of 0 until init, so the zero value passes signal through
    rate: float64;
    g: T; // g / (1 + g), with g the prewarped cutoff
    s: T; // State
}

// Sets the kind (`.LOWPASS` or `.HIGHPASS`), cutoff (Hz) and rate, and clears the state.
init :: (p: *One_Pole($T), kind: Dsp_Filter_Kind, cutoff: float64, rate: float64) {
    assert(kind == .LOWPASS || kind == .HIGHPASS, "dsp.init: a One_Pole is a LOWPASS or a HIGHPASS");
    p.* = .{};
    p.kind = kind;
    p.rate = rate;
    set_cutoff(p, cutoff);
}

// Changes the cutoff and keeps the state, so it may be called every sample. Doesn't allocate.
set_cutoff :: (p: *One_Pole($T), cutoff: float64) {
    assert(p.rate > 0, "dsp.set_cutoff: call init on the One_Pole first");
    g := tan(PI64 * clamp(cutoff, 0.0, 0.4999 * p.rate) / p.rate);
    p.g = cast(T) (g / (1 + g));
}

// Clears the state.
reset :: (p: *One_Pole($T)) {
    p.s = 0;
}

// Filters one sample.
tick :: inline (p: *One_Pole($T), x: T) -> T {
    v := (x - p.s) * p.g;
    low := v + p.s;
    p.s = low + v;
    if p.kind == .HIGHPASS return x - low;
    return low;
}

// Filters `input` into `output`, which must be as long; they may be the same.
process :: (p: *One_Pole($T), input: [] T, output: [] T) {
    assert(input.count == output.count, "dsp.process: input and output differ in length");
    for input output[it_index] = tick(p, it);
}

// Filters `buffer` in place.
process :: (p: *One_Pole($T), buffer: [] T) {
    process(p, buffer, buffer);
}

// Removes DC: y[n] = x[n] - x[n-1] + r y[n-1]. The zero value has a cutoff of about 4 Hz at 48 kHz.
Dc_Blocker :: struct(T: Type = float32) {
    #assert(T == float32 || T == float64) "dsp.Dc_Blocker: T must be float32 or float64";
    r: T = 0.9995;
    x1: T; // State
    y1: T;
}

// Sets the cutoff (Hz; 10 by default) at `rate`, and clears the state.
init :: (d: *Dc_Blocker($T), rate: float64, cutoff: float64 = 10.0) {
    d.* = .{};
    d.r = cast(T) exp(-TAU64 * cutoff / rate);
}

// Clears the state.
reset :: (d: *Dc_Blocker($T)) {
    d.x1 = 0;
    d.y1 = 0;
}

// Filters one sample.
tick :: inline (d: *Dc_Blocker($T), x: T) -> T {
    y := x - d.x1 + d.r * d.y1;
    d.x1 = x;
    d.y1 = y;
    return y;
}

// Filters `input` into `output`, which must be as long; they may be the same.
process :: (d: *Dc_Blocker($T), input: [] T, output: [] T) {
    assert(input.count == output.count, "dsp.process: input and output differ in length");
    for input output[it_index] = tick(d, it);
}

// Filters `buffer` in place.
process :: (d: *Dc_Blocker($T), buffer: [] T) {
    process(d, buffer, buffer);
}

// Offline filtering

// How [filtfilt] extends a signal at its ends before filtering, as SciPy's `padtype`.
Dsp_Padding :: enum u8 {
    ODD; // 2 x[0] - x[n], point-symmetric about the end samples (SciPy's default)
    EVEN; // x[n], mirrored about the end samples
    CONSTANT; // The end samples repeated
    NONE; // No extension
}

// Filters `x` by the filter with numerator `b` and denominator `a` (polynomials in z^-1; `a[0]` must be nonzero), from
// silence, as SciPy's `lfilter(b, a, x)`. Works in float64. Allocates the result from `context.allocator`.
//
// ```jai
// y := lfilter(.[1, 1], .[2], float64.[1, 2, 3]); // A two-point average
// defer array_free(y);
// assert(y[0] == 0.5 && y[1] == 1.5 && y[2] == 2.5);
// ```
lfilter :: (b: [] float64, a: [] float64, x: [] $T) -> [] T {
    y := NewArray(x.count, T, initialized = false);
    n := max(a.count, b.count);
    state := NewArray(max(n - 1, 1), float64);
    defer array_free(state);
    run_lfilter(b, a, x, y, state);
    return y;
}

// Filters `x` through a cascade from silence, as SciPy's `sosfilt(sos, x)`. Works in float64. Allocates the result
// from `context.allocator`.
sosfilt :: (sos: Sos, x: [] $T) -> [] T {
    y := NewArray(x.count, T, initialized = false);
    state: [MAX_SOS_SECTIONS][2] float64;
    run_sosfilt(sos, x, y, *state);
    return y;
}

// Filters `x` forwards and then backwards through `b` over `a`, for zero phase and the squared magnitude response, as
// SciPy's `filtfilt(b, a, x, padtype, padlen)`: it extends `x` by `pad` samples at each end (3 max(a.count, b.count)
// when `pad` is negative, as SciPy's default), starts each pass from the steady state for the first sample (SciPy's
// `lfilter_zi`), and drops the extension. Fails when `x` isn't longer than `pad`. Works in float64. Allocates the
// result from `context.allocator`.
filtfilt :: (b: [] float64, a: [] float64, x: [] $T, padding := Dsp_Padding.ODD, pad := -1) -> [] T, error: string {
    n := max(a.count, b.count);
    edge := ifx pad < 0 then 3 * n else pad;
    if padding == .NONE edge = 0;
    if x.count <= edge return .[], tprint("dsp.filtfilt: the signal must be longer than the padding, % samples", edge);
    if a.count == 0 || a[0] == 0 return .[], "dsp.filtfilt: a[0] must be nonzero";
    zi := NewArray(max(n - 1, 1), float64);
    defer array_free(zi);
    if !lfilter_steady_state(b, a, zi) return .[], "dsp.filtfilt: the filter has a pole at z = 1";
    ext := extend(x, edge, padding);
    defer array_free(ext);
    state := NewArray(zi.count, float64);
    defer array_free(state);

    for zi state[it_index] = it * ext[0];
    run_lfilter(b, a, ext, ext, state);
    reverse(ext);
    for zi state[it_index] = it * ext[0];
    run_lfilter(b, a, ext, ext, state);
    reverse(ext);
    return to_result(T, ext, edge, x.count), "";
}

// Filters `x` forwards and then backwards through a cascade, as SciPy's `sosfiltfilt(sos, x, padtype, padlen)`: as
// [filtfilt], with a default `pad` of 3 (2 sections + 1), less the number of first-order sections.
filtfilt :: (sos: Sos, x: [] $T, padding := Dsp_Padding.ODD, pad := -1) -> [] T, error: string {
    if sos.count == 0 return .[], "dsp.filtfilt: the cascade has no sections";
    ntaps := 2 * sos.count + 1;
    zero_b2, zero_a2 := 0, 0;
    for sos {
        if it.b2 == 0 zero_b2 += 1;
        if it.a2 == 0 zero_a2 += 1;
    }
    ntaps -= min(zero_b2, zero_a2);
    edge := ifx pad < 0 then 3 * ntaps else pad;
    if padding == .NONE edge = 0;
    if x.count <= edge return .[], tprint("dsp.filtfilt: the signal must be longer than the padding, % samples", edge);

    // SciPy's sosfilt_zi.
    zi: [MAX_SOS_SECTIONS][2] float64;
    scale: float64 = 1.0;
    for sos {
        b := float64.[it.b0, it.b1, it.b2];
        a := float64.[1, it.a1, it.a2];
        z: [2] float64;
        if !lfilter_steady_state(b, a, z) return .[], "dsp.filtfilt: a section has a pole at z = 1";
        zi[it_index][0] = scale * z[0];
        zi[it_index][1] = scale * z[1];
        scale *= (it.b0 + it.b1 + it.b2) / (1 + it.a1 + it.a2);
    }
    ext := extend(x, edge, padding);
    defer array_free(ext);
    state: [MAX_SOS_SECTIONS][2] float64;
    for s: 0..sos.count - 1 for j : 0..1 state[s][j] = zi[s][j] * ext[0];
    run_sosfilt(sos, ext, ext, *state);
    reverse(ext);
    for s: 0..sos.count - 1 for j : 0..1 state[s][j] = zi[s][j] * ext[0];
    run_sosfilt(sos, ext, ext, *state);
    reverse(ext);
    return to_result(T, ext, edge, x.count), "";
}

#scope_file

// Transposed direct form II over a whole signal, as SciPy's lfilter, with `state` as its zi and zf.
run_lfilter :: (b: [] float64, a: [] float64, x: [] $T, y: [] $U, state: [] float64) {
    n := max(a.count, b.count);
    a0 := a[0];
    coefficient :: (p: [] float64, i: int, a0: float64) -> float64 {
        if i < p.count return p[i] / a0;
        return 0;
    }
    if n == 1 {
        g := coefficient(b, 0, a0);
        for x y[it_index] = cast(U) (g * it);
        return;
    }
    for x {
        v := cast(float64) it;
        out := coefficient(b, 0, a0) * v + state[0];
        for i: 1..n - 2 state[i - 1] = coefficient(b, i, a0) * v + state[i] - coefficient(a, i, a0) * out;
        state[n - 2] = coefficient(b, n - 1, a0) * v - coefficient(a, n - 1, a0) * out;
        y[it_index] = cast(U) out;
    }
}

run_sosfilt :: (sos: Sos, x: [] $T, y: [] $U, state: *[MAX_SOS_SECTIONS][2] float64) {
    for x {
        v := cast(float64) it;
        for c, s: sos {
            out := c.b0 * v + state.*[s][0];
            state.*[s][0] = (c.b1 * v + state.*[s][1]) - c.a1 * out;
            state.*[s][1] = c.b2 * v - c.a2 * out;
            v = out;
        }
        y[it_index] = cast(U) v;
    }
}

// SciPy's lfilter_zi: the state of a filter that has seen a constant 1 forever. False if a sums to zero.
lfilter_steady_state :: (b: [] float64, a: [] float64, zi: [] float64) -> bool {
    n := max(a.count, b.count);
    a0 := a[0];
    sum_a, sum_b: float64;
    for a sum_a += it / a0;
    for b sum_b += it / a0;
    if sum_a == 0 return false;
    y_inf := sum_b / sum_a;
    // zi[i] = sum over j > i of (b[j] - y_inf a[j]).
    acc: float64 = 0.0;
    i := n - 1;
    while i >= 1 {
        bj := ifx i < b.count then b[i] / a0 else 0.0;
        aj := ifx i < a.count then a[i] / a0 else 0.0;
        acc += bj - y_inf * aj;
        zi[i - 1] = acc;
        i -= 1;
    }
    return true;
}

// x in float64, with `edge` samples added at each end.
extend :: (x: [] $T, edge: int, padding: Dsp_Padding) -> [] float64 {
    n := x.count;
    ext := NewArray(n + 2 * edge, float64, initialized = false);
    for x ext[edge + it_index] = cast(float64) it;
    first, last := cast(float64) x[0], cast(float64) x[n - 1];
    for i: 1..edge {
        if padding == {
            case .ODD;
                ext[edge - i] = 2 * first - cast(float64) x[i];
                ext[edge + n - 1 + i] = 2 * last - cast(float64) x[n - 1 - i];
            case .EVEN;
                ext[edge - i] = cast(float64) x[i];
                ext[edge + n - 1 + i] = cast(float64) x[n - 1 - i];
            case;
                ext[edge - i] = first;
                ext[edge + n - 1 + i] = last;
        }
    }
    return ext;
}

reverse :: (x: [] float64) {
    i, j := 0, x.count - 1;
    while i < j {
        t := x[i];
        x[i] = x[j];
        x[j] = t;
        i += 1;
        j -= 1;
    }
}

to_result :: ($T: Type, ext: [] float64, edge: int, count: int) -> [] T {
    y := NewArray(count, T, initialized = false);
    for i: 0..count - 1 y[i] = cast(T) ext[edge + i];
    return y;
}
