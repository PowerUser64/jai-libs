// RNNoise only works at 48 kHz. Audio at any other rate goes through a resampler first and back after: here
// bindings/soxr, on a stream of 44.1 kHz audio arriving in blocks of 441 frames (10 ms), as an audio callback would get
// it. Nothing is allocated per block. Needs no arguments and no files.
//   jaic examples/resample.jai -import_dir .. -exe examples/resample.bin && ./examples/resample.bin
#import "Basic";
#import "Math";
#import "Random";
#import "rnnoise";
#import "soxr";

RATE :: 44100;
BLOCK :: 441;

main :: () {
    to_48k, error := open_resampler(RATE, RNNOISE_SAMPLE_RATE);
    defer close(*to_48k);
    check(error);
    from_48k:, error = open_resampler(RNNOISE_SAMPLE_RATE, RATE);
    defer close(*from_48k);
    check(error);
    d:, error = open_rnnoise();
    defer close(*d);
    check(error);

    random_seed(7);
    input: [BLOCK] float32;
    at_48k: [BLOCK * 2] float32; // room for 441 * 48000 / 44100 = 480 frames, and more
    back: [BLOCK * 2] float32;
    phase: float64;
    in_energy, out_energy: float64;
    frames_out := 0;
    for block: 0..300 - 1 { // three seconds
        // Steady noise, with a burst of buzzing "voice" in the middle second.
        for *input {
            t := (block * BLOCK + it_index) / cast(float64) RATE;
            phase += 120.0 / RATE;
            if phase >= 1 phase -= 1;
            voiced := t > 1 && t < 2;
            it.* = cast(float32) (ifx voiced then 0.3 * (phase - 0.5) * (1 - phase) else 0.0);
            it.* += cast(float32) (0.05 * (random_get_zero_to_one() * 2 - 1));
            if t > 0.2 && t < 0.9 in_energy += it.* * it.*; // noise only
        }
        // 44.1 kHz to 48 kHz, denoise in place (any block size works), and back.
        up, _, up_error := process(*to_48k, input, at_48k);
        check(up_error);
        denoise(*d, up, up);
        down, _, down_error := process(*from_48k, up, back);
        check(down_error);
        for down {
            t := (frames_out + it_index) / cast(float64) RATE;
            if t > 0.2 && t < 0.9 out_energy += it * it; // still noise only, even 53 ms late
        }
        frames_out += down.count;
    }
    // Both resamplers and RNNoise delay the stream; their sum is what a plugin would report as its latency.
    latency := delay(to_48k) * RATE / RNNOISE_SAMPLE_RATE + RNNOISE_STREAM_LATENCY * cast(float64) RATE / RNNOISE_SAMPLE_RATE + delay(from_48k);
    print("% frames in, % out at % Hz; latency about % frames (% ms)\n", 300 * BLOCK, frames_out, RATE, cast(int) latency, formatFloat(latency * 1000 / RATE, trailing_width = 1));
    print("noise alone (0.2 to 0.9 s) comes out % dB quieter\n", formatFloat(10 * log(in_energy / out_energy) / log(10.0), trailing_width = 1));
}

check :: (error: string) {
    if !error return;
    print("%\n", error);
    exit(1);
}
