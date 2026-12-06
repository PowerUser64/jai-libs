// Measures generated audio as a loudness meter would: a tone at the EBU R 128 target, a quieter one, and a mix whose
// peaks fall between samples. Needs no arguments or files.
#import "Basic";
#import "Math";
#import "ebur128";

SAMPLE_RATE :: 48000;

// Interleaved stereo: a sine of `frequency` Hz at `dbfs`, the same on both channels.
stereo_sine :: (seconds: float64, frequency: float64, dbfs: float64) -> [] float32 {
    amplitude := pow(10.0, dbfs / 20);
    frames := cast(int) (seconds * SAMPLE_RATE);
    samples := NewArray(frames * 2, float32);
    for 0..frames - 1 {
        value := cast(float32) (amplitude * sin(TAU64 * frequency * it / SAMPLE_RATE));
        samples[it * 2] = value;
        samples[it * 2 + 1] = value;
    }
    return samples;
}

main :: () {
    print("libebur128 %\n", ebur128_version());

    // EBU Tech 3341, case 1: a 1 kHz sine at -23 dBFS on both channels measures -23 LUFS.
    target := stereo_sine(20, 1000, -23);
    defer array_free(target);
    summary, error := measure_loudness(target, channels = 2, sample_rate = SAMPLE_RATE);
    if error.kind {
        print("%\n", error_text(error));
        exit(1);
    }
    print("1 kHz at -23 dBFS:  integrated % LUFS, range % LU, true peak % dBTP\n",
          f2(summary.integrated, trailing_width = 2), f2(summary.range, trailing_width = 2),
          f2(peak_to_db(summary.true_peak), trailing_width = 2));

    // A meter fed in pieces, read ten times a second, as a level display would.
    meter:, error = open_loudness_meter(channels = 2, sample_rate = SAMPLE_RATE);
    defer close(*meter);
    if error.kind {
        print("%\n", error_text(error));
        exit(1);
    }
    quiet := stereo_sine(5, 1000, -33);
    defer array_free(quiet);
    for reading: readings(*meter, quiet) {
        if it_index % 10 == 9 {
            print("  at %s: momentary % LUFS, short-term % LUFS\n", f2(reading.seconds, trailing_width = 1),
                  f2(reading.momentary, trailing_width = 2), f2(reading.short_term, trailing_width = 2));
        }
    }
    if meter.error.kind {
        print("%\n", error_text(meter.error));
        exit(1);
    }
    quiet_loudness := integrated_loudness(meter);
    print("1 kHz at -33 dBFS:  integrated % LUFS\n", f2(quiet_loudness, trailing_width = 2));

    ok := abs(summary.integrated - -23) < 0.1 && abs(quiet_loudness - -33) < 0.1;
    if !ok {
        print("unexpected loudness\n");
        exit(1);
    }
}

// Two decimals, keeping zeros, so columns line up. In temporary storage.
f2 :: (value: float64, trailing_width := 2) -> string {
    return tprint("%", formatFloat(value, trailing_width = trailing_width, zero_removal = .NO));
}
