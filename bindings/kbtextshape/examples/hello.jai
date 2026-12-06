// Shapes a line in three scripts with three fonts, and prints each run's glyphs and where they go.
//   jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
#import "Basic";
#import "kbtextshape";

FONTS :: #run tprint("%../tests/fonts/", #filepath); // Noto Sans subsets, OFL-1.1

main :: () {
    shaper: Shaper;
    defer close(*shaper);
    // In order of preference: each character uses the first font that has it.
    for string.["latin", "arabic", "devanagari"] {
        _, error := add_font_file(*shaper, tprint("%1%2.ttf", FONTS, it));
        if error {
            print("%\n", error);
            exit(1);
        }
    }

    text := "office مرحبا हिन्दी";
    shaped, error := shape(*shaper, text);
    defer free_shaped_text(*shaped);
    if error {
        print("%\n", error);
        exit(1);
    }

    // Units are font units; Noto Sans has 1000 per em, so at 16 px multiply by 0.016.
    pen := 0;
    for run: shaped.runs {
        print("% run, %, font %:\n", run.script, run.direction, run.font_index);
        for run.glyphs {
            print("  glyph %  from byte %  at x=%  y=%\n", formatInt(it.id, minimum_digits = 4, padding = #char " "), it.cluster, pen + it.x_offset, it.y_offset);
            pen += it.x_advance;
        }
    }
    print("% glyphs, % font units wide\n", shaped.glyphs.count, total_advance(shaped.glyphs));
}
