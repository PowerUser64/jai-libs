// The streaming form, [denoise], and the delays.
//
// - Blocks of any size give exactly what whole frames give, RNNOISE_FRAME_SIZE samples later.
// - The delay itself, found independently of the code: the output's cross-correlation with the clean voice peaks at
//   lag RNNOISE_FRAME_DELAY (960) for frames, RNNOISE_STREAM_LATENCY (1440) for the stream, and 0 for [rnnoise]. RNNoise's
//   high-pass input filter shifts the peak by a sample at this voice's pitch (measured: 959, 1439, -1), hence +-2.
// Mutation: RNNOISE_FRAME_DELAY :: RNNOISE_FRAME_SIZE (the 0.1 delay) puts the peaks 480 samples off what's expected.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "rnnoise";

blocks_of_any_size_match_whole_frames :: (t: *Test) {
    input := to_float32(add_noise(speech_like(2 * SR,, temp), 5, 3,, temp),, temp);

    frames: [..] float32;
    frames.allocator = temp;
    {
        d := open_rnnoise();
        defer close(*d);
        out: [RNNOISE_FRAME_SIZE] float32;
        for k: 0..input.count / RNNOISE_FRAME_SIZE - 1 {
            denoise_frame(*d, out, array_view(input, k * RNNOISE_FRAME_SIZE, RNNOISE_FRAME_SIZE));
            array_add(*frames, ..out);
        }
    }

    for sizes: [] int.[.[1], .[480], .[512], .[7, 1000, 33, 2, 480, 129], .[4096]] {
        d := open_rnnoise();
        defer close(*d);
        streamed := NewArray(input.count, float32,, temp);
        position := 0;
        n := 0;
        while position < input.count {
            size := min(sizes[n % sizes.count], input.count - position);
            denoise(*d, array_view(streamed, position, size), array_view(input, position, size));
            position += size;
            n += 1;
        }
        expect_equal(d.frames, input.count / RNNOISE_FRAME_SIZE);
        for i: 0..RNNOISE_FRAME_SIZE - 1 if streamed[i] != 0 {
            fail(t, "the first frame of the stream isn't silent");
            break;
        }
        mismatch := -1;
        for i: RNNOISE_FRAME_SIZE..input.count - 1 if streamed[i] != frames[i - RNNOISE_FRAME_SIZE] {
            mismatch = i;
            break;
        }
        expect(mismatch < 0, tprint("blocks of %: sample % differs from the whole-frame output", sizes, mismatch));
    }

    // In place, too.
    d := open_rnnoise();
    defer close(*d);
    copy := array_copy(input,, temp);
    for k: 0..copy.count / 300 - 1 {
        block := array_view(copy, k * 300, 300);
        denoise(*d, block, block);
    }
    same := true;
    for i: RNNOISE_FRAME_SIZE..(copy.count / 300) * 300 - 1 if copy[i] != frames[i - RNNOISE_FRAME_SIZE] same = false;
    expect(same, "denoising in place differs");
} @test

the_delays_are_as_documented :: (t: *Test) {
    clean := speech_like(3 * SR,, temp);
    noisy := to_float32(add_noise(clean, 20, 9,, temp),, temp);

    whole := rnnoise(noisy,, temp);
    expect_near(xx best_lag(whole, clean, -100, 100), 0, 2);

    framed := NewArray(noisy.count, float32,, temp);
    d := open_rnnoise();
    out: [RNNOISE_FRAME_SIZE] float32;
    for k: 0..noisy.count / RNNOISE_FRAME_SIZE - 1 {
        denoise_frame(*d, out, array_view(noisy, k * RNNOISE_FRAME_SIZE, RNNOISE_FRAME_SIZE));
        for out framed[k * RNNOISE_FRAME_SIZE + it_index] = it;
    }
    close(*d);
    expect_near(xx best_lag(framed, clean, 0, 2000), xx RNNOISE_FRAME_DELAY, 2);

    streamed := NewArray(noisy.count, float32,, temp);
    d = open_rnnoise();
    for k: 0..noisy.count / 100 - 1 denoise(*d, array_view(streamed, k * 100, 100), array_view(noisy, k * 100, 100));
    close(*d);
    expect_near(xx best_lag(streamed, clean, 0, 2000), xx RNNOISE_STREAM_LATENCY, 2);
} @test

reset_starts_a_new_stream :: (t: *Test) {
    input := to_float32(add_noise(speech_like(SR,, temp), 5, 4,, temp),, temp);
    d := open_rnnoise();
    defer close(*d);
    first := NewArray(input.count, float32,, temp);
    second := NewArray(input.count, float32,, temp);
    denoise(*d, first, input);
    reset(*d);
    expect_equal(d.frames, 0);
    denoise(*d, second, input);
    same := true;
    for first if it != second[it_index] same = false;
    expect(same, "after reset, the same input gives different output");
    // Without the reset, the state carries over, and it doesn't.
    third := NewArray(input.count, float32,, temp);
    denoise(*d, third, input);
    differs := false;
    for first if it != third[it_index] differs = true;
    expect(differs, "without reset, the output should depend on what came before");
} @test

#scope_file

// The lag, in samples, at which `out` best matches `clean`: out[i + lag] against clean[i].
best_lag :: (out: [] float32, clean: [] float64, from: int, to: int) -> int {
    best := from;
    best_value: float64 = -1.0e300;
    for lag: from..to {
        sum: float64 = 0;
        for i: SR / 2..clean.count - 1 - 2000 sum += out[i + lag] * clean[i];
        if sum > best_value {
            best_value = sum;
            best = lag;
        }
    }
    return best;
}
