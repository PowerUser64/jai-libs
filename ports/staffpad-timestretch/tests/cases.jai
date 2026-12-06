// SPDX-License-Identifier: GPL-2.0-or-later
// The test signals and the table of cases, shared by the tests (jacket test loads every file here into one program) and
// by tools/compare.jai and tools/make_golden.jai, which run the same cases through Audacity's C++. It holds no tests.
//
// The signals use float64 arithmetic and no C library, so they're the same bits on every target.

Signal :: enum {
    SINE_220;
    SINE_1000;
    SINE_5000;
    CHIRP;
    IMPULSES;
    NOISE;
    CHORD;
    VOICE;
    STEREO;
    STEREO_NOISE;
    SILENCE;
}

// A sine accurate to about 1e-14, with no reliance on the platform's libm.
sine :: (x: float64) -> float64 {
    TAU :: 6.283185307179586476925286766559;
    r := x - TAU * floor(x / TAU + 0.5);
    z := r * r;
    return r * (1 + z / -6 * (1 + z / -20 * (1 + z / -42 * (1 + z / -72 * (1 + z / -110 * (1 + z / -156 * (1 + z / -210 * (1 + z / -272 * (1 + z / -342)))))))));
}

// Interleaved. A fixed generator, independent of the program's random state.
make_signal :: (signal: Signal, frames: int, rate := 44100) -> samples: [] float32, channels: int {
    TAU :: 6.283185307179586476925286766559;
    channels := ifx signal == .STEREO || signal == .STEREO_NOISE then 2 else 1;
    out := NewArray(frames * channels, float32);
    fs := cast(float64) rate;
    seed_a: u32 = 2463534242;
    seed_b: u32 = 362436069;
    rand :: (state: *u32) -> float64 {
        // xorshift32, mapped to -1..1
        x := state.*;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        state.* = x;
        return (cast(float64) x) / 2147483648.0 - 1;
    }

    for i: 0..frames - 1 {
        t := (cast(float64) i) / fs;
        a: float64;
        b: float64;
        if signal == {
            case .SINE_220; a = 0.5 * sine(TAU * 220 * t);
            case .SINE_1000; a = 0.5 * sine(TAU * 1000 * t);
            case .SINE_5000; a = 0.5 * sine(TAU * 5000 * t);
            case .CHIRP;
                duration := (cast(float64) frames) / fs;
                a = 0.5 * sine(TAU * (100 * t + (8000.0 - 100.0) * t * t / (2 * duration)));
            case .IMPULSES;
                // A short decaying click every 100 ms, which is what transient handling is about.
                position := i % (rate / 10);
                if position < 64 a = 0.9 * (1 - (cast(float64) position) / 64) * (ifx position % 2 then -1.0 else 1.0);
            case .NOISE; a = 0.4 * rand(*seed_a);
            case .CHORD;
                a = 0.18 * (sine(TAU * 261.63 * t) + sine(TAU * 329.63 * t) + sine(TAU * 392 * t) + sine(TAU * 523.25 * t) + sine(TAU * 1046.5 * t));
            case .VOICE;
                // A 150 Hz source through two formants at 700 and 1200 Hz, for the formant path.
                for k: 1..40 {
                    f := 150 * cast(float64) k;
                    d1 := (f - 700) / 200;
                    d2 := (f - 1200) / 250;
                    gain := 1 / (1 + d1 * d1) + 0.7 / (1 + d2 * d2);
                    a += 0.06 * gain * sine(TAU * f * t);
                }
            case .STEREO;
                // Differences in level, phase and content between channels.
                a = 0.3 * sine(TAU * 440 * t) + 0.2 * sine(TAU * 1500 * t);
                b = 0.2 * sine(TAU * 440 * t + 1.1) + 0.25 * sine(TAU * 660 * t);
            case .STEREO_NOISE;
                common := 0.3 * rand(*seed_a);
                a = common + 0.1 * rand(*seed_b);
                b = common - 0.1 * rand(*seed_b) + 0.2 * sine(TAU * 880 * t);
            case .SILENCE;
        }
        if channels == 1 {
            out[i] = cast(float32) a;
        } else {
            out[2 * i] = cast(float32) a;
            out[2 * i + 1] = cast(float32) b;
        }
    }
    return out, channels;
}

Mode :: enum {
    STRETCH; // Audacity's wrapper against `stretch` (and Stretcher)
    CORE; // staffpad::TimeAndPitch feeding `block` frames at a time
    RESET; // CORE, run twice, comparing the second run after reset()
    DYNAMIC; // CORE, changing to time2 and pitch2 halfway
    PITCH_SHIFT; // processPitchShift
}

Case :: struct {
    signal: Signal;
    frames: int;
    time: float64;
    pitch: float64;
    mode: Mode = .STRETCH;
    formants := false;
    rate := 44100;
    fft_size := 4096;
    block := 1024;
    imaging := true;
    time2: float64 = 0;
    pitch2: float64 = 0;
}

ONE_SECOND :: 44100;

CASES :: Case.[
    .{ signal = .SINE_220, frames = ONE_SECOND, time = 2.0, pitch = 1.0 },
    .{ signal = .SINE_1000, frames = ONE_SECOND, time = 2.0, pitch = 1.0 },
    .{ signal = .SINE_5000, frames = ONE_SECOND, time = 2.0, pitch = 1.0 },
    .{ signal = .SINE_1000, frames = ONE_SECOND, time = 0.5, pitch = 1.0 },
    .{ signal = .SINE_1000, frames = ONE_SECOND, time = 1.0, pitch = 1.0 },
    .{ signal = .SINE_1000, frames = ONE_SECOND, time = 1.0000001, pitch = 1.0 },
    .{ signal = .SINE_1000, frames = ONE_SECOND, time = 1.5, pitch = 1.0 },
    .{ signal = .SINE_1000, frames = ONE_SECOND, time = 0.8, pitch = 1.0 },
    .{ signal = .SINE_1000, frames = ONE_SECOND, time = 16.0, pitch = 1.0 },
    .{ signal = .SINE_1000, frames = ONE_SECOND, time = 0.1, pitch = 1.0 },
    .{ signal = .CHIRP, frames = ONE_SECOND, time = 1.3, pitch = 1.0 },
    .{ signal = .CHIRP, frames = ONE_SECOND, time = 0.7, pitch = 1.0 },
    .{ signal = .IMPULSES, frames = ONE_SECOND, time = 2.0, pitch = 1.0 },
    .{ signal = .IMPULSES, frames = ONE_SECOND, time = 0.5, pitch = 1.0 },
    .{ signal = .IMPULSES, frames = ONE_SECOND, time = 1.0, pitch = 1.25 },
    .{ signal = .NOISE, frames = ONE_SECOND, time = 1.5, pitch = 1.0 },
    .{ signal = .NOISE, frames = ONE_SECOND, time = 0.75, pitch = 1.0 },
    .{ signal = .NOISE, frames = ONE_SECOND, time = 4.0, pitch = 1.0 },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 1.25, pitch = 1.0 },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 0.25, pitch = 1.0 },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 1.0, pitch = 0.5 },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 1.0, pitch = 0.8 },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 1.0, pitch = 1.25 },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 1.0, pitch = 2.0 },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 1.5, pitch = 0.75 },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 0.5, pitch = 1.5 },
    .{ signal = .STEREO, frames = ONE_SECOND, time = 1.5, pitch = 1.0 },
    .{ signal = .STEREO, frames = ONE_SECOND, time = 0.6, pitch = 1.0 },
    .{ signal = .STEREO, frames = ONE_SECOND, time = 1.0, pitch = 0.75 },
    .{ signal = .STEREO_NOISE, frames = ONE_SECOND, time = 1.25, pitch = 1.2 },
    .{ signal = .VOICE, frames = ONE_SECOND, time = 1.0, pitch = 1.5, formants = true },
    .{ signal = .VOICE, frames = ONE_SECOND, time = 1.0, pitch = 0.7, formants = true },
    .{ signal = .VOICE, frames = ONE_SECOND, time = 1.3, pitch = 1.0, formants = true },
    .{ signal = .VOICE, frames = ONE_SECOND, time = 1.0, pitch = 1.5 },
    .{ signal = .STEREO, frames = ONE_SECOND, time = 1.0, pitch = 1.3, formants = true },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 1.5, pitch = 1.0, rate = 48000 },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 1.5, pitch = 1.0, rate = 96000 },
    .{ signal = .VOICE, frames = ONE_SECOND, time = 1.0, pitch = 1.4, rate = 22050, formants = true },
    .{ signal = .SILENCE, frames = ONE_SECOND, time = 2.0, pitch = 0.8 },
    // End of stream: shorter than one window, and exact multiples of the block size.
    .{ signal = .SINE_1000, frames = 1000, time = 2.0, pitch = 1.0 },
    .{ signal = .SINE_1000, frames = 1, time = 3.0, pitch = 1.0 },
    .{ signal = .SINE_1000, frames = 4096, time = 1.5, pitch = 1.0 },
    .{ signal = .CHORD, frames = 2048, time = 0.5, pitch = 1.0 },
    // The StaffPad class directly.
    .{ signal = .CHORD, frames = ONE_SECOND, time = 1.5, pitch = 1.0, mode = .CORE, block = 1024 },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 1.5, pitch = 1.0, mode = .CORE, block = 256 },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 1.5, pitch = 1.0, mode = .CORE, block = 64 },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 0.6, pitch = 0.7, mode = .CORE, block = 512 },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 0.6, pitch = 0.7, mode = .CORE, block = 512, imaging = false },
    .{ signal = .NOISE, frames = ONE_SECOND, time = 2.0, pitch = 1.0, mode = .CORE, fft_size = 1024, block = 128 },
    .{ signal = .NOISE, frames = ONE_SECOND, time = 2.0, pitch = 1.0, mode = .CORE, fft_size = 2048, block = 128 },
    .{ signal = .NOISE, frames = ONE_SECOND, time = 2.0, pitch = 1.0, mode = .CORE, fft_size = 512, block = 128 },
    .{ signal = .NOISE, frames = ONE_SECOND, time = 2.0, pitch = 1.0, mode = .CORE, fft_size = 256, block = 64 },
    .{ signal = .STEREO, frames = ONE_SECOND, time = 1.0, pitch = 1.0, mode = .CORE },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 1.0, pitch = 0.8, mode = .RESET },
    .{ signal = .STEREO, frames = ONE_SECOND, time = 1.5, pitch = 1.0, mode = .RESET },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 1.5, pitch = 1.0, mode = .DYNAMIC, time2 = 0.75, pitch2 = 1.0 },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 1.0, pitch = 1.25, mode = .DYNAMIC, time2 = 1.0, pitch2 = 0.75 },
    .{ signal = .STEREO, frames = ONE_SECOND, time = 0.8, pitch = 1.0, mode = .DYNAMIC, time2 = 2.0, pitch2 = 1.5 },
    .{ signal = .CHORD, frames = ONE_SECOND, time = 1.0, pitch = 1.5, mode = .PITCH_SHIFT, block = 512 },
    .{ signal = .STEREO, frames = ONE_SECOND, time = 1.0, pitch = 0.7, mode = .PITCH_SHIFT, block = 1024 },
];

// Runs a case through the port. Returns interleaved output; frees nothing, so run it under a pool or temporary storage.
run_case :: (c: Case, input: [] float32, channels: int) -> [] float32 {
    deinterleave :: (input: [] float32, channels: int) -> [] float32, [] float32 {
        if channels == 1 return input, .[];
        frames := input.count / 2;
        a := NewArray(frames, float32);
        b := NewArray(frames, float32);
        for i: 0..frames - 1 {
            a[i] = input[2 * i];
            b[i] = input[2 * i + 1];
        }
        return a, b;
    }
    left, right := deinterleave(input, channels);

    if c.mode == .STRETCH {
        if channels == 1 {
            out, error := stretch(left, c.time, c.pitch, c.rate, c.formants);
            assert(error == "", error);
            return out;
        }
        a, b, error := stretch(left, right, c.time, c.pitch, c.rate, c.formants);
        assert(error == "", error);
        out := NewArray(a.count * 2, float32);
        for i: 0..a.count - 1 {
            out[2 * i] = a[i];
            out[2 * i + 1] = b[i];
        }
        return out;
    }

    t: Time_And_Pitch;
    ok, error := init(*t, c.fft_size, channels, c.block, c.imaging);
    assert(ok, error);
    defer deinit(*t);
    frames := left.count;

    out: [..] float32;
    block_left := NewArray(c.block, float32);
    block_right := NewArray(c.block, float32);

    if c.mode == .PITCH_SHIFT {
        position := 0;
        while position + c.block <= frames {
            for i: 0..c.block - 1 {
                block_left[i] = left[position + i];
                if channels == 2 block_right[i] = right[position + i];
            }
            process_pitch_shift(*t, c.pitch, block_left, ifx channels == 2 then block_right else .[]);
            for i: 0..c.block - 1 {
                array_add(*out, block_left[i]);
                if channels == 2 array_add(*out, block_right[i]);
            }
            position += c.block;
        }
        return out;
    }

    set_factors(*t, c.time, c.pitch);
    run_core(*t, c, left, right, channels, block_left, block_right, *out, c.time2, c.pitch2);
    if c.mode == .RESET {
        out.count = 0;
        reset(*t);
        set_factors(*t, c.time, c.pitch);
        run_core(*t, c, left, right, channels, block_left, block_right, *out, 0, 0);
    }
    return out;
}

run_core :: (t: *Time_And_Pitch, c: Case, left: [] float32, right: [] float32, channels: int, block_left: [] float32, block_right: [] float32, out: *[..] float32, time2: float64, pitch2: float64) {
    frames := left.count;
    position := 0;
    changed := false;
    while position < frames {
        if time2 > 0 && !changed && position >= frames / 2 {
            set_factors(t, time2, pitch2);
            changed = true;
        }
        n := min(c.block, frames - position);
        view_left: [] float32 = .{ n, left.data + position };
        view_right: [] float32;
        if channels == 2 view_right = .{ n, right.data + position };
        feed(t, view_left, view_right);
        position += n;
        while available_output(t) > 0 {
            m := min(available_output(t), c.block);
            out_left: [] float32 = .{ m, block_left.data };
            out_right: [] float32;
            if channels == 2 out_right = .{ m, block_right.data };
            retrieve(t, out_left, out_right);
            for i: 0..m - 1 {
                array_add(out, block_left[i]);
                if channels == 2 array_add(out, block_right[i]);
            }
        }
    }
}

case_name :: (c: Case) -> string {
    builder: String_Builder;
    builder.allocator = temp;
    print_to_builder(*builder, "% %f time=% pitch=% %", c.signal, c.frames, c.time, c.pitch, c.mode);
    if c.formants print_to_builder(*builder, " formants");
    if c.rate != 44100 print_to_builder(*builder, " rate=%", c.rate);
    if c.mode != .STRETCH print_to_builder(*builder, " fft=% block=%", c.fft_size, c.block);
    if !c.imaging print_to_builder(*builder, " no-imaging");
    if c.mode == .DYNAMIC print_to_builder(*builder, " then=%/%", c.time2, c.pitch2);
    return builder_to_string(*builder,, temp);
}

// FNV-1a over the bits of a float32 array.
hash_samples :: (samples: [] float32) -> u64 {
    h: u64 = 0xcbf2_9ce4_8422_2325;
    for samples {
        bits := (cast(*u32) *it).*;
        h = (h ^ bits) * 0x0000_0100_0000_01b3;
    }
    return h;
}

rms :: (samples: [] float32) -> float64 {
    total: float64 = 0;
    for samples total += (cast(float64) it) * (cast(float64) it);
    if !samples.count return 0;
    return sqrt(total / cast(float64) samples.count);
}
