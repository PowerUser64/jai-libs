// Speech-model front ends: Whisper's log-mel spectrogram of a chirp, and librosa-style MFCCs, drawn as text.
// Build from libs/dsp: jaic examples/log_mel.jai -import_dir .. -exe .build/log_mel && .build/log_mel
#import "Basic";
#import "Math";
#import "dsp";

main :: () {
    RATE :: 16000;
    // One second sweeping from 100 Hz to 6 kHz.
    x := NewArray(RATE, float32);
    defer array_free(x);
    for *x {
        t := it_index / cast(float64) RATE;
        it.* = cast(float32) (0.5 * sin(TAU64 * (100 * t + 0.5 * 5900 * t * t)));
    }

    features := whisper_log_mel(x);
    defer free_frames(*features);
    print("Whisper log-mel: % frames of % bands (10 ms apart)\n", features.count, features.width);

    // Every 10th frame, bands from low (left) to high, darker for more energy.
    SHADES :: " .:-=+*#%@";
    for t: 0..features.count - 1 {
        if t % 10 != 0 continue;
        frame := features[t];
        line: [80] u8;
        for v, m: frame {
            level := cast(int) clamp((v + 0.5) * 6, 0, 9);
            line[m] = SHADES[level];
        }
        print("% |%|\n", formatInt(t, minimum_digits = 3, padding = #char " "), cast(string) line);
    }

    options: Mel_Options;
    options.stft = .{ n_fft = 512, hop = 160 };
    options.mel_count = 40;
    coefficients := mfcc(x, RATE, 13, options);
    defer free_frames(*coefficients);
    print("MFCC: % frames of % coefficients; frame 50 starts %\n", coefficients.count, coefficients.width, array_view(coefficients[50], 0, 3));
}
