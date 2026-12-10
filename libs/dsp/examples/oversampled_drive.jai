// A tanh drive at 7 kHz, plain and through a 4x Oversampler. Plain, its harmonics past Nyquist fold back between the
// real ones; oversampled, they don't. It prints the inharmonic energy, relative to the harmonics, for each.
//
// Build from libs/dsp: jaic examples/oversampled_drive.jai -import_dir .. -o -exe .build/oversampled_drive && .build/oversampled_drive
#import "Basic";
#import "Math";
#import "dsp";

RATE :: 48000.0;
FREQUENCY :: 7000.0;
BLOCK :: 256;
FRAME :: 16384;

drive :: (x: float) -> float {
    e := cast(float) exp(cast(float64) (3 * x));
    return (e - 1 / e) / (e + 1 / e);
}

inharmonic_db :: (samples: [] float) -> float64 {
    window := make_window(float, .BLACKMAN_HARRIS, FRAME);
    defer array_free(window);
    frame := NewArray(FRAME, float);
    defer array_free(frame);
    for *frame it.* = samples[samples.count - FRAME + it_index] * window[it_index];
    spectrum := rfft(frame);
    defer array_free(spectrum);
    harmonic, other: float64;
    for spectrum {
        f: float64 = it_index * RATE / FRAME;
        nearest := floor(f / FREQUENCY + 0.5) * FREQUENCY;
        if abs(f - nearest) < 8 * RATE / FRAME harmonic += abs_squared(it);
        else other += abs_squared(it);
    }
    return 10 * log(other / harmonic) / log(cast(float64) 10);
}

main :: () {
    os: Oversampler;
    init(*os, factor = 4, max_block = BLOCK);
    defer close(*os);

    plain: [FRAME + 8192] float;
    oversampled: [FRAME + 8192] float;
    at := 0;
    while at + BLOCK <= plain.count {
        x: [BLOCK] float;
        for *x it.* = cast(float) (0.9 * sin(TAU64 * FREQUENCY * (at + it_index) / RATE));
        for x plain[at + it_index] = drive(it);

        up := upsample(*os, x);
        for *up it.* = drive(it.*);
        downsample(*os, up, array_view(oversampled, at, BLOCK));
        at += BLOCK;
    }
    print("plain:       % dB of aliases\n", formatFloat(inharmonic_db(array_view(plain, 0, at)), trailing_width = 1));
    print("oversampled: % dB of aliases, % samples late\n", formatFloat(inharmonic_db(array_view(oversampled, 0, at)), trailing_width = 1), oversampler_latency(os));
}
