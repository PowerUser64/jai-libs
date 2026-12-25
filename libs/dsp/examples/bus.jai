// A stereo bus, block by block as a plugin runs it: a mono saw is panned, split at 250 Hz by a Linkwitz-Riley
// crossover, the highs get a chorus and a phaser and are made wider, the bands are summed again, a compressor with
// a lookahead runs in parallel through a dry/wet mixer that delays the dry path to match, and a true-peak limiter
// ends the chain. Everything is set up before the loop; nothing in it allocates.
//
// Build from libs/dsp: jaic examples/bus.jai -import_dir .. -exe .build/bus && .build/bus
#import "Basic";
#import "Math";
#import "dsp";

RATE :: 48000.0;
BLOCK :: 256;

main :: () {
    osc: Poly_Blep_Oscillator;
    init(*osc, RATE, 110, .SAW);
    panner: Panner;
    init(*panner, RATE, .CONSTANT_POWER, pan = -0.3);
    splits: [2] Crossover;
    for *splits init(it, 4, 250, RATE);
    chorus: Chorus;
    init(*chorus, RATE, channels = 2, rate_hz = 0.8);
    defer close(*chorus);
    phaser: Phaser;
    init(*phaser, RATE, rate_hz = 0.2);
    phaser.feedback = 0.4;
    phaser.mix = 0.3;
    compressor: Compressor;
    init(*compressor, RATE, attack_ms = 5, release_ms = 80, channels = 2, lookahead_ms = 5);
    defer close(*compressor);
    compressor.threshold_db = -30;
    compressor.ratio = 6;
    compressor.makeup_db = 10;
    parallel: Dry_Wet;
    init(*parallel, RATE, channels = 2, max_latency = compressor_latency(compressor), max_block = BLOCK, law = .LINEAR);
    defer close(*parallel);
    set_latency(*parallel, compressor_latency(compressor));
    set_mix(*parallel, 0.4);
    limiter: Limiter;
    init(*limiter, RATE, ceiling_db = -1, lookahead_ms = 1.5, channels = 2, true_peak = true);
    defer close(*limiter);
    print("latency: % samples from the limiter; the compressor's % are only in its parallel path, and lined up\n", limiter_latency(limiter), compressor_latency(compressor));

    mono: [BLOCK] float;
    left, right, left_high, right_high: [BLOCK] float;
    bus := ([] float).[left, right];
    highs := ([] float).[left_high, right_high];
    peak, sum_squares: float64;
    blocks := cast(int) (2 * RATE) / BLOCK;
    for b: 0..blocks - 1 {
        process(*osc, mono);
        gain: float = ifx (b / 40) % 2 == 0 then 0.9 else 0.1; // Loud and quiet, every 213 ms
        for *mono it.* *= gain;
        if b == blocks / 2 set_pan(*panner, 0.3);
        process(*panner, mono, left, right);
        for bus {
            // The lows stay in `bus`, the highs go to `highs`.
            process(*splits[it_index], it, it, highs[it_index]);
        }
        process_channels(*chorus, highs);
        process_channels(*phaser, highs);
        stereo_width(left_high, right_high, 1.5);
        for i: 0..BLOCK - 1 {
            left[i] += left_high[i];
            right[i] += right_high[i];
        }
        push_dry(*parallel, bus);
        process_channels(*compressor, bus);
        mix_wet(*parallel, bus);
        process_channels(*limiter, bus);
        for bus for x: it {
            peak = max(peak, abs(cast(float64) x));
            sum_squares += x * x;
        }
    }
    rms := sqrt(sum_squares / (2 * blocks * BLOCK));
    print("out: peak % dBFS, RMS % dBFS\n", formatFloat(amplitude_to_db(peak), trailing_width = 2), formatFloat(amplitude_to_db(rms), trailing_width = 1));
    assert(peak <= db_to_amplitude(-1.0), "the limiter's ceiling holds");
}
