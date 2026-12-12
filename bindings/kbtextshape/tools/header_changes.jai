// The changes to kb_text_shape.h. build_libs.jai compiles the changed copy, and generate.jai reads it, as one struct is larger. Upstream's
// own header stays in vendor/include.
//
// Breaks inside emoji. Without these two, 1,555 of the 5,225 emoji in Unicode 17's emoji-test.txt got a break inside.
//   Graphemes (UAX #29, GB11). An emoji after a joiner went back to the start state rather than to the one for an emoji, so
//     a second joiner linked nothing. This is the change of upstream's pull request #114, by Kelimion, open on 2026-12-11:
//     https://github.com/JimmyLefevre/kb/pull/114. kb_text_shape is under the zlib license, and so is the change.
//   Lines (UAX #14, LB8a: no break after a joiner). "No break here" was noted for every character, but the breaks themselves
//     only for those that aren't skipped, as joiners and U+FE0F are. So after a skipped character, the note was one
//     place off. This change is ours, as are the next two.
//
// Room for breaks. kbts_break_state kept 8 breaks, and nothing stopped a ninth from being written over the members after them.
//   Valid text can need 9, such as "8\uD71C\u261D(\u0300\u0001\u0300a". How many there can be: kbts__DoBreak adds one at most. Each character
//     calls it at most 7 times (a line, a word, a script, a direction, two for the paragraph's direction, and what's left of the flags), and the end
//     of the text 4 times more (a line, and three for the flags). The last character and the end come in one call, so that's 7 + 11, and one from
//     kbts_BreakBegin: 19. There is room for 32.
//   A caller that doesn't take the breaks after each character can still need more. So the place is checked before the write: the earliest break
//     is then lost, and nothing is overwritten.
//
// Classes over 31. KBTS__IN_SET shifted a 32-bit 1 by the class, and Indic classes go up to 36, for which C has no answer. x86 and ARM take 36 as 4,
//   which is the virama's class. In 165,480 short Indic texts with such characters, no glyph came out differently without the shift, so this is for
//   compilers, which may assume that it never happens. A class over 31 is in no set of 32 now.
#import "Basic";
#import "String";

change_header :: (header: string) -> string {
    // The row is for an emoji coming in, and the column that changes for the state "emoji, extends, joiner".
    GRAPHEMES       :: "  /* 16 */ {24,24,24,24,24,24,24,16,24,24, 0,24, 8},\n";
    GRAPHEMES_FIXED :: "  /* 16 */ {24,24,24,24,24,24,24,16,24,24, 8,24, 8}, // jai-libs: upstream's pull request #114; state 10 gave 0\n";

    LINES       :: "      State->LineBreak3PositionOffset += (kbts_s16)(PositionOffset3 - PositionOffset2);\n";
    LINES_FIXED :: #string END
      State->LineBreak3PositionOffset += (kbts_s16)(PositionOffset3 - PositionOffset2);
      // jai-libs: LineBreaks doesn't shift for a skipped character, so this mustn't either. Only the place after it is new.
      LineUnbreaksAsync = (State->LineUnbreaksAsync & ~(kbts_u64)0xFFFF) | (LineUnbreaksAsync & 0xFFFF);
END;

    ROOM       :: "  kbts_break Breaks[8];\n";
    ROOM_FIXED :: "  kbts_break Breaks[32]; // jai-libs: 8 were too few for some text\n";

    WRITE       :: "    State->Breaks[State->BreakCount] = Break;\n    State->BreakCount += !Matched;\n";
    WRITE_FIXED :: #string END
    // jai-libs: written without looking whether there's room, and also if it had been matched.
    if(!Matched && (State->BreakCount < KBTS__ARRAY_LENGTH(State->Breaks)))
    {
      State->Breaks[State->BreakCount++] = Break;
    }
END;

    SETS       :: "#define KBTS__IN_SET(X, Set) ((1u << (X)) & (Set))\n";
    SETS_FIXED :: "#define KBTS__IN_SET(X, Set) ((((kbts_u32)(X) < 32) ? (1u << (X)) : 0u) & (Set)) // jai-libs: was a shift by any class\n";

    MARK :: "// Changed by jai-libs: see bindings/kbtextshape/tools/header_changes.jai there. This isn't the original file.\n";
    text := header;
    text = replace_once(text, GRAPHEMES, GRAPHEMES_FIXED);
    text = replace_once(text, LINES, LINES_FIXED);
    text = replace_once(text, ROOM, ROOM_FIXED);
    text = replace_once(text, WRITE, WRITE_FIXED);
    text = replace_once(text, SETS, SETS_FIXED);
    return join(MARK, text);
}

// Stops the build if `before` isn't there exactly once, so that an upgrade can't silently leave a change out.
replace_once :: (text: string, before: string, after: string) -> string {
    found, left, right := split_from_left(text, before);
    if !found || contains(right, before) {
        print("error: kb_text_shape.h changed upstream: expected this once:\n%\n", before);
        exit(1);
    }
    return join(left, after, right);
}
