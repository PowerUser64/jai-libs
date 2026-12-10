// Oversampling: run a nonlinearity at several times the sample rate, so that the harmonics it makes above Nyquist get
// filtered away instead of folding back as aliases.
//
// Each doubling is a half-band FIR, Kaiser-windowed, so half its taps are zero, and each stage is cheaper than the last
// because the images it has to remove are further away. Going up, each stage's odd output samples are the input
// samples exactly. The whole thing is linear phase, with a latency [oversampler_latency] reports.

// Oversamples one channel by 2, 4, 8 or 16 (or 1, for a switch that's off). Make it with [init] and release it with
// [close]; [upsample] and [downsample] never allocate or lock. Use one per channel. The zero value stops them with an
// assertion.
//
// ```jai
// os: Oversampler;
// init(*os, factor = 4, max_block = 16);
// defer close(*os);
// input: [16] float;
// output: [16] float;
// up := upsample(*os, input); // 64 samples, in the Oversampler
// for *up it.* = clamp(it.*, -0.5, 0.5);
// downsample(*os, up, output);
// assert(up.count == 64);
// ```
Oversampler :: struct(T: Type = float32) {
    #assert(T == float32 || T == float64) "dsp.Oversampler: T must be float32 or float64";
    factor: int;
    max_block: int; // the most input samples one call to [upsample] may take

    // Private to the module.
    stages: [MAX_OVERSAMPLE_STAGES] Halfband_Stage(T);
    stage_count: int;
    buffers: [MAX_OVERSAMPLE_STAGES] [] T; // buffers[s] holds the stream at 2^(s + 1) times the rate
    allocator: Allocator;
}

// Makes `os` ready for blocks of up to `max_block` samples. `attenuation_db` is how far images and aliases of anything
// in the passband are pushed down, measured on each stage's design, and the passband's ripple is that small too. In
// float32, that holds up to 120 dB, and rounding starts to show past 130. `passband` is the fraction of Nyquist it applies to; content between
// it and Nyquist may alias a little or be dulled a little, as is usual in oversamplers. Allocates from `context.allocator`; release it with [close]. Calling
// it again frees the old one first.
init :: (os: *Oversampler($T), factor: int, max_block: int, attenuation_db: float64 = 100, passband: float64 = 0.9) {
    assert(factor == 1 || factor == 2 || factor == 4 || factor == 8 || factor == 16, "dsp.init: an Oversampler's factor is 1, 2, 4, 8 or 16, not %", factor);
    assert(max_block >= 1, "dsp.init: an Oversampler needs a max_block of at least 1, not %", max_block);
    assert(passband > 0 && passband < 1, "dsp.init: an Oversampler's passband is a fraction of Nyquist, between 0 and 1, not %", passband);
    close(os);
    os.allocator = context.allocator;
    os.factor = factor;
    os.max_block = max_block;
    stage_rate: float64 = 1; // The rate going into this stage on the way up, with the input rate 1
    edge := 0.5 * passband;
    while (1 << os.stage_count) < factor {
        s := os.stage_count;
        make_halfband(*os.stages[s], stage_rate, edge, attenuation_db);
        os.buffers[s] = NewArray(max_block << (s + 1), T);
        os.stage_count += 1;
        stage_rate *= 2;
    }
} @Opens

// Frees everything. Safe twice and on a zero value.
close :: (os: *Oversampler) {
    if os.factor != 0 {
        push_allocator(os.allocator);
        for s: 0..os.stage_count - 1 {
            q := *os.stages[s];
            array_free(q.taps);
            array_free(q.up_history);
            array_free(q.down_even);
            array_free(q.down_odd);
            array_free(os.buffers[s]);
        }
    }
    os.* = .{};
}

// Clears the filters' state, as if the input had been silent forever. Allocates nothing.
reset :: (os: *Oversampler) {
    for s: 0..os.stage_count - 1 {
        q := *os.stages[s];
        for *q.up_history it.* = 0;
        for *q.down_even it.* = 0;
        for *q.down_odd it.* = 0;
        q.up_position, q.down_position = 0, 0;
    }
}

// How late a trip through [upsample] and [downsample] leaves the signal, in samples at the base rate. It can have a
// half or a quarter in it: with a factor above 2, the last stages delay by less than a base-rate sample.
oversampler_latency :: (os: Oversampler) -> float64 {
    latency: float64;
    for s: 0..os.stage_count - 1 {
        latency += cast(float64) (2 * os.stages[s].taps.count - 2) / cast(float64) (1 << (s + 1)); // Both ways, at twice the stage's rate
    }
    return latency;
} @UseResult

// Takes `input` up to `factor` times the rate and returns it as a slice of `factor * input.count` samples inside the
// Oversampler, yours to change until the next call. (With a factor of 1, the slice is `input` itself.) Allocates
// nothing.
upsample :: (os: *Oversampler($T), input: [] T) -> [] T {
    assert(os.factor != 0, "dsp.upsample: init the Oversampler first");
    assert(input.count <= os.max_block, "dsp.upsample: the block has % samples; max_block is %", input.count, os.max_block);
    current := input;
    for s: 0..os.stage_count - 1 {
        out: [] T;
        out.data = os.buffers[s].data;
        out.count = 2 * current.count;
        up_stage(*os.stages[s], current, out);
        current = out;
    }
    return current;
}

// Brings `oversampled`, normally the slice [upsample] returned, back down into `output`, `factor` times shorter.
// `output` may be the input given to [upsample]. Allocates nothing.
downsample :: (os: *Oversampler($T), oversampled: [] T, output: [] T) {
    assert(os.factor != 0, "dsp.downsample: init the Oversampler first");
    assert(oversampled.count == output.count * os.factor, "dsp.downsample: % samples can't come down by % into %", oversampled.count, os.factor, output.count);
    assert(output.count <= os.max_block, "dsp.downsample: the block has % samples; max_block is %", output.count, os.max_block);
    if os.stage_count == 0 {
        if oversampled.data != output.data memcpy(output.data, oversampled.data, output.count * size_of(T));
        return;
    }
    current := oversampled;
    s := os.stage_count - 1;
    while s >= 0 {
        out := output;
        if s > 0 {
            out.data = os.buffers[s - 1].data;
            out.count = current.count / 2;
        }
        down_stage(*os.stages[s], current, out);
        current = out;
        s -= 1;
    }
}

#scope_file

MAX_OVERSAMPLE_STAGES :: 4;

// One doubling. The filter has 4m + 3 taps, with the middle one 1/2 and every other odd one 0: the rest, 2m + 2 of them
// and symmetric, are `taps`.
Halfband_Stage :: struct(T: Type) {
    taps: [] T;
    up_history: [] T; // Twice the taps, each sample written twice, so that the newest taps.count are always in a row
    up_position: int;
    down_even: [] T; // The same, for the even input samples going down
    down_odd: [] T; // The odd ones, a ring as long as the taps
    down_position: int;
}

// A half-band filter between `rate` and 2 `rate`, flat up to `edge`, whose image starts at `rate - edge`.
//
// Kaiser's formulas are estimates, and poor ones for the wide transitions of the later stages: taken at their word, an
// 8x stage came out 10 dB short. So this measures each design's stopband and asks for a little more until it's met.
make_halfband :: (q: *Halfband_Stage($T), rate: float64, edge: float64, attenuation_db: float64) {
    transition := rate - 2 * edge; // edge up to rate - edge
    wanted := pow(cast(float64) 10, -(attenuation_db + 0.01) / 20); // A hair over, since the grid can miss a peak by a little
    design_db := attenuation_db;
    half: int;
    h: [] float64;
    while true {
        count, beta := kaiser_order(design_db, transition, 2 * rate);
        m := max(0, count / 4); // Round up to 4m + 3
        count = 4 * m + 3;
        array_free(h);
        error: string;
        h, error = fir_kaiser(count, rate / 2, 2 * rate, beta);
        assert(!error, error);
        half = 2 * m + 2;
        // The filter's sum is exactly 1 with the middle tap at 1/2 when the others sum to 1/2, so that a constant goes
        // through unchanged whatever the rounding in the design.
        sum: float64;
        for k: 0..half - 1 sum += h[2 * k];
        for k: 0..half - 1 h[2 * k] *= 0.5 / sum;
        if halfband_stopband_peak(h, half, rate, edge) <= wanted break;
        design_db += 1;
    }
    defer array_free(h);
    q.taps = NewArray(half, T, false);
    for k: 0..half - 1 q.taps[k] = cast(T) h[2 * k];
    q.up_history = NewArray(2 * half, T);
    q.down_even = NewArray(2 * half, T);
    q.down_odd = NewArray(half, T);
}

// The largest response of a half-band filter from `rate - edge` up to `rate`, at 2 `rate`, on a grid of 16 points per
// tap, which is far finer than its ripples.
halfband_stopband_peak :: (h: [] float64, half: int, rate: float64, edge: float64) -> float64 {
    points := 16 * h.count;
    peak: float64;
    for p: 0..points {
        f := rate - edge + edge * p / cast(float64) points;
        w := PI64 * f / rate; // Radians per sample at 2 rate
        // Zero phase: the middle tap, and each even tap paired with its mirror.
        response: float64 = 0.5;
        for k: 0..half / 2 - 1 response += 2 * h[2 * k] * cos(w * (half - 1 - 2 * k));
        peak = max(peak, abs(response));
    }
    return peak;
}

// The even taps' sum over the `half` samples in a row at `window`, using the taps' symmetry.
symmetric_sum :: inline (taps: *$T, window: *T, half: int) -> T #no_abc {
    y: T = 0;
    i := 0;
    j := half - 1;
    while i < j {
        y += taps[i] * (window[i] + window[j]);
        i += 1;
        j -= 1;
    }
    return y;
}

up_stage :: (q: *Halfband_Stage($T), input: [] T, output: [] T) #no_abc {
    half := q.taps.count;
    m := (half - 2) / 2;
    position := q.up_position;
    history := q.up_history.data;
    taps := q.taps.data;
    for x, i: input {
        history[position] = x;
        history[position + half] = x;
        position += 1;
        if position == half position = 0;
        window := history + position; // Oldest first; the newest is window[half - 1]
        output[2 * i] = 2 * symmetric_sum(taps, window, half);
        output[2 * i + 1] = window[half - 1 - m];
    }
    q.up_position = position;
}

down_stage :: (q: *Halfband_Stage($T), input: [] T, output: [] T) #no_abc {
    half := q.taps.count;
    m := (half - 2) / 2;
    position := q.down_position;
    even := q.down_even.data;
    odd := q.down_odd.data;
    taps := q.taps.data;
    for i: 0..output.count - 1 {
        even[position] = input[2 * i];
        even[position + half] = input[2 * i];
        // The middle tap meets the odd sample of m + 1 pairs ago.
        from := position - (m + 1);
        if from < 0 from += half;
        middle := odd[from];
        odd[position] = input[2 * i + 1];
        position += 1;
        if position == half position = 0;
        output[i] = symmetric_sum(taps, even + position, half) + middle * 0.5;
    }
    q.down_position = position;
}
