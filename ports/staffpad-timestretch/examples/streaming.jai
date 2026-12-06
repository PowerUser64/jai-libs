// SPDX-License-Identifier: GPL-2.0-or-later
// Block-at-a-time processing, as for a real-time stream: audio in blocks of one size, audio out in blocks of another,
// slowing down partway through. Runs with no arguments.
#import "Basic";
#import "Math";
#import "staffpad-timestretch";

main :: () {
    RATE :: 44100;
    INPUT_BLOCK :: 512;
    OUTPUT_BLOCK :: 256;

    s: Stretcher;
    ok, error := init(*s, channels = 2, ratio = 1.25);
    if !ok {
        print("failed: %\n", error);
        exit(1);
    }
    defer deinit(*s);

    left_in, right_in: [INPUT_BLOCK] float32;
    left_out, right_out: [OUTPUT_BLOCK] float32;
    frames_in, frames_out := 0;

    for block: 0..RATE / INPUT_BLOCK {
        for i: 0..INPUT_BLOCK - 1 {
            t := (cast(float32) frames_in + i) / RATE;
            left_in[i] = 0.5 * sin(TAU * 440 * t);
            right_in[i] = 0.5 * sin(TAU * 660 * t);
        }
        frames_in += INPUT_BLOCK;

        // Halfway, change speed. It takes effect within a hop, with no click.
        if block == RATE / INPUT_BLOCK / 2 set_ratio(*s, 0.75);

        left: [] float32 = left_in;
        right: [] float32 = right_in;
        while left.count {
            // `push` stops when there's output to collect, so that it never has to buffer an unknown amount.
            consumed := push(*s, left, right);
            left.data += consumed;
            left.count -= consumed;
            right.data += consumed;
            right.count -= consumed;
            while true {
                n := pull(*s, left_out, right_out);
                if !n break;
                frames_out += n; // a real program would play or store these
            }
        }
    }

    // The input has ended: run out what's left.
    finish(*s);
    while true {
        n := pull(*s, left_out, right_out);
        if !n break;
        frames_out += n;
    }
    print("% frames in, % frames out; expected about %\n", frames_in, frames_out, cast(int) (frames_in * 0.5 * 1.25 + frames_in * 0.5 * 0.75));
}
