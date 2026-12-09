// SPDX-License-Identifier: GPL-2.0-or-later
// Real-time factors. Build with -o: jaic tools/bench.jai -import_dir .. -o -exe .build/bench && .build/bench
#import "Basic";
#import "Math";
#import "staffpad-timestretch";
#load "../tests/cases.jai";

run :: (name: string, signal: Signal, ratio: float64, pitch: float64, formants := false) {
    SECONDS :: 30;
    interleaved, channels := make_signal(signal, SECONDS * 44100);
    defer array_free(interleaved);
    best: float64 = FLOAT64_INFINITY;
    for 1..3 {
        if channels == 1 {
            start := seconds_since_init();
            out := stretch(interleaved, ratio, pitch, preserve_formants = formants);
            elapsed := seconds_since_init() - start;
            array_free(out);
            if elapsed < best best = elapsed;
        } else {
            left := NewArray(interleaved.count / 2, float32);
            right := NewArray(interleaved.count / 2, float32);
            for i: 0..left.count - 1 {
                left[i] = interleaved[2 * i];
                right[i] = interleaved[2 * i + 1];
            }
            start := seconds_since_init();
            a, b := stretch(left, right, ratio, pitch, preserve_formants = formants);
            elapsed := seconds_since_init() - start;
            array_free(a);
            array_free(b);
            array_free(left);
            array_free(right);
            if elapsed < best best = elapsed;
        }
    }
    print("%: % s for % s of audio, % x real time\n", name, formatFloat(best, trailing_width = 3), SECONDS, formatFloat(SECONDS / best, trailing_width = 1));
}

main :: () {
    run("mono x1.5", .CHORD, 1.5, 1);
    run("mono x0.5", .CHORD, 0.5, 1);
    run("mono x2 noise", .NOISE, 2, 1);
    run("mono pitch 1.5", .CHORD, 1, 1.5);
    run("mono formants pitch 1.5", .VOICE, 1, 1.5, true);
    run("stereo x1.5", .STEREO, 1.5, 1);
    run("stereo x2 noise", .STEREO_NOISE, 2, 1);
    run("stereo pitch 0.75", .STEREO, 1, 0.75);
}
