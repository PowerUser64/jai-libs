// The planar (split-channel) layout: one slice per channel must give exactly the samples the interleaved layout gives
// for the same input, one-shot and streaming, and a known tone per channel must come out as the analytic one.
// make_noise, same and data_type are in streaming.jai; make_sine and fit_sine in signal.jai; level_db in testkit.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "soxr";
#import "testkit";

// The channels of interleaved `samples`, each from `context.allocator`.
split :: (samples: [] $T, channels: int) -> [][] T {
    frames := samples.count / channels;
    result := NewArray(channels, [] T);
    for *channel, c: result {
        channel.* = NewArray(frames, T);
        for n: 0..frames - 1 channel.*[n] = samples[n * channels + c];
    }
    return result;
}

free_split :: (channels: [][] $T) {
    for channels array_free(it);
    array_free(channels);
}

// True if planar `channels` hold exactly the samples of interleaved `samples`.
same_as_interleaved :: (channels: [][] $T, samples: [] T) -> bool {
    if !channels.count return false;
    frames := channels[0].count;
    if frames * channels.count != samples.count return false;
    for c, ci: channels {
        if c.count != frames return false;
        for c if it != samples[it_index * channels.count + ci] return false;
    }
    return true;
}

check_one_shot :: (t: *Test, $T: Type, from: float64, to: float64, channels: int, quality: Soxr_Quality, phase := Soxr_Phase.LINEAR) {
    interleaved := make_noise(T, 5001, channels, seed = cast(u32) (channels * 7 + 3));
    defer array_free(interleaved);
    planar := split(interleaved, channels);
    defer free_split(planar);

    want, error := resample(interleaved, from, to, channels, quality, phase);
    defer array_free(want);
    expect_equal(error, "");
    got, planar_error := resample(planar, from, to, quality, phase);
    defer array_free(got);
    expect_equal(planar_error, "");
    label := tprint("% % % % -> % x%", T, quality, phase, from, to, channels);
    expect(same_as_interleaved(planar, interleaved), tprint("%: resample changed its input", label));
    expect_equal(got.count, channels, label);
    expect(same_as_interleaved(got, want), tprint("%: planar gave % frames per channel, not the interleaved % samples' frames, sample for sample", label, ifx got.count then got[0].count else -1, want.count));
}

planar_one_shot_equals_interleaved :: (t: *Test) {
    check_one_shot(t, float32, 44100, 48000, 1, .HIGH);
    check_one_shot(t, float32, 48000, 44100, 2, .HIGH);
    check_one_shot(t, float64, 48000, 16000, 3, .VERY_HIGH);
    check_one_shot(t, float32, 22050, 44100, 5, .LOW);
    check_one_shot(t, s16, 44100, 32000, 2, .MEDIUM);
    check_one_shot(t, s32, 8000, 48000, 2, .BITS_24);
    check_one_shot(t, float32, 44100, 48000, 2, .QUICK);
    check_one_shot(t, float32, 44100, 22050, 2, .HIGH, .MINIMUM);
    check_one_shot(t, float64, 96000, 44100, 40, .HIGH); // more channels than the module keeps on the stack
} @test

// Streaming in odd pieces, through fixed buffers and by appending, gives the interleaved one-shot samples too.
check_planar_pieces :: (t: *Test, $T: Type, from: float64, to: float64, channels: int, quality: Soxr_Quality) {
    interleaved := make_noise(T, 12000, channels);
    defer array_free(interleaved);
    planar := split(interleaved, channels);
    defer free_split(planar);
    whole, error := resample(interleaved, from, to, channels, quality);
    defer array_free(whole);
    expect_equal(error, "");

    options: Soxr_Options;
    options.quality = quality;
    options.input_type = data_type(T);
    options.output_type = options.input_type;
    options.dither = false;
    options.planar = true;
    label := tprint("% % % -> % x%", T, quality, from, to, channels);

    // Appending, in odd pieces.
    {
        r:, error = open_resampler(from, to, channels, options);
        defer close(*r);
        expect_equal(error, "");
        out := NewArray(channels, [..] T);
        defer {
            for out array_free(it);
            array_free(out);
        }
        pieces := NewArray(channels, [] T);
        defer array_free(pieces);
        used := 0;
        k := 0;
        frames := planar[0].count;
        while used < frames {
            n := min(frames - used, BLOCKS[k % BLOCKS.count]);
            k += 1;
            for *pieces it.* = array_view(planar[it_index], used, n);
            expect_equal(process(*r, pieces, out), "");
            used += n;
        }
        expect_equal(flush(*r, out), "");
        views := NewArray(channels, [] T);
        defer array_free(views);
        for out views[it_index] = it;
        expect(same_as_interleaved(views, whole), tprint("%: appending in pieces differs from the interleaved one-shot", label));
    }

    // Fixed buffers of odd sizes, as a real-time thread would use.
    {
        r:, error = open_resampler(from, to, channels, options);
        defer close(*r);
        expect_equal(error, "");
        out := NewArray(channels, [..] T);
        defer {
            for out array_free(it);
            array_free(out);
        }
        buffers := NewArray(channels, [] T);
        defer {
            for buffers array_free(it);
            array_free(buffers);
        }
        for *buffers it.* = NewArray(997, T);
        pieces := NewArray(channels, [] T);
        defer array_free(pieces);
        rooms := NewArray(channels, [] T);
        defer array_free(rooms);
        used := 0;
        k := 0;
        calls := 0;
        frames := planar[0].count;
        while used < frames && calls < 1_000_000 {
            calls += 1;
            n := min(frames - used, BLOCKS[k % BLOCKS.count]);
            room := min(BLOCKS[(k + 3) % BLOCKS.count], 997);
            k += 1;
            for *pieces it.* = array_view(planar[it_index], used, n);
            for *rooms it.* = array_view(buffers[it_index], 0, room);
            written, taken, error := process(*r, pieces, rooms);
            expect_equal(error, "");
            for out array_add(*out[it_index], ..array_view(buffers[it_index], 0, written));
            used += taken;
        }
        while calls < 1_000_000 {
            calls += 1;
            for *rooms it.* = array_view(buffers[it_index], 0, 13);
            written, error := flush(*r, rooms);
            expect_equal(error, "");
            if !written break;
            for out array_add(*out[it_index], ..array_view(buffers[it_index], 0, written));
        }
        views := NewArray(channels, [] T);
        defer array_free(views);
        for out views[it_index] = it;
        expect(same_as_interleaved(views, whole), tprint("%: fixed buffers differ from the interleaved one-shot", label));
    }
}

planar_streaming_equals_interleaved :: (t: *Test) {
    check_planar_pieces(t, float32, 44100, 48000, 2, .HIGH);
    check_planar_pieces(t, float64, 48000, 16000, 3, .VERY_HIGH);
    check_planar_pieces(t, s16, 44100, 32000, 2, .MEDIUM);
    check_planar_pieces(t, s32, 8000, 48000, 1, .BITS_24);
    check_planar_pieces(t, float32, 22050, 44100, 36, .LOW);
} @test

// A variable-rate resampler gives the same samples in either layout, gliding included.
planar_variable_rate_equals_interleaved :: (t: *Test) {
    interleaved := make_noise(float32, 8000, 2);
    defer array_free(interleaved);
    planar := split(interleaved, 2);
    defer free_split(planar);

    run :: (planar: bool, interleaved: [] float32, channels: [][] float32) -> [..] float32, [2][..] float32 {
        options: Soxr_Options;
        options.planar = planar;
        r, error := open_variable_resampler(max_io_ratio = 4, channels = 2, options);
        defer close(*r);
        assert(error == "", error);
        out: [..] float32;
        split_out: [2][..] float32;
        half := interleaved.count / 4;
        if planar {
            first := ([] float32).[array_view(channels[0], 0, half), array_view(channels[1], 0, half)];
            assert(process(*r, first, split_out) == "");
            assert(set_io_ratio(*r, 2.5, glide_frames = 1000) == "");
            second := ([] float32).[array_view(channels[0], half, channels[0].count - half), array_view(channels[1], half, channels[1].count - half)];
            assert(process(*r, second, split_out) == "");
            assert(flush(*r, split_out) == "");
        } else {
            assert(process(*r, array_view(interleaved, 0, half * 2), *out) == "");
            assert(set_io_ratio(*r, 2.5, glide_frames = 1000) == "");
            assert(process(*r, array_view(interleaved, half * 2, interleaved.count - half * 2), *out) == "");
            assert(flush(*r, *out) == "");
        }
        return out, split_out;
    }
    want, _ := run(false, interleaved, planar);
    defer array_free(want);
    _, got := run(true, interleaved, planar);
    defer for got array_free(it);
    expect(want.count > 0);
    views := ([] float32).[got[0], got[1]];
    expect(same_as_interleaved(views, want), tprint("planar variable rate: % and % frames, interleaved % samples", got[0].count, got[1].count, want.count));
} @test

// A 1 kHz tone on the left and 3 kHz on the right, 44.1 -> 48 kHz: each channel is its own sine at the new rate, with
// the amplitude and phase it went in with, and nothing of the other channel in it.
planar_tones_come_out_as_the_analytic_sines :: (t: *Test) {
    FROM :: 44100.0;
    TO :: 48000.0;
    left := make_sine(float32, 44100, 1000, FROM, amplitude = 0.5);
    defer array_free(left);
    right := make_sine(float32, 44100, 3000, FROM, amplitude = 0.25);
    defer array_free(right);

    out, error := resample(([] float32).[left, right], FROM, TO);
    defer array_free(out);
    expect_equal(error, "");
    expect_equal(out.count, 2);
    expect_equal(out[0].count, 48000);
    expect_equal(out[1].count, 48000);

    // Away from the edges, where the filter sees silence beyond the input, over 900 periods of 1 kHz at 48 kHz, so that
    // the two tones are orthogonal there.
    l := fit_sine(out[0], 1000, TO, 2400, 45600);
    expect_near(l.amplitude, 0.5, 0.0005);
    expect_near(l.phase, 0, 0.0001);
    if !assert_that(l.residual, less_than(0.5 * pow(10, -110 / 20.0))) print("left: residual % (% dB)\n", l.residual, level_db(l.residual / 0.5));
    r := fit_sine(out[1], 3000, TO, 2400, 45600);
    expect_near(r.amplitude, 0.25, 0.00025);
    expect_near(r.phase, 0, 0.0001);
    if !assert_that(r.residual, less_than(0.25 * pow(10, -110 / 20.0))) print("right: residual % (% dB)\n", r.residual, level_db(r.residual / 0.25));
    // No crosstalk: the left channel has no 3 kHz in it.
    cross := fit_sine(out[0], 3000, TO, 2400, 45600);
    if !assert_that(cross.amplitude, less_than(1.0e-6)) print("3 kHz on the left at %\n", cross.amplitude);
} @test

planar_errors :: (t: *Test) {
    mono: [100] float32;
    left: [100] float32;
    short: [50] float32;

    _, uneven := resample(([] float32).[left, short], 48000, 44100);
    expect_equal(uneven, "soxr.resample: channel 1 has 50 samples, and channel 0 has 100");
    none: [][] float32;
    _, empty := resample(none, 48000, 44100);
    expect_equal(empty, "soxr.resample: channels must be from 1 to 65536, not 0");
    _, rate := resample(([] float32).[left], 0, 44100);
    expect_equal(rate, "soxr.resample: the input rate must be positive and finite, not 0");

    // Layouts must match what the resampler was opened with.
    interleaved, error := open_resampler(48000, 44100, channels = 2);
    defer close(*interleaved);
    expect_equal(error, "");
    out: [2][..] float32;
    defer for out array_free(it);
    expect_equal(process(*interleaved, ([] float32).[left, left], out), "soxr.process: the resampler takes interleaved samples; open it with Soxr_Options.planar for one slice per channel");
    expect_equal(flush(*interleaved, out), "soxr.flush: the resampler takes interleaved samples; open it with Soxr_Options.planar for one slice per channel");

    options: Soxr_Options;
    options.planar = true;
    planar:, error = open_resampler(48000, 44100, channels = 2, options);
    defer close(*planar);
    expect_equal(error, "");
    flat: [..] float32;
    defer array_free(flat);
    expect_equal(process(*planar, mono, *flat), "soxr.process: the resampler is planar; give it one slice per channel");
    buffer: [10] float32;
    _, _, flat_error := process(*planar, mono, buffer);
    expect_equal(flat_error, "soxr.process: the resampler is planar; give it one slice per channel");
    expect_equal(flush(*planar, *flat), "soxr.flush: the resampler is planar; give it one slice per channel");

    // Channel counts and lengths.
    expect_equal(process(*planar, ([] float32).[left], out), "soxr.process: 1 input channels, for a resampler of 2");
    three: [3][..] float32;
    expect_equal(process(*planar, ([] float32).[left, left], three), "soxr.process: 3 output channels, for a resampler of 2");
    expect_equal(process(*planar, ([] float32).[left, short], out), "soxr.process: input channel 1 has 50 samples, and channel 0 has 100");
    _, _, room_error := process(*planar, ([] float32).[left, left], ([] float32).[buffer, short]);
    expect_equal(room_error, "soxr.process: output channel 1 has room for 50 samples, and channel 0 for 10");
    wrong_type: [2][..] s16;
    expect_equal(process(*planar, ([] float32).[left, left], wrong_type), "soxr.process: the resampler gives float32, not s16");

    // After flush, process fails until reset; then it works again.
    expect_equal(process(*planar, ([] float32).[left, left], out), "");
    expect_equal(flush(*planar, out), "");
    expect(out[0].count > 0 && out[0].count == out[1].count);
    expect_equal(process(*planar, ([] float32).[left, left], out), "soxr.process: the input has ended with flush; call reset to start again");
    expect_equal(reset(*planar), "");
    expect_equal(process(*planar, ([] float32).[left, left], out), "");

    // A zero value.
    zero: Soxr_Resampler;
    expect_equal(process(*zero, ([] float32).[left], out), "soxr.process: this Soxr_Resampler isn't open; get one from open_resampler");
} @test
