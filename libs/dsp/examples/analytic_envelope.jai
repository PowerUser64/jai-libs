// The Hilbert transform's envelope of a tone burst, and the delay between two copies found by cross-correlation.
// Build from libs/dsp: jaic examples/analytic_envelope.jai -import_dir .. -exe .build/envelope && .build/envelope
#import "Basic";
#import "Math";
#import "dsp";

main :: () {
    N :: 2000;
    burst := NewArray(N, float64);
    defer array_free(burst);
    for *burst {
        t := cast(float64) it_index;
        it.* = exp(-(t - 600) * (t - 600) / (2 * 80 * 80)) * sin(0.4 * t);
    }
    envelope := hilbert_envelope(burst);
    defer array_free(envelope);
    peak := 0;
    for envelope if it > envelope[peak] peak = it_index;
    print("The envelope peaks at sample % with %, want 600 and 1\n", peak, formatFloat(envelope[peak], trailing_width = 4));

    // The same burst 123.5 samples later, in a little noise.
    later := NewArray(N, float64);
    defer array_free(later);
    seed: u32 = 3;
    for *later {
        t := cast(float64) it_index - 123.5;
        seed = seed * 1664525 + 1013904223;
        it.* = exp(-(t - 600) * (t - 600) / (2 * 80 * 80)) * sin(0.4 * t) + (cast(float64) (seed >> 8) / (1 << 24) - 0.5) * 0.02;
    }
    lag, refined := find_lag(envelope, hilbert_envelope(later,, temp));
    print("Lag between the envelopes: % samples (refined %), want 123.5\n", lag, formatFloat(refined, trailing_width = 2));
}
