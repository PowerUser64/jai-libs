// A feed-forward compressor with a soft knee: an RMS detector, a gain computer in decibels, and make-up gain, as the
// compressors in most effects are built. It prints the level of a sine before and after, in steady state, next to the
// figures the curve predicts.
//
// Build from libs/dsp: jaic examples/compressor.jai -import_dir .. -exe .build/compressor && .build/compressor
#import "Basic";
#import "Math";
#import "dsp";

RATE :: 48000.0;

Compressor :: struct {
    detector: Envelope_Follower;
    threshold_db: float = -20;
    ratio: float = 4;
    knee_db: float = 6;
    makeup_db: float = 0;
}

// The gain in dB for a level in dB: 0 below the knee, the full ratio above it, a parabola across it.
gain_db :: (c: *Compressor, level_db: float) -> float {
    over := level_db - c.threshold_db;
    slope := 1 / c.ratio - 1;
    if 2 * abs(over) < c.knee_db {
        x := over + c.knee_db / 2;
        return slope * x * x / (2 * c.knee_db);
    }
    return ifx over > 0 then slope * over else 0;
}

process :: (c: *Compressor, input: [] float, output: [] float) {
    for input {
        level := tick(*c.detector, it);
        level_db := amplitude_to_db(max(level, 1.0e-6)); // Silence is -120 dB, not -infinity
        output[it_index] = it * db_to_amplitude(gain_db(c, level_db) + c.makeup_db);
    }
}

main :: () {
    c: Compressor;
    init(*c.detector, RATE, attack_ms = 5, release_ms = 100, mode = .RMS, rms_window_ms = 20);
    x: [96000] float;
    y: [96000] float;
    for level_db: float.[-40, -20, -10, 0] {
        reset(*c.detector);
        amplitude := db_to_amplitude(level_db) * sqrt(2.0); // So the RMS is level_db
        for *x it.* = amplitude * cast(float) sin(TAU64 * 997 * it_index / RATE);
        process(*c, x, y);
        sum: float64;
        for 48000..95999 sum += y[it] * y[it];
        out_db := amplitude_to_db(cast(float) sqrt(sum / 48000));
        want := level_db + gain_db(*c, level_db);
        print("in % dB RMS: out % dB, the curve says %\n", formatFloat(level_db, trailing_width = 1), formatFloat(out_db, trailing_width = 2), formatFloat(want, trailing_width = 2));
        assert(abs(out_db - want) < 0.1, "the compressor should follow its curve in steady state");
    }
}
