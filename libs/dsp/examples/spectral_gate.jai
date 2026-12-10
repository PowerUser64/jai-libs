// A spectral gate over a stream, in host-sized blocks: a tone in noise, with each frame's bins below a threshold
// silenced. It prints how much of the noise goes and how much of the tone stays.
//
// Build from libs/dsp: jaic examples/spectral_gate.jai -import_dir .. -o -exe .build/spectral_gate && .build/spectral_gate
#import "Basic";
#import "Math";
#import "dsp";

RATE :: 48000.0;
N_FFT :: 1024;
TONE_BIN :: 64; // On a bin, so that it's all in one

main :: () {
    gate: Stft_Stream;
    init(*gate, .{ n_fft = N_FFT, hop = 256 });
    defer close(*gate);

    noise: White_Noise;
    init(*noise, seed = 1);
    input := NewArray(48000, float);
    defer array_free(input);
    tone := NewArray(48000, float);
    defer array_free(tone);
    for *input {
        tone[it_index] = cast(float) (0.5 * sin(TAU64 * TONE_BIN * it_index / N_FFT));
        it.* = tone[it_index] + 0.01 * tick(*noise);
    }
    output := NewArray(48000, float);
    defer array_free(output);

    at := 0;
    threshold: float = 2;
    while at < input.count {
        count := min(128, input.count - at); // As a host would call it
        process(*gate, array_view(input, at, count), array_view(output, at, count), #code {
            for *gate.bins if abs(it.*) < threshold it.* = .{};
        });
        at += count;
    }

    late := stream_latency(gate);
    noise_before, noise_after: float64;
    for n: 4096..input.count - 1 {
        d := input[n - late] - tone[n - late];
        e := output[n] - tone[n - late];
        noise_before += d * d;
        noise_after += e * e;
    }
    print("noise down by % dB, % samples late\n", formatFloat(10 * log(noise_before / noise_after) / log(cast(float64) 10), trailing_width = 1), late);
}
