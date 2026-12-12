// Audio for the tests, made here from the definitions in EBU Tech 3341 and 3342: nothing is downloaded, and no media is
// committed. All files in this folder see it.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "testkit";
#import "ebur128";

RATE :: 48000;
SILENCE :: -1000.0; // A level low enough to write as 0

// A stretch of sine at one level, in dBFS: the peak relative to full scale, as the EBU documents state levels.
Segment :: struct {
    seconds: float64;
    dbfs: float64;
}

// Interleaved float64 audio of `channels` identical channels: a sine of `frequency` Hz whose level follows `segments`.
// Its phase runs on through level changes, so there are no clicks. From `context.allocator`.
tone :: (segments: [] Segment, channels := 2, frequency := 1000.0, rate := RATE) -> [] float64 {
    total := 0;
    for segments total += cast(int) (it.seconds * rate + 0.5);
    samples := NewArray(total * channels, float64);
    frame := 0;
    for segment: segments {
        amplitude := ifx segment.dbfs <= SILENCE then 0.0 else pow(10.0, segment.dbfs / 20);
        count := cast(int) (segment.seconds * rate + 0.5);
        for 1..count {
            value := amplitude * sin(TAU64 * frequency * frame / rate);
            for c: 0..channels - 1 samples[frame * channels + c] = value;
            frame += 1;
        }
    }
    return samples;
}

// `count` repeats of `pattern`.
repeat :: (pattern: [] Segment, count: int) -> [] Segment {
    result := NewArray(pattern.count * count, Segment,, temp);
    for i: 0..count - 1 for pattern result[i * pattern.count + it_index] = it;
    return result;
}

// One channel of a sine at `amplitude` times full scale, at `fraction` of the sample rate, starting at `phase_degrees`.
// The true-peak signals of EBU Tech 3341.
peak_test_signal :: (amplitude: float64, fraction: float64, phase_degrees: float64, seconds := 1.0) -> [] float64 {
    samples := NewArray(cast(int) (seconds * RATE), float64);
    phase := phase_degrees * PI64 / 180;
    for *samples it.* = amplitude * sin(TAU64 * fraction * it_index + phase);
    return samples;
}

// Loudness of interleaved `samples` with a fresh meter, fed one second at a time as upstream's own tests do.
measure :: (samples: [] float64, channels: int, mode: Loudness_Mode, rate := RATE) -> Loudness_Meter {
    meter, error := open_loudness_meter(channels, rate, mode);
    assert(error.kind == .NONE, error_text(error));
    done := 0;
    while done < samples.count {
        piece := array_view(samples, done, min(rate * channels, samples.count - done));
        added := add_frames(*meter, piece);
        assert(added.kind == .NONE, error_text(added));
        done += piece.count;
    }
    return meter;
}

// The power of a mix of sine segments, in dB: what loudness to expect, independent of the library, for a 1 kHz tone,
// where K-weighting's gain and BS.1770's -0.691 cancel to within 0.01 dB.
mean_level :: (segments: [] Segment) -> float64 {
    energy, seconds: float64;
    for segments {
        if it.dbfs > SILENCE energy += it.seconds * pow(10.0, it.dbfs / 10);
        seconds += it.seconds;
    }
    return 10 * log(energy / seconds) / log(10.0);
}

expect_kind :: (error: Loudness_Error, want: Loudness_Error_Kind, message := "", loc := #caller_location) -> bool {
    return expect(error.kind == want, tprint("% (%)", error_text(error), message), loc = loc);
}
