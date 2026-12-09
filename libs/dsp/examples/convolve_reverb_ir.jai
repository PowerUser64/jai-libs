// A reverb by convolution: a synthetic two-second impulse response run on a stream, block by block, by a
// Partitioned_Convolver, which allocates nothing while processing. Checks the stream against a direct convolution.
// Build from libs/dsp: jaic examples/convolve_reverb_ir.jai -import_dir .. -o -exe .build/reverb && .build/reverb
#import "Basic";
#import "Math";
#import "dsp";

main :: () {
    RATE :: 48000;
    BLOCK :: 256;

    // Exponentially decaying noise, -60 dB after 1.5 s: a plain room's tail.
    ir := NewArray(2 * RATE, float32);
    defer array_free(ir);
    seed: u32 = 7;
    decay := log(1000.0) / (1.5 * RATE);
    for *ir {
        seed = seed * 1664525 + 1013904223;
        it.* = cast(float32) ((cast(float64) (seed >> 8) / (1 << 24) - 0.5) * exp(-decay * it_index) * 0.1);
    }

    reverb: Partitioned_Convolver(float32);
    init(*reverb, ir, BLOCK);
    defer close(*reverb);
    print("% samples of response in % partitions of %; latency % samples (% ms)\n", ir.count, reverb.partition_count, BLOCK, reverb.block_size, 1000.0 * reverb.block_size / RATE);

    // A few clicks, processed as a host would: fixed blocks, here of 480 samples.
    input := NewArray(RATE / 2, float32);
    defer array_free(input);
    for i: 0..3 input[i * 3000] = 1;
    output := NewArray(input.count, float32);
    defer array_free(output);
    start := Basic.current_time_monotonic();
    position := 0;
    while position < input.count {
        count := min(480, input.count - position);
        process(*reverb, array_view(input, position, count), array_view(output, position, count));
        position += count;
    }
    elapsed, _ := to_float64_seconds(Basic.current_time_monotonic() - start);
    print("Processed % s of audio in % ms\n", input.count / cast(float64) RATE, formatFloat(elapsed * 1000, trailing_width = 2));

    // The same by direct convolution, over a stretch where both are cheap to compare.
    check := 6000;
    reference := convolve_direct(array_view(input, 0, check), array_view(ir, 0, check));
    defer array_free(reference);
    worst: float64;
    for i: BLOCK..check - 1 worst = max(worst, abs(cast(float64) output[i] - reference[i - BLOCK]));
    print("Largest difference from direct convolution: %\n", formatFloat(worst, mode = .SCIENTIFIC));
    if worst > 1.0e-5 exit(1);
}

Basic :: #import "Basic";
