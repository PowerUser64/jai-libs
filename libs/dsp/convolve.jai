// Convolution: direct, by FFT, and uniformly partitioned for real time.
//
// [convolve_direct] costs na nb multiply-adds and [convolve_fft] about three FFTs of na + nb; the FFT wins once the
// shorter signal has more than about 64 points. [Partitioned_Convolver] runs a long impulse response, such as a
// reverb's, on a stream, block by block, without allocating.

// Which part of the full convolution to keep, as in SciPy: `FULL` all na + nb - 1 points; `SAME` the na points
// centred on it, the size of the first input; `VALID` only the points where the inputs overlap completely,
// max(na, nb) - min(na, nb) + 1 of them.
Dsp_Convolve_Mode :: enum u8 {
    FULL;
    SAME;
    VALID;
}

// How many points a convolution of inputs of `na` and `nb` points has in `mode`. Zero if either is empty.
convolution_length :: (na: int, nb: int, mode := Dsp_Convolve_Mode.FULL) -> int {
    if na == 0 || nb == 0 return 0;
    if mode == {
        case .FULL; return na + nb - 1;
        case .SAME; return na;
        case; return max(na, nb) - min(na, nb) + 1;
    }
}

// The full convolution of `a` and `b` into `out`, which must have `a.count + b.count - 1` points, computed directly.
// Allocates nothing; `out` must not overlap the inputs.
convolve_direct :: (a: [] $T, b: [] T, out: [] T) {
    assert(out.count == convolution_length(a.count, b.count), "dsp.convolve_direct: out has % points; the full convolution has %", out.count, convolution_length(a.count, b.count));
    for *out it.* = 0;
    for x, i: a {
        if x == 0 continue;
        o := out.data + i;
        for y, j: b o[j] += x * y;
    }
}

// The convolution of `a` and `b` in `mode`, computed directly, as `scipy.signal.convolve(a, b, mode, method="direct")`.
// Allocates the result from `context.allocator`.
convolve_direct :: (a: [] $T, b: [] T, mode := Dsp_Convolve_Mode.FULL) -> [] T #modify {
    return T == float32 || T == float64, "dsp.convolve_direct: the inputs must be float32 or float64";
} {
    full := NewArray(convolution_length(a.count, b.count), T, false);
    convolve_direct(a, b, full);
    return keep_part(full, a.count, b.count, mode);
}

// The convolution of `a` and `b` in `mode`, computed with real FFTs of a fast size of at least na + nb - 1, as
// `scipy.signal.fftconvolve`. Allocates the result and its working space from `context.allocator`.
//
// ```jai
// #import "Math";
// y := convolve_direct(float64.[1, 2, 3], float64.[0, 1, 0.5]);
// defer array_free(y);
// assert(y.count == 5 && y[1] == 1 && y[2] == 2.5 && y[4] == 1.5);
// z := convolve_fft(float64.[1, 2, 3], float64.[0, 1, 0.5]);
// defer array_free(z);
// for z assert(abs(it - y[it_index]) < 1.0e-12);
// ```
convolve_fft :: (a: [] $T, b: [] T, mode := Dsp_Convolve_Mode.FULL) -> [] T #modify {
    return T == float32 || T == float64, "dsp.convolve_fft: the inputs must be float32 or float64";
} {
    full_count := convolution_length(a.count, b.count);
    full := NewArray(full_count, T, false);
    if full_count == 0 return full;
    size := fft_good_size(full_count);
    plan := make_real_fft_plan(T, size);
    defer close(*plan);
    padded := NewArray(size, T);
    defer array_free(padded);
    sa := NewArray(size / 2 + 1, Dsp_Complex(T), false);
    defer array_free(sa);
    sb := NewArray(size / 2 + 1, Dsp_Complex(T), false);
    defer array_free(sb);

    memcpy(padded.data, a.data, a.count * size_of(T));
    fft_forward(*plan, padded, sa);
    for *padded it.* = 0;
    memcpy(padded.data, b.data, b.count * size_of(T));
    fft_forward(*plan, padded, sb);
    for *sa it.* = it.* * sb[it_index];
    fft_inverse(*plan, sa, padded);
    memcpy(full.data, padded.data, full_count * size_of(T));
    return keep_part(full, a.count, b.count, mode);
}

// Convolves a stream with a fixed impulse response by uniformly partitioned overlap-save: the response is cut into
// blocks of `block_size`, each transformed once, and each input block's spectrum meets every partition through a
// frequency-domain delay line. Each block costs two real FFTs of 2 block_size and one complex multiply-add per
// partition per bin.
//
// The output is the convolution delayed by exactly `block_size` samples, its latency, whatever the sizes of the
// slices given to [process]. With `zero_latency`, it's the convolution with no delay at all: each call to [process]
// then transforms what it has so far, partial block or not, and so costs two more real FFTs of 2 block_size, whatever
// its size. Use it with a `block_size` near the host's block, not with calls of a few samples. Make a convolver with
// [init] and release it with [close]; the zero value stops [process] with an assertion.
//
// ```jai
// #import "Math";
// c: Partitioned_Convolver(float32);
// init(*c, float32.[1, 0.5, 0.25], block_size = 4);
// defer close(*c);
// input := float32.[1, 0, 0, 0, 0, 0, 0, 0];
// output: [8] float32;
// process(*c, input, output);
// assert(output[3] == 0 && abs(output[4] - 1) < 1.0e-6 && abs(output[5] - 0.5) < 1.0e-6); // 4 samples late
// ```
Partitioned_Convolver :: struct(T: Type) #modify {
    return T == float32 || T == float64, "dsp.Partitioned_Convolver: T must be float32 or float64";
} {
    block_size: int;
    latency: int; // how late the output is, in samples: block_size, or 0 with zero_latency
    partition_count: int;

    // Private to the module.
    plan: Real_Fft_Plan(T); // 2 block_size points
    partitions: [] Dsp_Complex(T); // partition_count spectra of block_size + 1 bins
    delay_line: [] Dsp_Complex(T); // partition_count input spectra, a ring
    newest: int; // the ring's newest spectrum
    sum: [] Dsp_Complex(T); // block_size + 1 bins
    frame: [] T; // 2 block_size: the previous input block, then the current one
    result: [] T; // 2 block_size: the inverse transform
    pending: [] T; // block_size: output waiting to be played
    position: int; // samples into the current block
    tail: [] Dsp_Complex(T); // zero latency only: the current block's sum over every partition but the first
    allocator: Allocator;
}

// Makes `c` ready to convolve with `impulse_response`, in blocks of `block_size` samples (latency and the unit of
// work; a power of two or other fast size of at least 16 is best). Copies what it needs of the response, so the
// caller may free it. Allocates about 4 response lengths plus 10 block sizes of `T` from `context.allocator`; release
// them with [close]. Calling it again on a convolver re-initializes it.
init :: (c: *Partitioned_Convolver($T), impulse_response: [] T, block_size: int, zero_latency := false) {
    assert(block_size >= 1, "dsp.init: a Partitioned_Convolver needs a block size of at least 1, not %", block_size);
    close(c);
    c.allocator = context.allocator;
    c.block_size = block_size;
    c.latency = ifx zero_latency then 0 else block_size;
    b := block_size;
    bins := b + 1;
    p := max(1, (impulse_response.count + b - 1) / b);
    c.partition_count = p;
    c.plan = make_real_fft_plan(T, 2 * b);
    c.partitions = NewArray(p * bins, Dsp_Complex(T), false);
    c.delay_line = NewArray(p * bins, Dsp_Complex(T));
    c.sum = NewArray(bins, Dsp_Complex(T), false);
    c.frame = NewArray(2 * b, T);
    c.result = NewArray(2 * b, T, false);
    c.pending = NewArray(b, T);
    if zero_latency c.tail = NewArray(bins, Dsp_Complex(T), false);

    // Each partition is b samples of the response followed by b zeros.
    for k: 0..p - 1 {
        for *c.frame it.* = 0;
        start := k * b;
        count := min(b, impulse_response.count - start);
        if count > 0 memcpy(c.frame.data, impulse_response.data + start, count * size_of(T));
        fft_forward(*c.plan, c.frame, array_view(c.partitions, k * bins, bins));
    }
    for *c.frame it.* = 0;
}

// Convolves `input` into `output`, which must have the same count and may be the same slice; any count is fine.
// Allocates nothing, locks nothing.
process :: (c: *Partitioned_Convolver($T), input: [] T, output: [] T) {
    assert(c.block_size > 0, "dsp.process: the Partitioned_Convolver isn't initialized; use init");
    assert(input.count == output.count, "dsp.process: input has % samples and output %", input.count, output.count);
    b := c.block_size;
    if c.latency == 0 {
        done := 0;
        while done < input.count {
            count := min(input.count - done, b - c.position);
            convolve_partial(c, array_view(input, done, count), array_view(output, done, count));
            done += count;
        }
        return;
    }
    for i: 0..input.count - 1 {
        x := input[i];
        output[i] = c.pending[c.position];
        c.frame[b + c.position] = x;
        c.position += 1;
        if c.position == b {
            convolve_block(c);
            c.position = 0;
        }
    }
}

// Clears the convolver's history, as if it had only ever been given silence. Allocates nothing.
reset :: (c: *Partitioned_Convolver) {
    for *c.delay_line it.* = .{};
    for *c.frame it.* = 0;
    for *c.pending it.* = 0;
    c.position = 0;
    c.newest = 0;
}

// Releases the convolver's memory and zeroes it. Safe on a zero convolver and twice.
close :: (c: *Partitioned_Convolver) {
    if c.block_size == 0 return;
    push_allocator(c.allocator);
    close(*c.plan);
    array_free(c.partitions);
    array_free(c.delay_line);
    array_free(c.sum);
    array_free(c.frame);
    array_free(c.result);
    array_free(c.pending);
    array_free(c.tail);
    c.* = .{};
}

#scope_file

convolve_block :: (c: *Partitioned_Convolver($T)) #no_abc {
    b := c.block_size;
    bins := b + 1;
    p := c.partition_count;
    // The newest input spectrum goes in the ring, then every partition meets the input spectrum it delays.
    c.newest = ifx c.newest == 0 then p - 1 else c.newest - 1;
    fft_forward(*c.plan, c.frame, array_view(c.delay_line, c.newest * bins, bins));
    sum := c.sum.data;
    for *c.sum it.* = .{};
    for k: 0..p - 1 {
        slot := c.newest + k;
        if slot >= p slot -= p;
        x := c.delay_line.data + slot * bins;
        h := c.partitions.data + k * bins;
        for j: 0..bins - 1 {
            a := x[j];
            w := h[j];
            sum[j].re += a.re * w.re - a.im * w.im;
            sum[j].im += a.re * w.im + a.im * w.re;
        }
    }
    fft_inverse(*c.plan, c.sum, c.result);
    // Overlap-save: the second half is the linear convolution of this block.
    memcpy(c.pending.data, c.result.data + b, b * size_of(T));
    // This block becomes the previous one.
    memcpy(c.frame.data, c.frame.data + b, b * size_of(T));
}

// Zero latency: `input` fits in what's left of the current block. Everything but the first partition meets only whole
// blocks, so that sum is made once per block; the first partition meets the block so far. What's in the frame after
// that is the previous block's, but a sample can only reach later ones, so the result is right up to the end of `input`.
convolve_partial :: (c: *Partitioned_Convolver($T), input: [] T, output: [] T) #no_abc {
    b := c.block_size;
    bins := b + 1;
    p := c.partition_count;
    if c.position == 0 {
        c.newest = ifx c.newest == 0 then p - 1 else c.newest - 1;
        for *c.tail it.* = .{};
        for k: 1..p - 1 {
            slot := c.newest + k;
            if slot >= p slot -= p;
            x := c.delay_line.data + slot * bins;
            h := c.partitions.data + k * bins;
            sum := c.tail.data;
            for j: 0..bins - 1 {
                a := x[j];
                w := h[j];
                sum[j].re += a.re * w.re - a.im * w.im;
                sum[j].im += a.re * w.im + a.im * w.re;
            }
        }
    }
    start := c.position;
    memcpy(c.frame.data + b + start, input.data, input.count * size_of(T));
    x := c.delay_line.data + c.newest * bins;
    fft_forward(*c.plan, c.frame, array_view(c.delay_line, c.newest * bins, bins));
    h := c.partitions.data;
    for j: 0..bins - 1 {
        a := x[j];
        w := h[j];
        c.sum[j].re = c.tail[j].re + a.re * w.re - a.im * w.im;
        c.sum[j].im = c.tail[j].im + a.re * w.im + a.im * w.re;
    }
    fft_inverse(*c.plan, c.sum, c.result);
    memcpy(output.data, c.result.data + b + start, input.count * size_of(T));
    c.position += input.count;
    if c.position == b {
        c.position = 0;
        memcpy(c.frame.data, c.frame.data + b, b * size_of(T));
    }
}

#scope_module

// The part of a full convolution `full` that `mode` keeps, as a new array; frees `full` unless it's all kept.
keep_part :: (full: [] $T, na: int, nb: int, mode: Dsp_Convolve_Mode) -> [] T {
    if mode == .FULL || full.count == 0 return full;
    count := convolution_length(na, nb, mode);
    start := ifx mode == .SAME then (full.count - count) / 2 else min(na, nb) - 1;
    result := NewArray(count, T, false);
    memcpy(result.data, full.data + start, count * size_of(T));
    array_free(full);
    return result;
}
