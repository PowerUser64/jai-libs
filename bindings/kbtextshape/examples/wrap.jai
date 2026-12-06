// Wraps a paragraph to a width: shapes it once, then breaks lines only where Unicode allows (find_breaks), measuring
// with the shaped advances. Prints each line and its width.
//   jaic examples/wrap.jai -import_dir .. -exe examples/wrap.bin && ./examples/wrap.bin
#import "Basic";
#import "String";
#import "kbtextshape";

FONTS :: #run tprint("%../tests/fonts/", #filepath);

main :: () {
    shaper: Shaper;
    defer close(*shaper);
    _, error := add_font_file(*shaper, tprint("%latin.ttf", FONTS));
    if error {
        print("%\n", error);
        exit(1);
    }

    text := "The office staff affirmed their fluffy waffle fixation, flawlessly, in fifty-five fine fonts.";
    WIDTH :: 12000; // font units: 12 em

    shaped, shape_error := shape(*shaper, text);
    defer free_shaped_text(*shaped);
    if shape_error {
        print("%\n", shape_error);
        exit(1);
    }

    // The advance of each byte's glyphs, by cluster, so any byte range can be measured.
    advance_at := NewArray(text.count + 1, int,, temp);
    for shaped.glyphs advance_at[it.cluster] += it.x_advance;
    width_of :: (advances: [] int, from: int, to: int) -> int {
        w := 0;
        for from..to - 1 w += advances[it];
        return w;
    }

    line_start, last_fit := 0, -1;
    for b: find_breaks(text,, temp) {
        if !(b.flags & .LINE_SOFT) continue;
        if width_of(advance_at, line_start, b.position) > WIDTH && last_fit > line_start {
            print("|%| %\n", slice(text, line_start, last_fit - line_start), width_of(advance_at, line_start, last_fit));
            line_start = last_fit;
        }
        last_fit = b.position;
    }
    print("|%| %\n", slice(text, line_start, text.count - line_start), width_of(advance_at, line_start, text.count));
}
