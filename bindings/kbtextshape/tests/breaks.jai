// Texts that need more breaks at once than kb_text_shape 2.33 has room for: it kept 8, and wrote a ninth over its own state. Then the boundary
// at the end was missing, and the state's direction was nonsense. header_changes.jai has the fix. The texts come from fuzzing, and the boundaries
// expected are worked out from UAX #29: a grapheme starts at each character but the combining marks, U+0300, after something they join to.
#import "Basic";
#import "Extensions/Testing";
#import "kbtextshape";
C_Breaks :: #import "kbtextshape/c";

// The places where a grapheme starts, and the end, as "0 1 4".
grapheme_starts :: (text: string) -> string {
    out: String_Builder;
    for find_breaks(text,, temp) if it.flags & .GRAPHEME print_to_builder(*out, "% ", it.position);
    result := builder_to_string(*out,, temp);
    result.count = max(result.count - 1, 0);
    return result;
}

nine_breaks_at_once :: (t: *Test) {
    // U+0038, U+D71C (3 bytes), U+261D (3), "(", a mark on it (2), a control character (1), a mark on its own (2), and "a".
    expect_equal(grapheme_starts("8\uD71C\u261D(\u0300\u0001\u0300a"), "0 1 4 7 10 11 13 14");
    // U+0039, ".", U+B003 twice, a mark, a control character, a mark on its own, and "a".
    expect_equal(grapheme_starts("9.\uB003\uB003\u0300\u0001\u0300a"), "0 1 2 5 10 11 13 14");
} @test

// The same through the raw C API, with bytes after the state that have to stay as they are. Nobody takes the breaks in the second round, so there
// are more than there's room for, whatever the room: some are lost, and still nothing else is written.
breaks_stay_in_their_place :: (t: *Test) {
    Guarded :: struct {
        state: C_Breaks.break_state;
        guard: [4096] u8;
    }
    POINTS :: s32.[0x38, 0xD71C, 0x261D, 0x28, 0x300, 0x1, 0x300, 0x61];
    SIZES :: s32.[1, 3, 3, 1, 2, 1, 2, 1];
    g := New(Guarded);
    defer free(g);
    for take: bool.[true, false] for direction: u32.[0, 1, 2] for repeats: int.[1, 100] {
        memset(g.guard.data, 0x5A, g.guard.count);
        C_Breaks.BreakBegin(*g.state, direction, 0, 1);
        most: u32;
        position: s32;
        wrong := 0;
        for 1..repeats for point, i: POINTS {
            last := it == repeats && i == POINTS.count - 1;
            C_Breaks.BreakAddCodepoint(*g.state, point, SIZES[i], ifx last then cast(s32) 1 else 0);
            position += SIZES[i];
            most = max(most, g.state.BreakCount);
            found: C_Breaks.break_info;
            if take while C_Breaks.Break(*g.state, *found) if found.Position < 0 || found.Position > position wrong += 1;
        }
        expect_equal(g.state.CurrentPosition, cast(u32) position);
        expect(g.state.ParagraphDirection <= 2, tprint("direction %", g.state.ParagraphDirection));
        expect(most <= g.state.Breaks.count, tprint("% breaks in % places", most, g.state.Breaks.count));
        // What can be there at once when each character's breaks are taken: see header_changes.jai.
        if take expect(most <= 19, tprint("% breaks at once", most));
        // This text needs 9 with the direction detected. With only 8 places and the check, one of them would be lost.
        if take && direction == 0 && repeats == 1 expect_equal(most, 9);
        expect_equal(wrong, 0);
        touched := 0;
        for g.guard if it != 0x5A touched += 1;
        expect_equal(touched, 0);
    }
} @test
