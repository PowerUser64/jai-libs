// A feed-forward compressor with a soft knee and an RMS detector, and a brick-wall limiter after it, as at the end
// of a mix. It prints the level of a sine before and after the compressor, in steady state, next to the figures the
// curve predicts, and the loudest sample out of the limiter on drums it has to catch.
//
// Build from libs/dsp: jaic examples/compressor.jai -import_dir .. -exe .build/compressor && .build/compressor
#import "Basic";
#import "Math";
#import "dsp";

RATE :: 48000.0;

main :: () {
    c: Compressor;
    init(*c, RATE, attack_ms = 5, release_ms = 100, detector = .RMS, rms_window_ms = 20);
    c.threshold_db = -20;
    c.ratio = 4;
    c.knee_db = 6;
    x: [96000] float;
    y: [96000] float;
    for level_db: float.[-40, -20, -10, 0] {
        reset(*c);
        amplitude := db_to_amplitude(level_db) * sqrt(2.0); // So the RMS is level_db
        for *x it.* = amplitude * cast(float) sin(TAU64 * 997 * it_index / RATE);
        process(*c, x, y);
        sum: float64;
        for 48000..95999 sum += y[it] * y[it];
        out_db := amplitude_to_db(sqrt(sum / 48000));
        want := level_db + compressor_gain_db(level_db, c.threshold_db, c.ratio, c.knee_db);
        print("in % dB RMS: out % dB, the curve says %\n", formatFloat(level_db, trailing_width = 1), formatFloat(out_db, trailing_width = 2), formatFloat(want, trailing_width = 2));
        assert(abs(out_db - want) < 0.1, "the compressor should follow its curve in steady state");
    }

    // Drums: a hit every 250 ms that jumps to 4 and rings down, through the limiter with a ceiling of -1 dBFS.
    l: Limiter;
    init(*l, RATE, ceiling_db = -1, lookahead_ms = 2, release_ms = 60);
    defer close(*l);
    for *x {
        k := it_index % 12000;
        it.* = cast(float) (4 * exp(-k / 2000.0) * sin(TAU64 * 80 * k / RATE));
    }
    process(*l, x, y);
    peak: float;
    for y peak = max(peak, abs(it));
    print("drums that peak at 12 dB: % dB out of the limiter, % samples late\n", formatFloat(amplitude_to_db(peak), trailing_width = 2), limiter_latency(l));
    assert(peak <= db_to_amplitude(-1.0), "a brick wall lets nothing through above its ceiling");
}
