// Resamples a 1 kHz tone from 44.1 kHz to 48 kHz, in one call and as a stream, and shows that both give the tone.
#import "Basic";
#import "Math";
#import "soxr";

main :: () {
    print("soxr %\n", soxr_version());

    INPUT_RATE :: 44100;
    OUTPUT_RATE :: 48000;
    FREQUENCY :: 1000.0;

    tone := NewArray(INPUT_RATE, float32); // one second
    defer array_free(tone);
    for *tone it.* = cast(float32) (0.5 * sin(TAU64 * FREQUENCY * it_index / INPUT_RATE));

    // In one call.
    out, error := resample(tone, INPUT_RATE, OUTPUT_RATE);
    defer array_free(out);
    if error {
        print("%\n", error);
        exit(1);
    }
    print("one call: % samples in, % out\n", tone.count, out.count);

    // As a stream, in pieces of 1000 samples, as audio might arrive.
    r:, error = open_resampler(INPUT_RATE, OUTPUT_RATE);
    defer close(*r);
    if error {
        print("%\n", error);
        exit(1);
    }
    streamed: [..] float32;
    defer array_free(streamed);
    rest: [] float32 = tone;
    while rest.count {
        piece := array_view(rest, 0, min(rest.count, 1000));
        error = process(*r, piece, *streamed);
        if error {
            print("%\n", error);
            exit(1);
        }
        rest.data += piece.count;
        rest.count -= piece.count;
    }
    error = flush(*r, *streamed);
    if error {
        print("%\n", error);
        exit(1);
    }
    print("streamed with %: % samples out\n", engine(r), streamed.count);

    // The output should be the same tone at the new rate.
    worst: float64;
    for out {
        expected := 0.5 * sin(TAU64 * FREQUENCY * it_index / OUTPUT_RATE);
        if it_index > 100 && it_index < out.count - 100 worst = max(worst, abs(cast(float64) it - expected));
    }
    same := streamed.count == out.count;
    for streamed if same && !(it == out[it_index]) same = false;
    print("largest difference from the ideal tone: % dB below the tone\n", -20 * log(worst / 0.5) / log(10.0));
    print("streaming gives the same samples: %\n", same);
    if worst > 1.0e-4 || !same || out.count != OUTPUT_RATE exit(1);
}
