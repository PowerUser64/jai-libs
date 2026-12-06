// SPDX-License-Identifier: GPL-2.0-or-later
// Stretches one second of a tone to two seconds, and measures that its pitch stayed put. No files or arguments.
#import "Basic";
#import "Math";
#import "staffpad-timestretch";

main :: () {
    RATE :: 44100;
    tone := NewArray(RATE, float32);
    defer array_free(tone);
    for *tone it.* = 0.5 * sin(TAU * 440 * (cast(float32) it_index) / RATE);

    longer, error := stretch(tone, 2.0);
    defer array_free(longer);
    if error {
        print("failed: %\n", error);
        exit(1);
    }
    print("% samples became %, at % Hz\n", tone.count, longer.count, measure_frequency(longer, RATE));

    higher := stretch(tone, 1.0, pitch = 1.5);
    defer array_free(higher);
    print("the same length a fifth up: % samples at % Hz\n", higher.count, measure_frequency(higher, RATE));
}

// Counts rising zero crossings, away from the ends.
measure_frequency :: (samples: [] float32, rate: int) -> int {
    crossings := 0;
    first := 0;
    last := 0;
    for i: 4096..samples.count - 4096 {
        if samples[i - 1] < 0 && samples[i] >= 0 {
            if !crossings first = i;
            last = i;
            crossings += 1;
        }
    }
    return cast(int) ((cast(float64) (crossings - 1)) * (cast(float64) rate) / (cast(float64) (last - first)) + 0.5);
}
