// Sample formats: interleaving channels, and converting between floats and 16-, 24- and 32-bit integers, with clipping
// and optional TPDF dither.
//
// The scale is 2^(bits-1) both ways: an integer n is the float n / 2^(bits-1), so every integer converts to a float
// and back unchanged, -1.0 is the most negative integer, and 1.0, one step past the most positive, clips to it.
// Floats round to the nearest integer and clip to the format's range; NaN becomes 0. A 24-bit sample is held in an
// `s32`, from -8388608 to 8388607; [pack_int24] and [unpack_int24] turn those into the three little-endian bytes a WAV
// file stores.

// Splits interleaved frames, `L R L R ...`, into one slice per channel. Each channel's slice sets the frame count, and
// `interleaved` must hold that many frames of `channels.count` samples. Doesn't allocate.
//
// ```jai
// left, right: [3] float;
// deinterleave(float.[1, -1, 2, -2, 3, -3], .[left, right]);
// assert(left[2] == 3 && right[2] == -3);
// ```
deinterleave :: (interleaved: [] $T, channels: [][] T) {
    if !channels.count return;
    frames := channels[0].count;
    n := channels.count;
    assert(interleaved.count >= frames * n, "dsp.deinterleave: % samples hold fewer than % frames of % channels", interleaved.count, frames, n);
    for channel, c: channels {
        assert(channel.count == frames, "dsp.deinterleave: the channels are of different lengths");
        for i: 0..frames - 1 channel[i] = interleaved[i * n + c];
    }
}

// Joins one slice per channel into interleaved frames, `L R L R ...`, the opposite of [deinterleave]. Doesn't allocate.
interleave :: (channels: [][] T, interleaved: [] $T) {
    if !channels.count return;
    frames := channels[0].count;
    n := channels.count;
    assert(interleaved.count >= frames * n, "dsp.interleave: % samples can't hold % frames of % channels", interleaved.count, frames, n);
    for channel, c: channels {
        assert(channel.count == frames, "dsp.interleave: the channels are of different lengths");
        for i: 0..frames - 1 interleaved[i * n + c] = channel[i];
    }
}

// Converts floats to 16-bit integers, rounding and clipping. `destination` must be at least as long. Doesn't allocate.
//
// ```jai
// out: [4] s16;
// float_to_int16(float.[0, 0.5, 1, -1], out);
// assert(out[1] == 16384 && out[2] == 32767 && out[3] == -32768);
// ```
float_to_int16 :: (source: [] $T, destination: [] s16) #modify {
    return T == float32 || T == float64, "dsp.float_to_int16: source is [] float32 or [] float64";
} {
    check_lengths(source.count, destination.count, "float_to_int16");
    for source destination[it_index] = cast(s16) quantize(it, 32768.0, -32768, 32767);
}

// Converts floats to 24-bit integers held in `s32`, rounding and clipping. Doesn't allocate.
float_to_int24 :: (source: [] $T, destination: [] s32) #modify {
    return T == float32 || T == float64, "dsp.float_to_int24: source is [] float32 or [] float64";
} {
    check_lengths(source.count, destination.count, "float_to_int24");
    for source destination[it_index] = cast(s32) quantize(it, 8388608.0, -8388608, 8388607);
}

// Converts floats to 32-bit integers, rounding and clipping. A `float32` holds only 24 bits, so from `float32` the
// low 8 bits come out 0 unless the value is small. Doesn't allocate.
float_to_int32 :: (source: [] $T, destination: [] s32) #modify {
    return T == float32 || T == float64, "dsp.float_to_int32: source is [] float32 or [] float64";
} {
    check_lengths(source.count, destination.count, "float_to_int32");
    for source destination[it_index] = cast(s32) quantize(it, 2147483648.0, -2147483648, 2147483647);
}

// Converts 16-bit integers to floats from -1 up to 1. Doesn't allocate.
int16_to_float :: (source: [] s16, destination: [] $T) #modify {
    return T == float32 || T == float64, "dsp.int16_to_float: destination is [] float32 or [] float64";
} {
    check_lengths(source.count, destination.count, "int16_to_float");
    for source destination[it_index] = cast(T) (cast(float64) it / 32768.0);
}

// Converts 24-bit integers held in `s32` to floats from -1 up to 1. Values outside 24 bits are clipped first.
// Doesn't allocate.
int24_to_float :: (source: [] s32, destination: [] $T) #modify {
    return T == float32 || T == float64, "dsp.int24_to_float: destination is [] float32 or [] float64";
} {
    check_lengths(source.count, destination.count, "int24_to_float");
    for source destination[it_index] = cast(T) (cast(float64) clamp(it, -8388608, 8388607) / 8388608.0);
}

// Converts 32-bit integers to floats from -1 up to 1; to `float32` they round to 24 bits. Doesn't allocate.
int32_to_float :: (source: [] s32, destination: [] $T) #modify {
    return T == float32 || T == float64, "dsp.int32_to_float: destination is [] float32 or [] float64";
} {
    check_lengths(source.count, destination.count, "int32_to_float");
    for source destination[it_index] = cast(T) (cast(float64) it / 2147483648.0);
}

// Writes 24-bit samples held in `s32` as three little-endian bytes each, clipping any outside 24 bits.
// `bytes` must hold 3 * samples.count. Doesn't allocate.
pack_int24 :: (samples: [] s32, bytes: [] u8) {
    check_lengths(samples.count * 3, bytes.count, "pack_int24");
    for samples {
        v := cast,no_check(u32) clamp(it, -8388608, 8388607);
        bytes[3 * it_index] = cast(u8) (v & 0xFF);
        bytes[3 * it_index + 1] = cast(u8) ((v >> 8) & 0xFF);
        bytes[3 * it_index + 2] = cast(u8) ((v >> 16) & 0xFF);
    }
}

// Reads three little-endian bytes per sample, as a WAV file stores 24 bits, into `s32`. `samples` must hold
// bytes.count / 3. Doesn't allocate.
unpack_int24 :: (bytes: [] u8, samples: [] s32) {
    n := bytes.count / 3;
    check_lengths(n, samples.count, "unpack_int24");
    for i: 0..n - 1 {
        v := (cast(u32) bytes[3 * i]) | ((cast(u32) bytes[3 * i + 1]) << 8) | ((cast(u32) bytes[3 * i + 2]) << 16);
        if v & 0x80_0000 v |= 0xFF00_0000;
        samples[i] = cast,no_check(s32) v;
    }
}

// TPDF dither: before rounding, each sample gets the sum of two independent uniform numbers of ±1/2 step, a
// triangular distribution over ±1 step. That makes the rounding error's mean and power independent of the signal, so
// quiet signals fade into steady noise instead of distortion. Each sample then differs by at most one step from plain
// rounding, and the error has mean 0 and variance 1/4 step². The zero value is seed 0 and works; the same seed gives
// the same samples on every platform.
Tpdf_Dither :: struct {
    state: u64;
}

// Starts the dither's noise at `seed`.
init :: (dither: *Tpdf_Dither, seed: u64 = 0) {
    dither.state = seed;
}

// The next dither value, in steps, from -1 up to 1. Doesn't allocate.
tick :: (dither: *Tpdf_Dither) -> float64 {
    bits := splitmix64_next(*dither.state);
    a := cast(float64) (bits >> 32) / 4294967296.0;
    b := cast(float64) (bits & 0xFFFF_FFFF) / 4294967296.0;
    return a - b;
}

// Converts floats to 16-bit integers with TPDF dither, then rounding and clipping. Doesn't allocate.
float_to_int16_dithered :: (source: [] $T, destination: [] s16, dither: *Tpdf_Dither) #modify {
    return T == float32 || T == float64, "dsp.float_to_int16_dithered: source is [] float32 or [] float64";
} {
    check_lengths(source.count, destination.count, "float_to_int16_dithered");
    for source destination[it_index] = cast(s16) quantize(it, 32768.0, -32768, 32767, tick(dither));
}

// Converts floats to 24-bit integers held in `s32` with TPDF dither, then rounding and clipping. Doesn't allocate.
float_to_int24_dithered :: (source: [] $T, destination: [] s32, dither: *Tpdf_Dither) #modify {
    return T == float32 || T == float64, "dsp.float_to_int24_dithered: source is [] float32 or [] float64";
} {
    check_lengths(source.count, destination.count, "float_to_int24_dithered");
    for source destination[it_index] = cast(s32) quantize(it, 8388608.0, -8388608, 8388607, tick(dither));
}

#scope_file

// x times scale, plus `offset` steps, rounded to the nearest integer and clipped; NaN gives 0.
quantize :: inline (x: $T, scale: float64, low: s64, high: s64, offset: float64 = 0) -> s64 {
    v := cast(float64) x * scale + offset;
    if !(v == v) return 0;
    if v <= cast(float64) low return low;
    if v >= cast(float64) high return high;
    return cast(s64) floor(v + 0.5);
}

check_lengths :: inline (source: int, destination: int, name: string) {
    assert(destination >= source, "dsp.%: the destination holds %, the source %", name, destination, source);
}
