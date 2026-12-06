// Loudness normalization, as broadcasters and streaming services do it: measure a programme, apply the gain that brings
// it to a target loudness, and keep the true peak under a ceiling. The programme is generated, so this needs no files.
#import "Basic";
#import "Math";
#import "ebur128";

SAMPLE_RATE :: 48000;
TARGET_LUFS :: -23.0; // EBU R 128. Streaming services mostly use -14 or -16
CEILING_DBTP :: -1.0; // R 128's highest true peak

main :: () {
    // Twelve seconds of stereo: a quiet passage, a loud one and a quiet one again, with a little second harmonic.
    programme := NewArray(SAMPLE_RATE * 12 * 2, float32);
    defer array_free(programme);
    for frame: 0..programme.count / 2 - 1 {
        t := cast(float64) frame / SAMPLE_RATE;
        level := ifx t >= 4 && t < 8 then 0.3 else 0.05;
        value := level * (sin(TAU64 * 440 * t) + 0.3 * sin(TAU64 * 880 * t));
        programme[frame * 2] = cast(float32) value;
        programme[frame * 2 + 1] = cast(float32) (value * 0.8);
    }

    before, error := measure_loudness(programme, channels = 2, sample_rate = SAMPLE_RATE);
    if error.kind {
        print("%\n", error_text(error));
        exit(1);
    }
    report("before", before);

    // The gain that reaches the target, unless that would push the true peak over the ceiling.
    gain_db := TARGET_LUFS - before.integrated;
    headroom_db := CEILING_DBTP - peak_to_db(before.true_peak);
    if gain_db > headroom_db {
        print("limited by the true peak: % dB instead of % dB\n", headroom_db, gain_db);
        gain_db = headroom_db;
    }
    gain := cast(float32) pow(10.0, gain_db / 20);
    for *programme it.* *= gain;
    print("applied % dB\n", gain_db);

    after:, error = measure_loudness(programme, channels = 2, sample_rate = SAMPLE_RATE);
    if error.kind {
        print("%\n", error_text(error));
        exit(1);
    }
    report("after", after);

    // Gain moves loudness and peaks by the same number of dB, and leaves the range alone.
    ok := abs(after.integrated - (before.integrated + gain_db)) < 0.01 && abs(after.range - before.range) < 0.01;
    ok &&= peak_to_db(after.true_peak) <= CEILING_DBTP + 0.01;
    if !ok {
        print("unexpected result\n");
        exit(1);
    }
}

report :: (label: string, s: Loudness_Summary) {
    print("%: integrated % LUFS, range % LU, true peak % dBTP, sample peak % dBFS\n", label, f2(s.integrated),
          f2(s.range), f2(peak_to_db(s.true_peak)), f2(peak_to_db(s.sample_peak)));
}

// Two decimals, keeping zeros. In temporary storage.
f2 :: (value: float64) -> string {
    return tprint("%", formatFloat(value, trailing_width = 2, zero_removal = .NO));
}
