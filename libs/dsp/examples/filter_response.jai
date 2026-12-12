// The magnitude responses of four classic filter families: fourth-order lowpasses at 1 kHz, designed as second-order
// sections, printed as a table and as a text plot. Needs no arguments or files.
//
// From libs/dsp: jaic examples/filter_response.jai -import_dir .. -exe .build/filter_response && .build/filter_response
#import "Basic";
#import "Math";
#import "dsp";

RATE :: 48000.0;
CUTOFF :: 1000.0;

Family :: struct {
    name: string;
    sos: Sos;
    mark: u8;
}

main :: () {
    families := Family.[
        .{ "Butterworth", #run design_butterworth(4, CUTOFF, RATE), #char "b" },
        .{ "Chebyshev I, 1 dB", #run design_chebyshev1(4, 1, CUTOFF, RATE), #char "1" },
        .{ "Chebyshev II, 40 dB", #run design_chebyshev2(4, 40, CUTOFF * 2, RATE), #char "2" },
        .{ "Bessel", #run design_bessel(4, CUTOFF, RATE, norm = .MAGNITUDE), #char "e" },
    ];
    print("Fourth-order lowpasses at % Hz, % Hz sample rate (Chebyshev II's stopband starts at % Hz)\n\n", CUTOFF, RATE, 2 * CUTOFF);

    frequencies :: float64.[100, 500, 800, 1000, 1500, 2000, 3000, 5000, 10000, 20000];
    print("%", pad("Hz", 22));
    for frequencies print("% ", formatFloat(it, width = 7, trailing_width = 0));
    print("\n");
    for families {
        print("%", pad(it.name, 22));
        for f: frequencies print("% ", formatFloat(magnitude_db(it.sos, f, RATE), width = 7, trailing_width = 1));
        print("   (% sections, pole radius %)\n", it.sos.count, formatFloat(pole_radius(it.sos), trailing_width = 4));
    }

    // A plot: 0 dB at the top, -60 dB at the bottom, 100 Hz to 20 kHz on a log axis.
    print("\n");
    WIDTH :: 72;
    ROWS :: 21; // 3 dB a row
    grid: [ROWS][WIDTH] u8;
    for *row: grid for *row.* it.* = #char " ";
    for family: families {
        for x: 0..WIDTH - 1 {
            f := 100 * pow(cast(float64) 200, x / cast(float64) (WIDTH - 1));
            db := magnitude_db(family.sos, f, RATE);
            y := cast(int) (-db / 3 + 0.5);
            if y >= 0 && y < ROWS grid[y][x] = family.mark;
        }
    }
    for row, y: grid {
        label := ifx y % 5 == 0 then tprint("% dB", -3 * y) else "";
        print("% |%\n", pad(label, 7), cast(string) row);
    }
    print("        +%\n", repeat("-", WIDTH));
    print("         100 Hz%1%2\n", repeat(" ", WIDTH - 15), "20 kHz");
    print("b Butterworth, 1 Chebyshev I, 2 Chebyshev II, e Bessel\n");

    // A shelf is made from a slope and a gain, here while the program runs, as when a user turns a knob. Its gain is half of that, in dB, at its frequency.
    shelf, error := design_rbj(.LOW_SHELF, CUTOFF, RATE, rbj_q_from_slope(0.7, -7.5), gain_db = -7.5);
    if error || abs(magnitude_db(shelf, CUTOFF, RATE) + 3.75) > 1.0e-9 {
        print("A shelf of -7.5 dB has % dB at its frequency, not -3.75 %\n", magnitude_db(shelf, CUTOFF, RATE), error);
        exit(1);
    }

    // The defining property of a Butterworth filter: half power at the cutoff.
    db := magnitude_db(families[0].sos, CUTOFF, RATE);
    if abs(db + 3.0103) > 1.0e-4 {
        print("Butterworth gain at the cutoff is % dB, not -3.01\n", db);
        exit(1);
    }
}

// `s` padded with spaces to `width`, in temporary storage.
pad :: (s: string, width: int) -> string {
    return tprint("%1%2", s, repeat(" ", width - s.count));
}

// `s` repeated `n` times, in temporary storage.
repeat :: (s: string, n: int) -> string {
    builder: String_Builder;
    builder.allocator = temp;
    for 1..n append(*builder, s);
    return builder_to_string(*builder,, temp);
}
