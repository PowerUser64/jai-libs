// A three-band equalizer: a low shelf, a bell and a high shelf, designed at compile time and run as one cascade in
// float32 blocks, with a smoothed output gain. It measures the gain at a few frequencies and compares it with the
// design, less 1 dB of output trim. Needs no arguments or files.
//
// From libs/dsp: jaic examples/eq.jai -import_dir .. -exe .build/eq && .build/eq
#import "Basic";
#import "Math";
#import "dsp";

RATE :: 48000.0;
BLOCK :: 240; // 200 blocks a second

// The bands, as RBJ cookbook biquads, computed by the compiler.
EQ :: #run -> Sos {
    sos: Sos;
    add_section(*sos, design_rbj(.LOW_SHELF, 120, RATE, rbj_q_from_slope(1, 4), gain_db = 4));
    add_section(*sos, design_rbj(.PEAKING, 1000, RATE, rbj_q_from_bandwidth(1, 1000, RATE), gain_db = -6));
    add_section(*sos, design_rbj(.HIGH_SHELF, 8000, RATE, rbj_q_from_slope(1, 3), gain_db = 3));
    return sos;
};

main :: () {
    eq: Sos_Filter(float32);
    init(*eq, EQ);
    // An output trim, gliding from 0 dB to -1 dB with a 20 ms time constant, as when a user turns a knob.
    TRIM_DB :: -1.0;
    output_gain: Smoother;
    init(*output_gain, time_ms = 20, rate = RATE, value = 1);

    print("frequency   designed   measured\n");
    worst: float64;
    // Even frequencies, so that half a second holds whole cycles.
    for frequency: float64.[40, 120, 400, 1000, 2500, 8000, 16000] {
        reset(*eq);
        reset(*output_gain, 1);
        set_target(*output_gain, cast(float32) pow(10, TRIM_DB / 20));
        // One second of a sine through the EQ, block by block, as an audio callback would.
        block: [BLOCK] float32;
        re, im, power: float64;
        n := 0;
        for 1..cast(int) RATE / BLOCK {
            for *block {
                it.* = cast(float32) sin(TAU64 * frequency * n / RATE);
                n += 1;
            }
            process(*eq, block);
            apply(*output_gain, block);
            // Measure over the second half, after the filter has settled: a whole number of cycles of each tone.
            if n > cast(int) RATE / 2 for block {
                k := n - BLOCK + it_index;
                re += it * sin(TAU64 * frequency * k / RATE);
                im += it * cos(TAU64 * frequency * k / RATE);
                power += 0.5;
            }
        }
        measured := 10 * log(cast(float64) (re * re + im * im) / (power * power)) / log(cast(float64) 10);
        designed := magnitude_db(EQ, frequency, RATE) + TRIM_DB;
        worst = max(worst, abs(measured - designed));
        print("%  %  %\n", formatFloat(frequency, width = 8, trailing_width = 0),
              formatFloat(designed, width = 6, trailing_width = 2), formatFloat(measured, width = 6, trailing_width = 2));
    }
    // A float32 cascade and a one-second measurement agree with the float64 design to well under 0.01 dB.
    if worst > 0.01 {
        print("measured and designed gains differ by % dB\n", worst);
        exit(1);
    }
    print("measured within % dB of the design\n", formatFloat(worst, trailing_width = 5));
}
