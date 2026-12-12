// Filter design, all in float64: RBJ cookbook biquads, Butterworth, Chebyshev I and II and Bessel filters as
// second-order sections, the bilinear transform of an analog biquad, FIR filters by the window method with a Kaiser
// window, and frequency-response evaluation.
//
// Every design procedure here works in `#run`, so a fixed filter can be a constant:
//
// ```jai
// #import "Math";
// LOWPASS :: #run design_butterworth(4, cutoff = 1000, rate = 48000);
// #assert(LOWPASS.count == 2);
// assert(abs(magnitude_db(LOWPASS, 1000, 48000) + 3.0103) < 1.0e-4);
// ```
//
// The IIR designs follow SciPy's route (BSD-3): an analog prototype as zeros, poles and gain, a frequency transform,
// the bilinear transform with prewarping, then pairing into sections as `zpk2sos` does. Their sections match
// `scipy.signal.butter(..., output='sos', fs=rate)` and its siblings section by section.

#load "filter.jai";
#load "smooth.jai";

// The largest number of sections a [Sos] holds. An IIR design of order N has N sections for band filters and
// (N + 1) / 2 otherwise, so orders go up to 16 for band filters and 32 otherwise.
MAX_SOS_SECTIONS :: 16;

// The highest order the IIR designs accept: 16 for every kind, so that band filters fit in a [Sos].
MAX_IIR_ORDER :: 16;

// What a filter does. The RBJ designs take every kind; the IIR and FIR designs take the first four.
Dsp_Filter_Kind :: enum u8 {
    LOWPASS;
    HIGHPASS;
    BANDPASS; // Unity gain at the centre (RBJ), or across the passband
    BANDSTOP; // A notch, for RBJ
    ALLPASS;
    PEAKING; // A bell boosting or cutting by `gain_db` around the centre
    LOW_SHELF;
    HIGH_SHELF;
}

// One biquad section, normalized so that a0 is 1:
// H(z) = (b0 + b1 z^-1 + b2 z^-2) / (1 + a1 z^-1 + a2 z^-2). The zero value passes signal through unchanged.
Biquad_Coefficients :: struct {
    b0: float64 = 1;
    b1: float64;
    b2: float64;
    a1: float64;
    a2: float64;
}

// A cascade of second-order sections, by value: designs return one without allocating, and it can be a constant.
// The sections in use are `sections[0]` to `sections[count - 1]`; the gain is in the first. `for sos` visits them.
Sos :: struct {
    sections: [MAX_SOS_SECTIONS] Biquad_Coefficients;
    count: int;
}

// Visits the sections in use, in order, with `it` a copy of each and `it_index` its position.
for_expansion :: (sos: Sos, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "dsp.for_expansion: a Sos goes forward, by value";
    for i: 0..sos.count - 1 {
        it := sos.sections[i];
        it_index := i;
        #scope_bind(iterators)(it, it_index);
        #insert,scope(body_scope) body;
    }
}

// Appends a section. Returns false, adding nothing, when the [Sos] already holds [MAX_SOS_SECTIONS].
add_section :: (sos: *Sos, c: Biquad_Coefficients) -> bool {
    if sos.count >= MAX_SOS_SECTIONS return false;
    sos.sections[sos.count] = c;
    sos.count += 1;
    return true;
}

// Bessel filters' normalization, as SciPy's `norm` argument.
Bessel_Norm :: enum u8 {
    PHASE; // SciPy's and MATLAB's default: the poles scaled so their product is 1, putting the phase about midway at the cutoff
    DELAY; // A group delay at DC of 1 / (2 tan(pi cutoff / rate)) samples
    MAGNITUDE; // The gain is -3 dB at the cutoff
}

// RBJ cookbook biquads

// Designs one biquad from Robert Bristow-Johnson's Audio EQ Cookbook. `frequency` is the cutoff or centre in Hz and must
// lie strictly between 0 and `rate / 2`; `q` sets the width (see [rbj_q_from_bandwidth] and [rbj_q_from_slope]);
// `gain_db` is used by `.PEAKING`, `.LOW_SHELF` and `.HIGH_SHELF`. `.BANDPASS` has 0 dB gain at the centre.
// On bad arguments it returns a pass-through section and the reason.
//
// ```jai
// #import "Math";
// eq := design_rbj(.PEAKING, 1000, 48000, q = 2, gain_db = 6);
// assert(abs(magnitude_db(eq, 1000, 48000) - 6) < 1.0e-9);
// ```
design_rbj :: (kind: Dsp_Filter_Kind, frequency: float64, rate: float64, q: float64 = SQRTH, gain_db: float64 = 0.0) -> Biquad_Coefficients, error: string {
    if !(rate == rate && rate > 0) return .{}, "dsp.design_rbj: rate must be positive";
    if !(frequency == frequency && frequency > 0 && frequency < rate / 2) return .{}, "dsp.design_rbj: frequency must lie between 0 and rate / 2";
    if !(q == q && q > 0) return .{}, "dsp.design_rbj: q must be positive";
    if q > FLOAT64_MAX return .{}, "dsp.design_rbj: q must be finite"; // its filter would ring for ever

    w0 := TAU64 * frequency / rate;
    cw := cos(w0);
    alpha := sin(w0) / (2 * q);
    A := pow_f64(10, gain_db / 40);
    b0, b1, b2, a0, a1, a2: float64;
    if kind == {
        case .LOWPASS;
            b0 = (1 - cw) / 2;
            b1 = 1 - cw;
            b2 = (1 - cw) / 2;
            a0 = 1 + alpha;
            a1 = -2 * cw;
            a2 = 1 - alpha;
        case .HIGHPASS;
            b0 = (1 + cw) / 2;
            b1 = -(1 + cw);
            b2 = (1 + cw) / 2;
            a0 = 1 + alpha;
            a1 = -2 * cw;
            a2 = 1 - alpha;
        case .BANDPASS;
            b0 = alpha;
            b1 = 0;
            b2 = -alpha;
            a0 = 1 + alpha;
            a1 = -2 * cw;
            a2 = 1 - alpha;
        case .BANDSTOP;
            b0 = 1;
            b1 = -2 * cw;
            b2 = 1;
            a0 = 1 + alpha;
            a1 = -2 * cw;
            a2 = 1 - alpha;
        case .ALLPASS;
            b0 = 1 - alpha;
            b1 = -2 * cw;
            b2 = 1 + alpha;
            a0 = 1 + alpha;
            a1 = -2 * cw;
            a2 = 1 - alpha;
        case .PEAKING;
            b0 = 1 + alpha * A;
            b1 = -2 * cw;
            b2 = 1 - alpha * A;
            a0 = 1 + alpha / A;
            a1 = -2 * cw;
            a2 = 1 - alpha / A;
        case .LOW_SHELF;
            s := 2 * sqrt(A) * alpha;
            b0 = A * ((A + 1) - (A - 1) * cw + s);
            b1 = 2 * A * ((A - 1) - (A + 1) * cw);
            b2 = A * ((A + 1) - (A - 1) * cw - s);
            a0 = (A + 1) + (A - 1) * cw + s;
            a1 = -2 * ((A - 1) + (A + 1) * cw);
            a2 = (A + 1) + (A - 1) * cw - s;
        case .HIGH_SHELF;
            s := 2 * sqrt(A) * alpha;
            b0 = A * ((A + 1) + (A - 1) * cw + s);
            b1 = -2 * A * ((A - 1) + (A + 1) * cw);
            b2 = A * ((A + 1) + (A - 1) * cw - s);
            a0 = (A + 1) - (A - 1) * cw + s;
            a1 = 2 * ((A - 1) - (A + 1) * cw);
            a2 = (A + 1) - (A - 1) * cw - s;
    }
    return .{ b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0 }, "";
}

// The Q giving a bandwidth of `octaves` around `frequency`, by the cookbook's formula: between the -3 dB points of a
// `.BANDPASS` or `.BANDSTOP`, or the half-gain points of a `.PEAKING`. The cookbook's correction for the bilinear
// transform is an approximation: at 3 kHz and 48 kHz, 1 octave comes out as 0.998.
rbj_q_from_bandwidth :: (octaves: float64, frequency: float64, rate: float64) -> float64 {
    w0 := TAU64 * frequency / rate;
    return 1 / (2 * sinh_f64(LN2 / 2 * octaves * w0 / sin(w0)));
} @UseResult

// The Q of a `.LOW_SHELF` or `.HIGH_SHELF` with shelf slope `slope` (1 is the steepest without overshoot) and gain
// `gain_db`, by the cookbook's formula. The more gain, the less steep a shelf can be: NaN for a slope that isn't possible, which
// [design_rbj] refuses.
rbj_q_from_slope :: (slope: float64, gain_db: float64) -> float64 {
    A := pow_f64(10, gain_db / 40);
    under_root := (A + 1 / A) * (1 / slope - 1) + 2;
    if under_root <= 0 return FLOAT64_NAN; // the official compiler's sqrt gives 0 for a negative number, and so an infinite Q
    return 1 / exact_sqrt(under_root);
} @UseResult

// Maps an analog biquad H(s) = (b[0] s^2 + b[1] s + b[2]) / (a[0] s^2 + a[1] s + a[2]), with s in rad/s, to a digital
// one by the bilinear transform. With `prewarp` in Hz (0 for none), the digital response at `prewarp` equals the
// analog one there. This is how ITU-R BS.1770's K-weighting is built at any rate: see the README.
bilinear_biquad :: (b: [3] float64, a: [3] float64, rate: float64, prewarp: float64 = 0.0) -> Biquad_Coefficients {
    c := 2 * rate;
    if prewarp > 0 c = TAU64 * prewarp / tan(PI64 * prewarp / rate);
    c2 := c * c;
    nb0 := b[0] * c2 + b[1] * c + b[2];
    nb1 := 2 * (b[2] - b[0] * c2);
    nb2 := b[0] * c2 - b[1] * c + b[2];
    na0 := a[0] * c2 + a[1] * c + a[2];
    na1 := 2 * (a[2] - a[0] * c2);
    na2 := a[0] * c2 - a[1] * c + a[2];
    return .{ nb0 / na0, nb1 / na0, nb2 / na0, na1 / na0, na2 / na0 };
} @UseResult

// IIR designs: Butterworth, Chebyshev I and II, Bessel

// Designs a digital Butterworth filter of `order` (1 to [MAX_IIR_ORDER]) as sections, as SciPy's
// `butter(order, cutoff, btype, output='sos', fs=rate)`. For `.BANDPASS` and `.BANDSTOP`, `cutoff` is the lower edge
// and `upper` the upper one, and the filter has 2 * order poles. Edges must lie strictly between 0 and `rate / 2`.
// On bad arguments it returns an empty [Sos] and the reason.
//
// ```jai
// #import "Math";
// sos, error := design_butterworth(3, cutoff = 300, rate = 8000, .HIGHPASS);
// assert(!error && sos.count == 2);
// assert(abs(magnitude_db(sos, 300, 8000) + 3.0103) < 1.0e-4);
// ```
design_butterworth :: (order: int, cutoff: float64, rate: float64, kind := Dsp_Filter_Kind.LOWPASS, upper: float64 = 0.0) -> Sos, error: string {
    error := check_iir("design_butterworth", order, cutoff, rate, kind, upper);
    if error return .{}, error;
    zpk: Zpk;
    zpk.k = 1;
    for 0..order - 1 {
        m := cast(float64) (-order + 1 + 2 * it);
        add_pole(*zpk, neg(cexp_i(PI64 * m / (2 * order))));
    }
    return digital_sos(zpk, cutoff, rate, kind, upper), "";
}

// Designs a digital Chebyshev type I filter: equiripple in the passband, with `ripple_db` of ripple, as SciPy's
// `cheby1(order, ripple_db, cutoff, btype, output='sos', fs=rate)`. The gain at `cutoff` is `-ripple_db`. Arguments
// are as for [design_butterworth].
design_chebyshev1 :: (order: int, ripple_db: float64, cutoff: float64, rate: float64, kind := Dsp_Filter_Kind.LOWPASS, upper: float64 = 0.0) -> Sos, error: string {
    error := check_iir("design_chebyshev1", order, cutoff, rate, kind, upper);
    if error return .{}, error;
    if !(ripple_db == ripple_db && ripple_db > 0) return .{}, "dsp.design_chebyshev1: ripple_db must be positive";
    zpk: Zpk;
    eps := sqrt(pow_f64(10, 0.1 * ripple_db) - 1);
    mu := asinh_f64(1 / eps) / order;
    for 0..order - 1 {
        theta := PI64 * cast(float64) (-order + 1 + 2 * it) / (2 * order);
        add_pole(*zpk, neg(csinh(.{ mu, theta })));
    }
    prod := Zc.{ 1, 0 };
    for 0..zpk.pole_count - 1 prod = mul(prod, neg(zpk.poles[it]));
    zpk.k = prod.re;
    if order % 2 == 0 zpk.k /= sqrt(1 + eps * eps);
    return digital_sos(zpk, cutoff, rate, kind, upper), "";
}

// Designs a digital Chebyshev type II filter: equiripple in the stopband, at least `attenuation_db` down there, as
// SciPy's `cheby2(order, attenuation_db, cutoff, btype, output='sos', fs=rate)`. `cutoff` is where the stopband starts:
// the gain there is `-attenuation_db`. Arguments are as for [design_butterworth].
design_chebyshev2 :: (order: int, attenuation_db: float64, cutoff: float64, rate: float64, kind := Dsp_Filter_Kind.LOWPASS, upper: float64 = 0.0) -> Sos, error: string {
    error := check_iir("design_chebyshev2", order, cutoff, rate, kind, upper);
    if error return .{}, error;
    if !(attenuation_db == attenuation_db && attenuation_db > 0) return .{}, "dsp.design_chebyshev2: attenuation_db must be positive";
    zpk: Zpk;
    de := 1 / sqrt(pow_f64(10, 0.1 * attenuation_db) - 1);
    mu := asinh_f64(1 / de) / order;
    for 0..order - 1 {
        m := -order + 1 + 2 * it;
        if order % 2 == 1 && m == 0 continue;
        add_zero(*zpk, .{ 0, 1 / sin(cast(float64) m * PI64 / (2 * order)) });
    }
    for 0..order - 1 {
        theta := PI64 * cast(float64) (-order + 1 + 2 * it) / (2 * order);
        add_pole(*zpk, neg(div(.{ 1, 0 }, csinh(.{ mu, theta }))));
    }
    pp := Zc.{ 1, 0 };
    for 0..zpk.pole_count - 1 pp = mul(pp, neg(zpk.poles[it]));
    pz := Zc.{ 1, 0 };
    for 0..zpk.zero_count - 1 pz = mul(pz, neg(zpk.zeros[it]));
    zpk.k = div(pp, pz).re;
    return digital_sos(zpk, cutoff, rate, kind, upper), "";
}

// Designs a digital Bessel filter: maximally flat group delay, as SciPy's
// `bessel(order, cutoff, btype, output='sos', norm=..., fs=rate)`. See [Bessel_Norm] for what `cutoff` means;
// `.MAGNITUDE` puts -3 dB there. Arguments are as for [design_butterworth].
design_bessel :: (order: int, cutoff: float64, rate: float64, kind := Dsp_Filter_Kind.LOWPASS, upper: float64 = 0.0, norm := Bessel_Norm.PHASE) -> Sos, error: string {
    error := check_iir("design_bessel", order, cutoff, rate, kind, upper);
    if error return .{}, error;
    zpk, ok := bessel_prototype(order, norm);
    if !ok return .{}, "dsp.design_bessel: the Bessel polynomial's roots didn't converge";
    return digital_sos(zpk, cutoff, rate, kind, upper), "";
}

// FIR design by the window method

// The Kaiser window's beta for a stopband attenuation of `attenuation_db` (positive), by Kaiser's formula, as SciPy's
// `kaiser_beta`.
kaiser_beta :: (attenuation_db: float64) -> float64 {
    a := attenuation_db;
    if a > 50 return 0.1102 * (a - 8.7);
    if a > 21 return 0.5842 * pow_f64(a - 21, 0.4) + 0.07886 * (a - 21);
    return 0;
} @UseResult

// The stopband attenuation in dB that a Kaiser-window FIR of `taps` taps reaches with a transition band
// `transition` Hz wide, by Kaiser's formula, as SciPy's `kaiser_atten`.
kaiser_attenuation :: (taps: int, transition: float64, rate: float64) -> float64 {
    return 2.285 * cast(float64) (taps - 1) * PI64 * (transition / (rate / 2)) + 7.95;
} @UseResult

// The taps and beta a Kaiser-window FIR needs for `attenuation_db` (at least 8) of stopband attenuation with a
// transition band `transition` Hz wide, as SciPy's `kaiserord`. A highpass or bandstop needs an odd count: add one if
// it's even. Returns 0 taps when `attenuation_db` is under 8 or `transition` isn't positive.
//
// ```jai
// #import "Math";
// taps, beta := kaiser_order(60, transition = 1000, rate = 48000);
// assert(taps == 176 && abs(beta - 5.65326) < 1.0e-5);
// ```
kaiser_order :: (attenuation_db: float64, transition: float64, rate: float64) -> taps: int, beta: float64 {
    a := abs(attenuation_db);
    if a < 8 || !(transition == transition && transition > 0) || !(rate == rate && rate > 0) return 0, 0;
    n := (a - 7.95) / 2.285 / (PI64 * (transition / (rate / 2))) + 1;
    taps := cast(int) n;
    if cast(float64) taps < n taps += 1;
    return taps, kaiser_beta(a);
}

// Designs a linear-phase FIR of `taps` taps with a Kaiser window of `beta`, as SciPy's
// `firwin(taps, cutoff, window=('kaiser', beta), pass_zero=kind, fs=rate)`, scaled to unity gain at the centre of the
// first passband. For `.BANDPASS` and `.BANDSTOP`, `cutoff` is the lower edge and `upper` the upper one. A `.HIGHPASS`
// or `.BANDSTOP` needs an odd `taps`. Allocates the taps from `context.allocator`; on bad arguments it returns an empty
// slice and the reason. See [kaiser_order] to choose `taps` and `beta`.
//
// ```jai
// #import "Math";
// h := fir_kaiser(31, cutoff = 4000, rate = 16000, beta = 5);
// defer array_free(h);
// assert(h.count == 31 && abs(h[0] - h[30]) < 1.0e-15);
// ```
fir_kaiser :: (taps: int, cutoff: float64, rate: float64, beta: float64, kind := Dsp_Filter_Kind.LOWPASS, upper: float64 = 0.0) -> [] float64, error: string {
    if taps < 1 return .[], "dsp.fir_kaiser: taps must be at least 1";
    window := NewArray(taps, float64, false);
    for 0..taps - 1 window[it] = kaiser_value(it, taps, beta);
    h, error := fir_windowed(window, cutoff, rate, kind, upper);
    if error array_free(window);
    return h, error;
}

// Designs a linear-phase FIR by the window method, with one tap per element of `window` (any window, such as one from
// this library's `window_*` procedures), as SciPy's `firwin` with that window. Writes the taps over `window` and
// returns it, so it allocates nothing; on bad arguments it leaves `window` alone and returns an empty slice and the
// reason. Arguments are as for [fir_kaiser].
fir_windowed :: (window: [] float64, cutoff: float64, rate: float64, kind := Dsp_Filter_Kind.LOWPASS, upper: float64 = 0.0) -> [] float64, error: string {
    taps := window.count;
    if taps < 1 return .[], "dsp.fir_windowed: the window is empty";
    nyquist := rate / 2;
    lo := cutoff / nyquist;
    hi := upper / nyquist;
    band := kind == .BANDPASS || kind == .BANDSTOP;
    if !(rate == rate && rate > 0) return .[], "dsp.fir_windowed: rate must be positive";
    if kind != .LOWPASS && kind != .HIGHPASS && !band return .[], "dsp.fir_windowed: kind must be LOWPASS, HIGHPASS, BANDPASS or BANDSTOP";
    if !(lo == lo && lo > 0 && lo < 1) return .[], "dsp.fir_windowed: cutoff must lie between 0 and rate / 2";
    if band && !(hi == hi && hi > lo && hi < 1) return .[], "dsp.fir_windowed: upper must lie between cutoff and rate / 2";
    pass_nyquist := kind == .HIGHPASS || kind == .BANDSTOP;
    if pass_nyquist && taps % 2 == 0 return .[], "dsp.fir_windowed: a highpass or bandstop FIR needs an odd number of taps";

    // The bands, as SciPy builds them: pairs of edges, as fractions of Nyquist.
    edges: [4] float64;
    n := 0;
    if kind == {
        case .LOWPASS;
            edges[0] = 0;
            edges[1] = lo;
            n = 2;
        case .HIGHPASS;
            edges[0] = lo;
            edges[1] = 1;
            n = 2;
        case .BANDPASS;
            edges[0] = lo;
            edges[1] = hi;
            n = 2;
        case .BANDSTOP;
            edges[0] = 0;
            edges[1] = lo;
            edges[2] = hi;
            edges[3] = 1;
            n = 4;
    }
    alpha := 0.5 * cast(float64) (taps - 1);
    for i: 0..taps - 1 {
        m := cast(float64) i - alpha;
        h: float64 = 0.0;
        j := 0;
        while j < n {
            left, right := edges[j], edges[j + 1];
            h += right * design_sinc(right * m);
            h -= left * design_sinc(left * m);
            j += 2;
        }
        window[i] *= h;
    }
    scale_frequency: float64 = 0.0;
    if edges[0] == 0 scale_frequency = 0;
    else if edges[1] == 1 scale_frequency = 1;
    else scale_frequency = 0.5 * (edges[0] + edges[1]);
    s: float64 = 0.0;
    for i: 0..taps - 1 s += window[i] * cos(PI64 * (cast(float64) i - alpha) * scale_frequency);
    for i: 0..taps - 1 window[i] /= s;
    return window, "";
}

// Frequency response

// The gain (as a ratio) and phase (radians) of a section at `frequency` Hz.
response_at :: (c: Biquad_Coefficients, frequency: float64, rate: float64) -> gain: float64, phase: float64 {
    h := biquad_response(c, TAU64 * frequency / rate);
    return cabs(h), atan2_f64(h.im, h.re);
}

// The gain (as a ratio) and phase (radians, in -pi..pi) of a cascade at `frequency` Hz.
response_at :: (sos: Sos, frequency: float64, rate: float64) -> gain: float64, phase: float64 {
    h := Zc.{ 1, 0 };
    w := TAU64 * frequency / rate;
    for sos h = mul(h, biquad_response(it, w));
    return cabs(h), atan2_f64(h.im, h.re);
}

// The gain (as a ratio) and phase (radians) at `frequency` Hz of the filter with numerator `b` and denominator `a`,
// as polynomials in z^-1 (an FIR has `a = .[1]`).
response_at :: (b: [] float64, a: [] float64, frequency: float64, rate: float64) -> gain: float64, phase: float64 {
    w := TAU64 * frequency / rate;
    h := div(polynomial_response(b, w), polynomial_response(a, w));
    return cabs(h), atan2_f64(h.im, h.re);
}

// The gain in dB at `frequency` Hz of a section, a cascade, or `b` over `a`: anything [response_at] takes.
magnitude_db :: (filter: $F, frequency: float64, rate: float64) -> float64 {
    g := response_at(filter, frequency, rate);
    return 20 * log10_f64(g);
} @UseResult

magnitude_db :: (b: [] float64, a: [] float64, frequency: float64, rate: float64) -> float64 {
    g := response_at(b, a, frequency, rate);
    return 20 * log10_f64(g);
} @UseResult

// A frequency response on a grid, from [freqz]. Free it with [free_frequency_response].
Frequency_Response :: struct {
    frequencies: [] float64; // Hz
    gain: [] float64; // As a ratio
    phase: [] float64; // Radians, in -pi..pi
}

// Evaluates a cascade's response at `points` frequencies from 0 up to but not including `rate / 2`, as SciPy's
// `sosfreqz(sos, worN=points, fs=rate)`. Allocates from `context.allocator`.
freqz :: (sos: Sos, points: int, rate: float64) -> Frequency_Response {
    r := make_frequency_response(points, rate);
    for i: 0..points - 1 r.gain[i], r.phase[i] = response_at(sos, r.frequencies[i], rate);
    return r;
}

// Evaluates the response of `b` over `a` at `points` frequencies from 0 up to but not including `rate / 2`, as
// SciPy's `freqz(b, a, worN=points, fs=rate)`. Allocates from `context.allocator`.
freqz :: (b: [] float64, a: [] float64, points: int, rate: float64) -> Frequency_Response {
    r := make_frequency_response(points, rate);
    for i: 0..points - 1 r.gain[i], r.phase[i] = response_at(b, a, r.frequencies[i], rate);
    return r;
}

// Frees what [freqz] allocated, and zeroes it. Safe twice.
free_frequency_response :: (r: *Frequency_Response) {
    array_free(r.frequencies);
    array_free(r.gain);
    array_free(r.phase);
    r.* = .{};
}

// The radius of a section's poles: the largest of their magnitudes. Under 1 means stable.
pole_radius :: (c: Biquad_Coefficients) -> float64 {
    // Roots of z^2 + a1 z + a2.
    d := c.a1 * c.a1 - 4 * c.a2;
    if d < 0 return sqrt(c.a2);
    r := sqrt(d);
    return max(abs((-c.a1 + r) / 2), abs((-c.a1 - r) / 2));
} @UseResult

// The largest pole radius of any section of a cascade. Under 1 means stable.
pole_radius :: (sos: Sos) -> float64 {
    r: float64 = 0.0;
    for sos r = max(r, pole_radius(it));
    return r;
} @UseResult

#scope_file


LN2 :: 0.69314718055994530942;

sinh_f64 :: (x: float64) -> float64 {
    e := exp(x);
    return (e - 1 / e) / 2;
}

cosh_f64 :: (x: float64) -> float64 {
    e := exp(x);
    return (e + 1 / e) / 2;
}

asinh_f64 :: (x: float64) -> float64 {
    if x < 0 return -asinh_f64(-x);
    return log(x + sqrt(x * x + 1));
}

log10_f64 :: (x: float64) -> float64 {
    return log(x) / log(cast(float64) 10);
}

design_sinc :: (x: float64) -> float64 {
    if x == 0 return 1;
    y := PI64 * x;
    return sin(y) / y;
}

kaiser_value :: (n: int, taps: int, beta: float64) -> float64 {
    if taps == 1 return 1;
    r := 2 * cast(float64) n / (taps - 1) - 1;
    return bessel_i0(beta * sqrt(max(cast(float64) 0, 1 - r * r))) / bessel_i0(beta);
}

// Complex arithmetic for design, private until the library's Complex type is used here.
Zc :: Complex64;

add :: (a: Zc, b: Zc) -> Zc {
    return .{ a.re + b.re, a.im + b.im };
}

sub :: (a: Zc, b: Zc) -> Zc {
    return .{ a.re - b.re, a.im - b.im };
}

mul :: (a: Zc, b: Zc) -> Zc {
    return .{ a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re };
}

scale :: (a: Zc, s: float64) -> Zc {
    return .{ a.re * s, a.im * s };
}

neg :: (a: Zc) -> Zc {
    return .{ -a.re, -a.im };
}

conj :: (a: Zc) -> Zc {
    return .{ a.re, -a.im };
}

cabs :: (a: Zc) -> float64 {
    x, y := abs(a.re), abs(a.im);
    if x < y {
        t := x;
        x = y;
        y = t;
    }
    if x == 0 return 0;
    r := y / x;
    return x * sqrt(1 + r * r);
}

div :: (a: Zc, b: Zc) -> Zc {
    // Smith's algorithm, as NumPy divides.
    if abs(b.re) >= abs(b.im) {
        if b.re == 0 && b.im == 0 return .{ a.re / b.re, a.im / b.re };
        r := b.im / b.re;
        d := b.re + b.im * r;
        return .{ (a.re + a.im * r) / d, (a.im - a.re * r) / d };
    } else {
        r := b.re / b.im;
        d := b.re * r + b.im;
        return .{ (a.re * r + a.im) / d, (a.im * r - a.re) / d };
    }
}

cexp_i :: (theta: float64) -> Zc {
    return .{ cos(theta), sin(theta) };
}

csinh :: (z: Zc) -> Zc {
    return .{ sinh_f64(z.re) * cos(z.im), cosh_f64(z.re) * sin(z.im) };
}

csqrt :: (z: Zc) -> Zc {
    // The principal root, with the sign of a zero imaginary part kept, as C99 and NumPy do.
    if z.re == 0 && z.im == 0 return .{ 0, z.im };
    t := sqrt((abs(z.re) + cabs(z)) / 2);
    if z.re >= 0 return .{ t, z.im / (2 * t) };
    im := t;
    if z.im < 0 || (z.im == 0 && signbit(z.im)) im = -t;
    return .{ abs(z.im) / (2 * t), im };
}

// The nearest float64 to the square root. Math's is that on Jacket, and works wherever Jacket runs code: compiled, in `#run` and with -interp. On the official
// compiler Math's misses it by one unit for some numbers (2 and 0.5 among them, round 11), so this takes the processor's, but not in `#run`, where nobody has tried it.
// So use it only for a result that needn't be the same in `#run` and at run time.
exact_sqrt :: (x: float64) -> float64 {
    #if #exists(BUILD_OS) {
        return sqrt(x);
    } else {
        root :: (x: float64) -> float64 #intrinsic "llvm.sqrt.f64";
        if #compile_time return sqrt(x);
        return root(x);
    }
}

// By the bits, through a pointer: on the official compiler `cast,force(u64) x` converts the value.
signbit :: (x: float64) -> bool {
    y := x;
    return ((cast(*u64) *y).* >> 63) != 0;
}

is_real :: (z: Zc) -> bool {
    return z.im == 0;
}

MAX_ROOTS :: 2 * MAX_IIR_ORDER + 2;

Zpk :: struct {
    zeros: [MAX_ROOTS] Zc;
    zero_count: int;
    poles: [MAX_ROOTS] Zc;
    pole_count: int;
    k: float64;
}

add_zero :: (zpk: *Zpk, z: Zc) {
    zpk.zeros[zpk.zero_count] = z;
    zpk.zero_count += 1;
}

add_pole :: (zpk: *Zpk, p: Zc) {
    zpk.poles[zpk.pole_count] = p;
    zpk.pole_count += 1;
}

// The messages are made at compile time, so that a design can fail on an audio thread without touching temporary
// storage: automation can reach Nyquist.
check_iir :: ($name: string, order: int, cutoff: float64, rate: float64, kind: Dsp_Filter_Kind, upper: float64) -> string {
    if order < 1 || order > MAX_IIR_ORDER return #run sprint("dsp.%: order must be from 1 to %", name, MAX_IIR_ORDER);
    if !(rate == rate && rate > 0) return #run sprint("dsp.%: rate must be positive", name);
    if kind != .LOWPASS && kind != .HIGHPASS && kind != .BANDPASS && kind != .BANDSTOP
        return #run sprint("dsp.%: kind must be LOWPASS, HIGHPASS, BANDPASS or BANDSTOP", name);
    if !(cutoff == cutoff && cutoff > 0 && cutoff < rate / 2) return #run sprint("dsp.%: cutoff must lie between 0 and rate / 2", name);
    if (kind == .BANDPASS || kind == .BANDSTOP) && !(upper == upper && upper > cutoff && upper < rate / 2)
        return #run sprint("dsp.%: upper must lie between cutoff and rate / 2", name);
    return "";
}

// Frequency transform, bilinear transform and pairing, as SciPy's iirfilter with fs given and output='sos'.
digital_sos :: (prototype: Zpk, cutoff: float64, rate: float64, kind: Dsp_Filter_Kind, upper: float64) -> Sos {
    FS :: 2.0;
    warp :: (f: float64, rate: float64) -> float64 {
        wn := f / (rate / 2);
        return 2 * FS * tan(PI64 * wn / FS);
    }
    a := prototype;
    t: Zpk;
    degree := a.pole_count - a.zero_count;
    if kind == {
        case .LOWPASS;
            wo := warp(cutoff, rate);
            for 0..a.zero_count - 1 add_zero(*t, scale(a.zeros[it], wo));
            for 0..a.pole_count - 1 add_pole(*t, scale(a.poles[it], wo));
            t.k = a.k * pow_f64(wo, cast(float64) degree);
        case .HIGHPASS;
            wo := warp(cutoff, rate);
            for 0..a.zero_count - 1 add_zero(*t, div(.{ wo, 0 }, a.zeros[it]));
            for 0..a.pole_count - 1 add_pole(*t, div(.{ wo, 0 }, a.poles[it]));
            for 1..degree add_zero(*t, .{ 0, 0 });
            t.k = a.k * real_ratio_of_products(a);
        case .BANDPASS;
            w1, w2 := warp(cutoff, rate), warp(upper, rate);
            bw := w2 - w1;
            wo := sqrt(w1 * w2);
            for 0..a.zero_count - 1 {
                z := scale(a.zeros[it], bw / 2);
                add_zero(*t, add(z, csqrt(sub(mul(z, z), .{ wo * wo, 0 }))));
            }
            for 0..a.zero_count - 1 {
                z := scale(a.zeros[it], bw / 2);
                add_zero(*t, sub(z, csqrt(sub(mul(z, z), .{ wo * wo, 0 }))));
            }
            for 0..a.pole_count - 1 {
                p := scale(a.poles[it], bw / 2);
                add_pole(*t, add(p, csqrt(sub(mul(p, p), .{ wo * wo, 0 }))));
            }
            for 0..a.pole_count - 1 {
                p := scale(a.poles[it], bw / 2);
                add_pole(*t, sub(p, csqrt(sub(mul(p, p), .{ wo * wo, 0 }))));
            }
            for 1..degree add_zero(*t, .{ 0, 0 });
            t.k = a.k * pow_f64(bw, cast(float64) degree);
        case .BANDSTOP;
            w1, w2 := warp(cutoff, rate), warp(upper, rate);
            bw := w2 - w1;
            wo := sqrt(w1 * w2);
            for 0..a.zero_count - 1 {
                z := div(.{ bw / 2, 0 }, a.zeros[it]);
                add_zero(*t, add(z, csqrt(sub(mul(z, z), .{ wo * wo, 0 }))));
            }
            for 0..a.zero_count - 1 {
                z := div(.{ bw / 2, 0 }, a.zeros[it]);
                add_zero(*t, sub(z, csqrt(sub(mul(z, z), .{ wo * wo, 0 }))));
            }
            for 0..a.pole_count - 1 {
                p := div(.{ bw / 2, 0 }, a.poles[it]);
                add_pole(*t, add(p, csqrt(sub(mul(p, p), .{ wo * wo, 0 }))));
            }
            for 0..a.pole_count - 1 {
                p := div(.{ bw / 2, 0 }, a.poles[it]);
                add_pole(*t, sub(p, csqrt(sub(mul(p, p), .{ wo * wo, 0 }))));
            }
            for 1..degree add_zero(*t, .{ 0, wo });
            for 1..degree add_zero(*t, .{ 0, -wo });
            t.k = a.k * real_ratio_of_products(a);
        case;
            assert(false);
    }

    // Bilinear transform, fs = 2.
    d: Zpk;
    fs2 := 2 * FS;
    for 0..t.zero_count - 1 add_zero(*d, div(add(.{ fs2, 0 }, t.zeros[it]), sub(.{ fs2, 0 }, t.zeros[it])));
    for 0..t.pole_count - 1 add_pole(*d, div(add(.{ fs2, 0 }, t.poles[it]), sub(.{ fs2, 0 }, t.poles[it])));
    for 1..t.pole_count - t.zero_count add_zero(*d, .{ -1, 0 });
    pz := Zc.{ 1, 0 };
    for 0..t.zero_count - 1 pz = mul(pz, sub(.{ fs2, 0 }, t.zeros[it]));
    pp := Zc.{ 1, 0 };
    for 0..t.pole_count - 1 pp = mul(pp, sub(.{ fs2, 0 }, t.poles[it]));
    d.k = t.k * div(pz, pp).re;
    return zpk_to_sos(d);
}

// prod(-z) / prod(-p), real part.
real_ratio_of_products :: (a: Zpk) -> float64 {
    pz := Zc.{ 1, 0 };
    for 0..a.zero_count - 1 pz = mul(pz, neg(a.zeros[it]));
    pp := Zc.{ 1, 0 };
    for 0..a.pole_count - 1 pp = mul(pp, neg(a.poles[it]));
    return div(pz, pp).re;
}

// A list of roots, with SciPy's helpers for pairing them.
Roots :: struct {
    r: [MAX_ROOTS] Zc;
    count: int;
}

append :: (list: *Roots, z: Zc) {
    list.r[list.count] = z;
    list.count += 1;
}

remove_at :: (list: *Roots, i: int) -> Zc {
    z := list.r[i];
    for j: i..list.count - 2 list.r[j] = list.r[j + 1];
    list.count -= 1;
    return z;
}

real_count :: (list: Roots) -> int {
    n := 0;
    for 0..list.count - 1 if is_real(list.r[it]) n += 1;
    return n;
}

// SciPy's _cplxreal: one of each conjugate pair (with positive imaginary part), sorted by real part and then imaginary
// magnitude, followed by the real roots in order. Appends them to `out`.
split_complex_real :: (roots: [] Zc, out: *Roots) {
    TOL :: 100 * 2.220446049250313e-16;
    z: [MAX_ROOTS] Zc;
    n := roots.count;
    memcpy(z.data, roots.data, n * size_of(Zc));
    // Stable insertion sort by (real, |imag|), as np.lexsort.
    for i: 1..n - 1 {
        v := z[i];
        j := i - 1;
        while j >= 0 && (z[j].re > v.re || (z[j].re == v.re && abs(z[j].im) > abs(v.im))) {
            z[j + 1] = z[j];
            j -= 1;
        }
        z[j + 1] = v;
    }
    reals: Roots;
    zp: Roots;
    zn: Roots;
    for 0..n - 1 {
        if abs(z[it].im) <= TOL * cabs(z[it]) append(*reals, .{ z[it].re, 0 });
        else if z[it].im > 0 append(*zp, z[it]);
        else append(*zn, z[it]);
    }
    assert(zp.count == zn.count, "dsp: a complex root has no conjugate");
    // Within runs of equal real part, sort each side by |imag|.
    start := 0;
    while start < zp.count {
        stop := start + 1;
        while stop < zp.count && zp.r[stop].re - zp.r[stop - 1].re <= TOL * cabs(zp.r[stop - 1]) stop += 1;
        if stop - start > 1 {
            sort_by_imag_magnitude(*zp, start, stop);
            sort_by_imag_magnitude(*zn, start, stop);
        }
        start = stop;
    }
    for 0..zp.count - 1 append(out, scale(add(zp.r[it], conj(zn.r[it])), 0.5));
    for 0..reals.count - 1 append(out, reals.r[it]);
}

sort_by_imag_magnitude :: (list: *Roots, start: int, stop: int) {
    for i: start + 1..stop - 1 {
        v := list.r[i];
        j := i - 1;
        while j >= start && abs(list.r[j].im) > abs(v.im) {
            list.r[j + 1] = list.r[j];
            j -= 1;
        }
        list.r[j + 1] = v;
    }
}

// The index of the root nearest `to`: of any, of the real ones, or of the complex ones. -1 if there's none.
Which :: enum u8 {
    ANY;
    REAL;
    COMPLEX;
}

nearest :: (list: Roots, to: Zc, which: Which) -> int {
    best := -1;
    best_distance: float64 = 0.0;
    for 0..list.count - 1 {
        z := list.r[it];
        if which == .REAL && !is_real(z) continue;
        if which == .COMPLEX && is_real(z) continue;
        d := cabs(sub(z, to));
        if best < 0 || d < best_distance {
            best = it;
            best_distance = d;
        }
    }
    return best;
}

// The pole closest to the unit circle, among all or among the real ones.
worst :: (list: Roots, real_only := false) -> int {
    best := -1;
    best_distance: float64 = 0.0;
    for 0..list.count - 1 {
        if real_only && !is_real(list.r[it]) continue;
        d := abs(1 - cabs(list.r[it]));
        if best < 0 || d < best_distance {
            best = it;
            best_distance = d;
        }
    }
    return best;
}

// A section from up to two zeros and two poles, with unit gain.
section :: (z1: Zc, z2: Zc, p1: Zc, p2: Zc) -> Biquad_Coefficients {
    b1 := add(z1, z2);
    b2 := mul(z1, z2);
    a1 := add(p1, p2);
    a2 := mul(p1, p2);
    return .{ 1, -b1.re, b2.re, -a1.re, a2.re };
}

// SciPy's zpk2sos with pairing='nearest', for a digital filter.
zpk_to_sos :: (d: Zpk) -> Sos {
    sos: Sos;
    zeros := d.zeros;
    poles := d.poles;
    nz, np := d.zero_count, d.pole_count;
    if nz == 0 && np == 0 {
        sos.count = 1;
        sos.sections[0] = .{ d.k, 0, 0, 0, 0 };
        return sos;
    }
    while np < nz {
        poles[np] = .{ 0, 0 };
        np += 1;
    }
    while nz < np {
        zeros[nz] = .{ 0, 0 };
        nz += 1;
    }
    n_sections := (max(np, nz) + 1) / 2;
    if np % 2 == 1 {
        poles[np] = .{ 0, 0 };
        np += 1;
        zeros[nz] = .{ 0, 0 };
        nz += 1;
    }
    z: Roots;
    p: Roots;
    split_complex_real(array_view(zeros, 0, nz), *z);
    split_complex_real(array_view(poles, 0, np), *p);

    ZERO :: Zc.{ 0, 0 };
    si := n_sections - 1;
    while si >= 0 {
        defer si -= 1;
        p1 := remove_at(*p, worst(p));
        if is_real(p1) && real_count(p) == 0 {
            // The last real pole, paired with the nearest real zero.
            z1 := remove_at(*z, nearest(z, p1, .REAL));
            sos.sections[si] = section(z1, ZERO, p1, ZERO);
        } else if p.count + 1 == z.count && !is_real(p1) && real_count(p) == 1 && real_count(z) == 1 {
            // One real pole and one real zero left: this complex pole must take a complex zero.
            z1 := remove_at(*z, nearest(z, p1, .COMPLEX));
            sos.sections[si] = section(z1, conj(z1), p1, conj(p1));
        } else {
            p2: Zc;
            if is_real(p1) p2 = remove_at(*p, worst(p, real_only = true));
            else p2 = conj(p1);
            if z.count > 0 {
                z1 := remove_at(*z, nearest(z, p1, .ANY));
                if !is_real(z1) {
                    sos.sections[si] = section(z1, conj(z1), p1, p2);
                } else if z.count > 0 {
                    z2 := remove_at(*z, nearest(z, p1, .REAL));
                    sos.sections[si] = section(z1, z2, p1, p2);
                } else {
                    s := section(z1, ZERO, p1, p2);
                    sos.sections[si] = .{ 0, 1, -z1.re, s.a1, s.a2 };
                }
            } else {
                s := section(ZERO, ZERO, p1, p2);
                sos.sections[si] = .{ 0, 0, 1, s.a1, s.a2 };
            }
        }
    }
    sos.count = n_sections;
    sos.sections[0].b0 *= d.k;
    sos.sections[0].b1 *= d.k;
    sos.sections[0].b2 *= d.k;
    return sos;
}

// The analog Bessel prototype, as SciPy's besselap: the roots of the Bessel polynomial found by Aberth's method from
// Campos and Calderon's estimates, polished by Newton's method, inverted and normalized.
bessel_prototype :: (n: int, norm: Bessel_Norm) -> Zpk, ok: bool {
    zpk: Zpk;
    x: [MAX_IIR_ORDER] Zc;
    if n == 1 {
        x[0] = .{ -1, 0 };
    } else {
        nf := cast(float64) n;
        s := 2 * nf * nf - 3 * nf * nf * nf * nf + nf * nf * nf * nf * nf;
        b3 := (16 - 8 * nf) / s;
        b2 := (-24 - 12 * nf + 12 * nf * nf) / s;
        b1 := (8 + 24 * nf - 12 * nf * nf - 2 * nf * nf * nf) / s;
        b0 := (-6 * nf + 5 * nf * nf * nf - nf * nf * nf * nf) / s;
        r := 2 * nf * nf + nf * nf * nf;
        a1 := (-6 - 6 * nf) / r;
        a2 := 6 / r;
        for 0..n - 1 {
            k := cast(float64) (it + 1);
            x[it] = .{ a1 * k + a2 * k * k, b0 + b1 * k + b2 * k * k + b3 * k * k * k };
        }
        // Aberth's method.
        converged := false;
        for iteration: 1..50 {
            alpha: [MAX_IIR_ORDER] Zc;
            done := true;
            for k: 0..n - 1 {
                f, fp := bessel_polynomial(n, x[k]);
                alpha[k] = neg(div(f, fp));
                if cabs(alpha[k]) > 1.0e-15 done = false;
            }
            for k: 0..n - 1 {
                beta := Zc.{ 0, 0 };
                for j: 0..n - 1 if j != k beta = add(beta, div(.{ 1, 0 }, sub(x[k], x[j])));
                x[k] = add(x[k], div(alpha[k], add(.{ 1, 0 }, mul(alpha[k], beta))));
            }
            if done {
                converged = true;
                break;
            }
        }
        // Newton's method on each, evaluating the polynomial in double-double arithmetic: in plain float64 its
        // three-term recurrence cancels badly near the roots, leaving them only to about 1e-10 at order 16.
        for k: 0..n - 1 {
            for 1..50 {
                f := bessel_polynomial_dd(n, x[k]);
                _, fp := bessel_polynomial(n, x[k]);
                step := div(f, fp);
                x[k] = sub(x[k], step);
                if cabs(step) <= 1.0e-17 * cabs(x[k]) break;
            }
        }
        // Average with the conjugates in reverse, as SciPy does, so the roots come in exact pairs.
        y: [MAX_IIR_ORDER] Zc;
        for k: 0..n - 1 y[k] = scale(add(x[k], conj(x[n - 1 - k])), 0.5);
        x = y;
        sum := Zc.{ 0, 0 };
        for k: 0..n - 1 sum = add(sum, x[k]);
        if cabs(add(sum, .{ 1, 0 })) > 1.0e-12 return zpk, false;
    }
    for k: 0..n - 1 add_pole(*zpk, div(.{ 1, 0 }, x[k]));

    // a_last = (2n)! / (2^n n!), the constant coefficient of the reverse Bessel polynomial.
    log10_a_last: float64 = 0.0;
    for i: n + 1..2 * n log10_a_last += log10_f64(cast(float64) i);
    log10_a_last -= n * log10_f64(2.0);
    if norm == {
        case .PHASE;
            f := pow_f64(10, -log10_a_last / n);
            for 0..n - 1 zpk.poles[it] = scale(zpk.poles[it], f);
            zpk.k = 1;
        case .DELAY;
            zpk.k = pow_f64(10, log10_a_last);
        case .MAGNITUDE;
            k := pow_f64(10, log10_a_last);
            w := bessel_magnitude_cutoff(zpk, k);
            for 0..n - 1 zpk.poles[it] = scale(zpk.poles[it], 1 / w);
            zpk.k = pow_f64(w, -cast(float64) n) * k;
    }
    return zpk, true;
}

// y_n(x) and its derivative, by the three-term recurrence.
bessel_polynomial :: (n: int, x: Zc) -> Zc, Zc {
    y0 := Zc.{ 1, 0 };
    y1 := Zc.{ 1 + x.re, x.im };
    d0 := Zc.{ 0, 0 };
    d1 := Zc.{ 1, 0 };
    for i: 2..n {
        c := cast(float64) (2 * i - 1);
        y2 := add(scale(mul(x, y1), c), y0);
        d2 := add(scale(add(y1, mul(x, d1)), c), d0);
        y0, y1 = y1, y2;
        d0, d1 = d1, d2;
    }
    return y1, d1;
}

// Double-double arithmetic, with Dd, two_sum and two_product from double_double.jai.
dd_add :: (a: Dd, b: Dd) -> Dd {
    s := two_sum(a.hi, b.hi);
    t := two_sum(a.lo, b.lo);
    s.lo += t.hi;
    s = two_sum(s.hi, s.lo);
    s.lo += t.lo;
    return two_sum(s.hi, s.lo);
}

dd_neg :: (a: Dd) -> Dd {
    return .{ -a.hi, -a.lo };
}

dd_mul :: (a: Dd, b: Dd) -> Dd {
    p := two_product(a.hi, b.hi);
    p.lo += a.hi * b.lo + a.lo * b.hi;
    return two_sum(p.hi, p.lo);
}

Zdd :: struct {
    re, im: Dd;
}

zdd_add :: (a: Zdd, b: Zdd) -> Zdd {
    return .{ dd_add(a.re, b.re), dd_add(a.im, b.im) };
}

zdd_mul :: (a: Zdd, b: Zdd) -> Zdd {
    return .{ dd_add(dd_mul(a.re, b.re), dd_neg(dd_mul(a.im, b.im))), dd_add(dd_mul(a.re, b.im), dd_mul(a.im, b.re)) };
}

// y_n(x) by the same recurrence, in double-double.
bessel_polynomial_dd :: (n: int, x: Zc) -> Zc {
    X := Zdd.{ .{ x.re, 0 }, .{ x.im, 0 } };
    y0 := Zdd.{ .{ 1, 0 }, .{ 0, 0 } };
    y1 := zdd_add(X, y0);
    for i: 2..n {
        c := Zdd.{ .{ cast(float64) (2 * i - 1), 0 }, .{ 0, 0 } };
        y2 := zdd_add(zdd_mul(c, zdd_mul(X, y1)), y0);
        y0, y1 = y1, y2;
    }
    return .{ y1.re.hi + y1.re.lo, y1.im.hi + y1.im.lo };
}

// Where |k / prod(jw - p)| is 1 / sqrt(2), by bisection.
bessel_magnitude_cutoff :: (zpk: Zpk, k: float64) -> float64 {
    gain :: (zpk: Zpk, k: float64, w: float64) -> float64 {
        d := Zc.{ 1, 0 };
        for 0..zpk.pole_count - 1 d = mul(d, sub(.{ 0, w }, zpk.poles[it]));
        return k / cabs(d);
    }
    lo: float64 = 1.0e-3;
    hi: float64 = 1.0e3;
    for 1..200 {
        mid := sqrt(lo * hi);
        if gain(zpk, k, mid) > SQRTH lo = mid;
        else hi = mid;
    }
    return sqrt(lo * hi);
}

biquad_response :: (c: Biquad_Coefficients, w: float64) -> Zc {
    z1 := cexp_i(-w);
    z2 := cexp_i(-2 * w);
    num := add(add(Zc.{ c.b0, 0 }, scale(z1, c.b1)), scale(z2, c.b2));
    den := add(add(Zc.{ 1, 0 }, scale(z1, c.a1)), scale(z2, c.a2));
    return div(num, den);
}

polynomial_response :: (p: [] float64, w: float64) -> Zc {
    h := Zc.{ 0, 0 };
    for p h = add(h, scale(cexp_i(-w * it_index), it));
    return h;
}

make_frequency_response :: (points: int, rate: float64) -> Frequency_Response {
    r: Frequency_Response;
    r.frequencies = NewArray(points, float64);
    r.gain = NewArray(points, float64);
    r.phase = NewArray(points, float64);
    for i: 0..points - 1 r.frequencies[i] = (rate / 2) * i / points;
    return r;
}
