// SPDX-License-Identifier: GPL-2.0-or-later
// Properties that need no reference implementation.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "staffpad-timestretch";

mono :: (signal: Signal, frames := ONE_SECOND) -> [] float32 {
    out := make_signal(signal, frames);
    return out;
}

middle :: (samples: [] float32, skip := 8192) -> [] float32 {
    view := samples;
    view.data += skip;
    view.count -= 2 * skip;
    return view;
}

// Frequency from interpolated rising zero crossings: the average period across the whole view.
measure_frequency :: (samples: [] float32, rate := 44100) -> float64 {
    first: float64 = -1;
    last: float64 = 0;
    crossings := 0;
    for i: 1..samples.count - 1 {
        a := samples[i - 1];
        b := samples[i];
        if a < 0 && b >= 0 {
            where := (cast(float64) i - 1) + (cast(float64) -a) / (cast(float64) b - a);
            if first < 0 first = where;
            last = where;
            crossings += 1;
        }
    }
    assert(crossings > 1);
    return (cast(float64) crossings - 1) * (cast(float64) rate) / (last - first);
}

finite :: (samples: [] float32) -> bool {
    for samples if !(it == it) || it > 1.0e6 || it < -1.0e6 return false;
    return true;
}

output_length_matches_the_ratio :: (t: *Test) {
    auto_release_temp();
    input := mono(.CHORD, 20000,, temp);
    for ratio: float64.[0.25, 0.5, 0.75, 1, 1.0000001, 1.3333, 1.5, 2, 4, 8] {
        for pitch: float64.[0.75, 1, 1.5] {
            out, error := stretch(input, ratio, pitch,, temp);
            expect_equal(error, "");
            expect_equal(out.count, output_frames(input.count, ratio));
        }
    }
    // Lengths that aren't whole numbers round to nearest.
    expect_equal(output_frames(3, 1.5), 5);
    expect_equal(output_frames(5, 0.5), 3);
    expect_equal(output_frames(0, 2), 0);
    out, error := stretch(.[], 2.0,, temp);
    expect_equal(error, "");
    expect_equal(out.count, 0);
} @test

sine_frequency_is_preserved :: (t: *Test) {
    auto_release_temp();
    for frequency: float64.[220, 440, 1000, 3000] {
        input := NewArray(ONE_SECOND, float32,, temp);
        for *input it.* = cast(float32) (0.5 * sine(TAU64 * frequency * (cast(float64) it_index) / ONE_SECOND));
        for ratio: float64.[0.5, 0.75, 1.5, 2, 4] {
            out := stretch(input, ratio,, temp);
            measured := measure_frequency(middle(out));
            if !assert_that(abs(measured - frequency), less_than(0.001 * frequency)) print("%Hz at ratio % measured %\n", frequency, ratio, measured);
        }
    }
} @test

pitch_shifts_by_the_factor :: (t: *Test) {
    auto_release_temp();
    input := mono(.SINE_1000,, temp);
    for pitch: float64.[0.5, 0.75, 1.25, 1.5, 2] {
        for ratio: float64.[0.75, 1, 1.5] {
            out := stretch(input, ratio, pitch,, temp);
            measured := measure_frequency(middle(out));
            if !assert_that(abs(measured - 1000 * pitch), less_than(1 * pitch)) print("pitch % ratio % measured %\n", pitch, ratio, measured);
        }
    }
} @test

energy_is_about_right :: (t: *Test) {
    auto_release_temp();
    // In decibels relative to the input, away from the ends. Limits come from measuring this implementation and the
    // reference, which agree: a phase vocoder keeps level closely on tones and loses some on noise.
    Limit :: struct {
        signal: Signal;
        lowest: float64;
        highest: float64;
    };
    for Limit.[.{ .SINE_1000, -0.6, 0.6 }, .{ .CHORD, -1.5, 1.5 }, .{ .CHIRP, -3, 1.5 }, .{ .NOISE, -5, 1 }] {
        input := mono(it.signal,, temp);
        before := rms(input);
        for ratio: float64.[0.5, 0.8, 1.5, 2, 4] {
            out := stretch(input, ratio,, temp);
            db := 20 * log(rms(middle(out)) / before) / log(cast(float64) 10);
            if !assert_that(db, at_least(it.lowest)) || !assert_that(db, at_most(it.highest)) print("% at ratio %: % dB\n", it.signal, ratio, db);
        }
    }
} @test

ratio_of_one_is_a_copy :: (t: *Test) {
    auto_release_temp();
    input := mono(.NOISE, 10000,, temp);
    for ratio: float64.[1, 1.0000005, 0.9999995] {
        out := stretch(input, ratio,, temp);
        expect_equal(out.count, input.count);
        same := true;
        for i: 0..min(out.count, input.count) - 1 if out[i] != input[i] same = false;
        expect(same, tprint("ratio % should copy the samples", ratio));
    }
} @test

ratio_just_off_one_pads_with_silence :: (t: *Test) {
    input := NewArray(2000000, float32,, temp);
    for *input it.* = 0.25;
    out := stretch(input, 1.0000009,, temp);
    expect_equal(out.count, 2000002);
    expect_equal(out[1999999], 0.25);
    expect_equal(out[2000000], 0.0);
    expect_equal(out[2000001], 0.0);
} @test

the_ends_of_the_ratio_range_work :: (t: *Test) {
    auto_release_temp();
    input := mono(.CHORD, 64,, temp);
    out, error := stretch(input, 1024.0,, temp);
    expect_equal(error, "");
    expect_equal(out.count, 64 * 1024);
    expect(finite(out));
    longer := mono(.CHORD, 44100,, temp);
    out, error = stretch(longer, 1.0 / 1024.0,, temp);
    expect_equal(error, "");
    expect_equal(out.count, 43);
    expect(finite(out));
} @test

core_at_ratio_one_returns_the_input_delayed :: (t: *Test) {
    auto_release_temp();
    // Without a stretch upstream skips the FFT, leaving plain overlap-add of the squared window and a fixed delay. Its
    // normalization curve x / (x * x + 1 / 16), meeting a window sum of 1, leaves a gain of 16 / 17.
    input := mono(.CHORD,, temp);
    s: Time_And_Pitch;
    init(*s);
    defer deinit(*s);
    set_factors(*s, 1, 1);
    out: [..] float32;
    out.allocator = temp;
    block := NewArray(1024, float32,, temp);
    position := 0;
    while position < input.count {
        n := min(1024, input.count - position);
        feed(*s, .{ n, input.data + position });
        position += n;
        while available_output(*s) > 0 {
            m := min(available_output(*s), 1024);
            retrieve(*s, .{ m, block.data });
            for i: 0..m - 1 array_add(*out, block[i]);
        }
    }
    delay := latency_samples(*s) + 1; // found by searching; the nominal figure is one short for this feed pattern
    worst: float64 = 0;
    for i: 8192..out.count - 8192 worst = max_or_nan(worst, abs(cast(float64) out[i] - (16.0 / 17.0) * cast(float64) input[i - delay]));
    if !assert_that(worst, less_than(1.0e-5)) print("worst %\n", worst);
} @test

nothing_blows_up :: (t: *Test) {
    auto_release_temp();
    FRAMES :: 6000;
    square := NewArray(FRAMES, float32,, temp);
    for *square it.* = ifx (it_index / 50) % 2 then -1.0 else 1.0;
    tiny := NewArray(FRAMES, float32,, temp);
    denormal_bits: u32 = 0x0001_0000;
    denormal := (cast(*float32) *denormal_bits).*;
    for *tiny it.* = denormal * ((cast(float32) (it_index % 3)) - 1);
    step := NewArray(FRAMES, float32,, temp);
    for *step it.* = ifx it_index > 3000 then 1.0 else 0;

    check :: (input: [] float32, label: string) #expand {
        for ratio: float64.[0.0625, 0.5, 1.5, 16] {
            for pitch: float64.[0.5, 1, 2] {
                for formants: bool.[false, true] {
                    out, error := stretch(input, ratio, pitch, preserve_formants = formants,, temp);
                    expect_equal(error, "");
                    expect(finite(out), tprint("% at ratio % pitch % formants %", label, ratio, pitch, formants));
                }
            }
        }
    }
    check(square, "square");
    check(tiny, "denormals");
    check(step, "step");
    check(mono(.SILENCE, FRAMES,, temp), "silence");
    check(mono(.IMPULSES, FRAMES,, temp), "impulses");
    check(mono(.NOISE, FRAMES,, temp), "noise");
} @test

// Divides `input` into blocks of `size`, pushing and pulling with blocks of `out_size`.
stream :: (input: [] float32, right_input: [] float32, ratio: float64, pitch: float64, formants: bool, size: int, out_size: int) -> [] float32, [] float32 {
    s: Stretcher;
    ok, error := init(*s, ifx right_input.count then 2 else 1, ratio, pitch, preserve_formants = formants);
    assert(ok, error);
    defer deinit(*s);

    out_left: [..] float32;
    out_right: [..] float32;
    block_left := NewArray(out_size, float32);
    block_right := NewArray(out_size, float32);
    drain :: () #expand {
        while true {
            n := pull(*s, block_left, block_right);
            if !n break;
            for i: 0..n - 1 {
                array_add(*out_left, block_left[i]);
                if right_input.count array_add(*out_right, block_right[i]);
            }
        }
    }
    position := 0;
    while position < input.count {
        n := min(size, input.count - position);
        left: [] float32 = .{ n, input.data + position };
        right: [] float32;
        if right_input.count right = .{ n, right_input.data + position };
        while left.count {
            consumed := push(*s, left, right);
            left.data += consumed;
            left.count -= consumed;
            if right.count {
                right.data += consumed;
                right.count -= consumed;
            }
            drain();
        }
        position += n;
    }
    finish(*s);
    drain();
    return out_left, out_right;
}

same_bits :: (a: [] float32, b: [] float32) -> bool {
    if a.count != b.count return false;
    for i: 0..a.count - 1 {
        if (cast(*u32) *a[i]).* != (cast(*u32) *b[i]).* return false;
    }
    return true;
}

streaming_matches_offline_exactly :: (t: *Test) {
    auto_release_temp();
    push_allocator(temp);
    mono_input := mono(.CHORD, 30000);
    interleaved := make_signal(.STEREO, 30000);
    in_left := NewArray(30000, float32);
    in_right := NewArray(30000, float32);
    for i: 0..29999 {
        in_left[i] = interleaved[2 * i];
        in_right[i] = interleaved[2 * i + 1];
    }

    Setting :: struct {
        ratio: float64;
        pitch: float64;
        formants: bool;
    };
    for setting: Setting.[.{ 1.5, 1, false }, .{ 0.6, 1, false }, .{ 1, 0.75, false }, .{ 0.8, 1.3, false }, .{ 1, 1.4, true }, .{ 1, 1, false }] {
        offline := stretch(mono_input, setting.ratio, setting.pitch, preserve_formants = setting.formants);
        offline_left, offline_right := stretch(in_left, in_right, setting.ratio, setting.pitch, preserve_formants = setting.formants);
        for size: int.[1, 7, 64, 1000, 1024, 1025, 5000] {
            for out_size: int.[1, 300, 4096] {
                if size == 1 && out_size == 1 continue; // adds nothing for the time it takes
                a := stream(mono_input, .[], setting.ratio, setting.pitch, setting.formants, size, out_size);
                expect(same_bits(a, offline), tprint("mono % blocks % / %", setting, size, out_size));
                b, c := stream(in_left, in_right, setting.ratio, setting.pitch, setting.formants, size, out_size);
                expect(same_bits(b, offline_left) && same_bits(c, offline_right), tprint("stereo % blocks % / %", setting, size, out_size));
            }
        }
    }
} @test

// Upstream fixes the hop sizes per feed, so its own feed size changes how they round when a feed crosses a hop. It's
// small: this bounds the effect, using the same measure on the reference shows the same.
core_feed_size_changes_little :: (t: *Test) {
    auto_release_temp();
    push_allocator(temp);
    input, channels := make_signal(.CHORD, ONE_SECOND);
    c: Case;
    c.signal = .CHORD;
    c.frames = ONE_SECOND;
    c.time = 1.5;
    c.pitch = 1;
    c.mode = .CORE;
    c.block = 1024;
    reference := run_case(c, input, channels);
    for block: int.[64, 128, 256, 512] {
        c.block = block;
        other := run_case(c, input, channels);
        expect(abs(other.count - reference.count) <= block, tprint("block %: % vs %", block, other.count, reference.count));
        difference := abs(rms(middle(other)) - rms(middle(reference)));
        if !assert_that(difference, less_than(0.002)) print("block %: RMS moved %\n", block, difference);
    }
} @test

identical_channels_stay_identical :: (t: *Test) {
    auto_release_temp();
    push_allocator(temp);
    input := mono(.CHORD, 30000);
    for setting: float64.[1.5, 0.7] {
        left, right := stretch(input, input, setting);
        expect(same_bits(left, right), tprint("ratio %", setting));
        // With no side signal, stereo is the mono path.
        single := stretch(input, setting);
        worst: float64 = 0;
        for i: 0..single.count - 1 worst = max_or_nan(worst, abs(cast(float64) left[i] - single[i]));
        if !assert_that(worst, less_than(1.0e-6)) print("ratio %: mono and stereo differ by %\n", setting, worst);
    }
} @test

// The phase between channels of one tone, by correlating with a quadrature reference.
channel_phase :: (left: [] float32, right: [] float32, frequency: float64) -> float64 {
    w := TAU64 * frequency / ONE_SECOND;
    a_re: float64;
    a_im: float64;
    b_re: float64;
    b_im: float64;
    for i: 0..left.count - 1 {
        x := w * cast(float64) i;
        c := sine(x + PI64 / 2);
        s := sine(x);
        a_re += left[i] * c;
        a_im += left[i] * s;
        b_re += right[i] * c;
        b_im += right[i] * s;
    }
    return atan2(b_im * a_re - b_re * a_im, b_re * a_re + b_im * a_im);
}

// Channels stay locked: the phase between them holds steady all the way through. The value it holds isn't the input's,
// because the first hop builds phases up from bin 0 separately for mid and side. The reference does the same.
phase_between_channels_is_steady :: (t: *Test) {
    auto_release_temp();
    push_allocator(temp);
    FREQUENCY :: 440.0;
    w := TAU64 * FREQUENCY / ONE_SECOND;
    left := NewArray(ONE_SECOND, float32);
    right := NewArray(ONE_SECOND, float32);
    OFFSET :: 1.1;
    for i: 0..ONE_SECOND - 1 {
        left[i] = cast(float32) (0.5 * sine(w * cast(float64) i));
        right[i] = cast(float32) (0.3 * sine(w * cast(float64) i - OFFSET));
    }
    for ratio: float64.[0.6, 1.5, 3] {
        out_left, out_right := stretch(left, right, ratio);
        quarter := out_left.count / 4;
        part :: (samples: [] float32, start: int, count: int) -> [] float32 {
            return .{ count, samples.data + start };
        }
        early := channel_phase(part(out_left, quarter, quarter), part(out_right, quarter, quarter), FREQUENCY);
        late := channel_phase(part(out_left, 2 * quarter, quarter), part(out_right, 2 * quarter, quarter), FREQUENCY);
        if !assert_that(abs(early - late), less_than(0.02)) print("ratio %: % drifted to %\n", ratio, early, late);
    }
} @test

clicks_land_in_the_right_place :: (t: *Test) {
    auto_release_temp();
    push_allocator(temp);
    // The algorithm has no separate transient detector: phase locking keeps clicks fairly coherent, smeared across a
    // window. So a click's energy centre should still land close to `position * ratio`.
    input := NewArray(ONE_SECOND, float32);
    input[22050] = 0.9;
    for ratio: float64.[0.5, 1.5, 2] {
        out := stretch(input, ratio);
        weighted: float64 = 0;
        total: float64 = 0;
        for out {
            e := (cast(float64) it) * (cast(float64) it);
            weighted += e * cast(float64) it_index;
            total += e;
        }
        centre := weighted / total;
        expected := 22050 * ratio;
        if !assert_that(abs(centre - expected), less_than(512)) print("ratio %: centre %, expected %\n", ratio, centre, expected);
    }
} @test

reset_starts_over :: (t: *Test) {
    auto_release_temp();
    push_allocator(temp);
    input := mono(.CHORD, 30000);
    offline := stretch(input, 1.5);
    run :: (s: *Stretcher, input: [] float32) -> [] float32 {
        out: [..] float32;
        block: [512] float32;
        remaining := input;
        while remaining.count {
            consumed := push(s, remaining);
            remaining.data += consumed;
            remaining.count -= consumed;
            while true {
                n := pull(s, block);
                if !n break;
                for i: 0..n - 1 array_add(*out, block[i]);
            }
        }
        finish(s);
        while true {
            n := pull(s, block);
            if !n break;
            for i: 0..n - 1 array_add(*out, block[i]);
        }
        return out;
    }
    s: Stretcher;
    init(*s, ratio = 1.5);
    defer deinit(*s);
    expect(same_bits(run(*s, input), offline), "first run");
    reset(*s);
    expect(same_bits(run(*s, input), offline), "after reset");
} @test

ratio_can_change_while_streaming :: (t: *Test) {
    auto_release_temp();
    push_allocator(temp);
    input := mono(.SINE_1000);
    s: Stretcher;
    ok, error := init(*s, ratio = 1);
    expect(ok, error);
    defer deinit(*s);
    half: [] float32 = .{ input.count / 2, input.data };
    other_half: [] float32 = .{ input.count - input.count / 2, input.data + input.count / 2 };
    out: [..] float32;
    block: [700] float32;
    run_through :: (part: [] float32) #expand {
        remaining := part;
        while remaining.count {
            consumed := push(*s, remaining);
            remaining.data += consumed;
            remaining.count -= consumed;
            while true {
                n := pull(*s, block);
                if !n break;
                for i: 0..n - 1 array_add(*out, block[i]);
            }
        }
    }
    run_through(half);
    ok, error = set_ratio(*s, 2, 1.5); // from the copying path into stretching
    expect(ok, error);
    run_through(other_half);
    finish(*s);
    while true {
        n := pull(*s, block);
        if !n break;
        for i: 0..n - 1 array_add(*out, block[i]);
    }
    expect(finite(out), "finite");
    expect(abs(out.count - (input.count / 2 + (input.count - input.count / 2) * 2)) <= 1, tprint("frames %", out.count));
    tail: [] float32 = .{ ONE_SECOND / 2, out.data + out.count - ONE_SECOND / 2 - 8192 };
    if !assert_that(abs(measure_frequency(tail) - 1500), less_than(2)) print("frequency %\n", measure_frequency(tail));
} @test

bad_arguments_give_errors :: (t: *Test) {
    auto_release_temp();
    push_allocator(temp);
    input := mono(.SINE_1000, 1000);
    wrong :: (expression: Code) #expand {
        out, error := #insert expression;
        expect(error != "", "expected an error");
        expect_equal(out.count, 0);
    }
    wrong(#code stretch(input, 0.0));
    wrong(#code stretch(input, -1.0));
    wrong(#code stretch(input, 1.5, pitch = 0.0));
    wrong(#code stretch(input, 1.5, pitch = 100.0));
    wrong(#code stretch(input, 100000.0));
    wrong(#code stretch(input, 1.0e-5));
    wrong(#code stretch(input, 1.5, sample_rate = 0));
    wrong(#code stretch(input, 1.5, fft_size = 1000));
    wrong(#code stretch(input, 1.5, fft_size = 16));
    wrong(#code stretch(input, 1.5, fft_size = (1 << 21)));
    infinity: float64 = FLOAT64_INFINITY;
    nan := infinity - infinity;
    wrong(#code stretch(input, infinity));
    wrong(#code stretch(input, nan));

    left, right, error := stretch(input, .[], 1.5);
    expect(error != "");
    s: Stretcher;
    ok: bool;
    ok, error = init(*s, channels = 3);
    expect(!ok && error != "");
    deinit(*s); // safe after a failed init
    ok, error = init(*s, ratio = 1.5);
    expect(ok, error);
    ok, error = set_ratio(*s, -1);
    expect(!ok && error != "");
    deinit(*s);
    deinit(*s); // and twice
} @test

// Counts what passes through context.allocator, to show nothing leaks.
Counts :: struct {
    allocations: int;
    frees: int;
    live_bytes: int;
    fallback: Allocator;
}

counting_allocator :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, allocator_data: *void) -> *void {
    counts := cast(*Counts) allocator_data;
    if mode == .ALLOCATE counts.allocations += 1;
    if mode == .FREE counts.frees += 1;
    if mode == .RESIZE && !old_memory counts.allocations += 1;
    if mode == .ALLOCATE || mode == .RESIZE counts.live_bytes += size - old_size;
    if mode == .FREE counts.live_bytes -= old_size;
    return counts.fallback.proc(mode, size, old_size, old_memory, counts.fallback.data);
}

leak_check :: (t: *Test, body: Code) #expand {
    counts: Counts;
    counts.fallback = context.allocator;
    {
        push_allocator(.{ counting_allocator, *counts });
        #insert body;
    }
    expect_equal(counts.allocations, counts.frees, "allocations and frees should balance");
    expect(counts.allocations > 0, "should have used the allocator");
}

uses_context_allocator_and_leaks_nothing :: (t: *Test) {
    input := mono(.CHORD, 20000);
    defer array_free(input);
    interleaved_left := mono(.SINE_1000, 20000);
    defer array_free(interleaved_left);

    leak_check(t, #code {
        out := stretch(input, 1.5, 1.2, preserve_formants = true);
        array_free(out);
    });
    leak_check(t, #code {
        a, b := stretch(input, interleaved_left, 0.8);
        array_free(a);
        array_free(b);
    });
    leak_check(t, #code {
        s: Stretcher;
        init(*s, channels = 1, ratio = 2);
        defer deinit(*s);
        deinit(*s);
    });
    leak_check(t, #code {
        s: Time_And_Pitch;
        init(*s, 1024, 2, 512, true, 44100);
        deinit(*s);
    });
    // Failures leave nothing behind, and nothing's allocated while streaming.
    leak_check(t, #code {
        s: Stretcher;
        ok := init(*s, ratio = 1.5);
        a, error := stretch(input, -1.0);
        assert(error != "");
        deinit(*s);
    });
    counts: Counts;
    counts.fallback = context.allocator;
    s: Stretcher;
    {
        push_allocator(.{ counting_allocator, *counts });
        init(*s, ratio = 1.5, preserve_formants = true, pitch = 1.25);
    }
    after_init := counts.allocations;
    {
        push_allocator(.{ counting_allocator, *counts });
        block: [333] float32;
        remaining := input;
        while remaining.count {
            consumed := push(*s, remaining);
            remaining.data += consumed;
            remaining.count -= consumed;
            while pull(*s, block) {}
        }
        finish(*s);
        while pull(*s, block) {}
    }
    expect_equal(counts.allocations, after_init, "streaming should not allocate");
    deinit(*s);
} @test

// Stretches at compile time, in the interpreter, with the same bits as at run time.
compile_time_hash :: () -> u64 {
    auto_release_temp();
    input := make_signal(.CHORD, 6000,, temp);
    out := stretch(input, 1.5, 0.9,, temp);
    return hash_samples(out);
}

COMPILE_TIME_HASH :: #run compile_time_hash();

stretches_at_compile_time_with_the_same_result :: (t: *Test) {
    expect_equal(COMPILE_TIME_HASH, compile_time_hash());
} @test

// Pitch changed every few samples, as automation in a real-time pitch shifter does. Lowering the latency this way
// can leave the stretcher with output the count doesn't let `pull` give; before `push` dropped it, push and pull
// then both refused forever (with this seed, at about 14000 samples). Every call must take input or give output,
// and the output must still come to the input's length at the end.
streaming_survives_fast_pitch_changes :: (t: *Test) {
    s: Stretcher;
    ok := init(*s, 2, 1.0, 1.0, 48000, preserve_formants = true, fft_size = 4096);
    assert(ok);
    defer deinit(*s);
    x: u64 = 10;
    random :: (x: *u64) -> float64 {
        x.* = x.* * 6364136223846793005 + 1442695040888963407;
        return (cast(float64) (x.* >> 11)) / (cast(float64) (1 << 53));
    }
    block: [64] float32;
    out_left: [4096] float32;
    out_right: [4096] float32;
    pushed, pulled := 0, 0;
    stalls := 0;
    while pushed < 100000 {
        if random(*x) < 0.3 set_ratio(*s, 1.0, pow(2.0, (random(*x) * 26 - 13) / 12));
        n := 1 + cast(int) (random(*x) * 63);
        for i: 0..n - 1 block[i] = cast(float32) sin(0.01 * (pushed + i));
        left: [] float32 = .{n, block.data};
        while left.count {
            consumed := push(*s, left, left);
            left.data += consumed;
            left.count -= consumed;
            pushed += consumed;
            got := 0;
            while true {
                k := pull(*s, out_left, out_right);
                if !k break;
                got += k;
            }
            pulled += got;
            if !consumed && !got { stalls += 1; break; }
        }
        if stalls break;
    }
    expect_equal(stalls, 0);
    finish(*s);
    while true {
        k := pull(*s, out_left, out_right);
        if !k break;
        pulled += k;
    }
    expect_equal(pulled, pushed);
} @test
