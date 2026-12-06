// Audio for the tests, made here: nothing is downloaded, and no media is committed. All files in this folder see it.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "chromaprint";

SAMPLE_RATE :: 44100;

next_random :: (state: *u32) -> u32 {
    state.* = state.* * 1664525 + 1013904223;
    return state.* >> 8;
}

// `seconds` of a random tune with its harmonics. The seed picks it. Each is from `context.allocator`.
make_song :: (seed: u32, seconds := 20, rate := SAMPLE_RATE) -> [] s16 {
    NOTES :: float64.[131, 147, 165, 175, 196, 220, 247, 262, 294, 330, 349, 392, 440, 494, 523, 587, 659, 698, 784, 880];
    state := seed;
    samples := NewArray(seconds * rate, s16);
    note := NOTES[0];
    second_note := NOTES[1];
    for *samples {
        if it_index % (rate / 5) == 0 {
            note = NOTES[next_random(*state) % NOTES.count];
            second_note = NOTES[next_random(*state) % NOTES.count];
        }
        t := cast(float64) it_index / rate;
        value := 0.4 * sin(TAU64 * note * t) + 0.2 * sin(TAU64 * note * 2 * t) + 0.3 * sin(TAU64 * second_note * t);
        it.* = cast(s16) (value * 20000);
    }
    return samples;
}

// Scales audio by `numerator / denominator`, with no overflow, into a new array.
scaled :: (samples: [] s16, numerator: int, denominator: int) -> [] s16 {
    result := NewArray(samples.count, s16);
    for samples result[it_index] = cast(s16) (cast(int) it * numerator / denominator);
    return result;
}

// Adds white noise of the given peak, into a new array.
with_noise :: (samples: [] s16, peak: int, seed: u32 = 99) -> [] s16 {
    state := seed;
    result := NewArray(samples.count, s16);
    for samples {
        noise := cast(int) (next_random(*state) % cast(u32) (peak * 2 + 1)) - peak;
        result[it_index] = cast(s16) clamp(cast(int) it + noise, -32768, 32767);
    }
    return result;
}

// The same audio on every channel, into a new array.
to_channels :: (samples: [] s16, channels: int) -> [] s16 {
    result := NewArray(samples.count * channels, s16);
    for sample, frame: samples {
        for 0..channels - 1 result[frame * channels + it] = sample;
    }
    return result;
}

expect_same_items :: (a: [] u32, b: [] u32, loc := #caller_location) {
    expect_equal(a.count, b.count, loc = loc);
    if a.count != b.count return;
    for a if it != b[it_index] {
        expect(false, tprint("items differ at %: % and %", it_index, it, b[it_index]), loc = loc);
        return;
    }
}

ALGORITHMS :: Chromaprint_Algorithm.[.TEST1, .TEST2, .TEST3, .TEST4, .TEST5];
