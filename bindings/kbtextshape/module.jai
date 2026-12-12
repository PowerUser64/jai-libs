// kb_text_shape: Unicode text segmentation and OpenType shaping, the step between a string and the glyphs to draw.
// Give a [Shaper] your fonts, [shape] a UTF-8 string, and get back glyph IDs with their positions, split into runs of
// one script, direction and font, the way HarfBuzz would shape them. It reads the fonts' OpenType tables itself; it
// doesn't rasterize, and it doesn't wrap lines (though [find_breaks] says where a line may break).
//
// ```jai,no_run
// shaper: Shaper;
// defer close(*shaper);
// _, error := add_font_file(*shaper, "NotoSans-Regular.ttf");
// assert(!error, error);
//
// shaped:, error = shape(*shaper, "office");
// defer free_shaped_text(*shaped);
// for shaped.glyphs print("glyph % from byte %, advance %\n", it.id, it.cluster, it.x_advance);
// ```
//
// Memory: kb_text_shape allocates its shaping state and its parsed copy of each font with `malloc`, not
// `context.allocator`, and [close] frees them; what [shape] and [find_breaks] return comes from `context.allocator`.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "kbtextshape/c";`, which is the module this
// one uses, so `shaper.handle` and `*font.raw` pass straight to it.

#import "Basic";
#import "File";
#import "Sort";
#import "Math";

#load "enums.jai";

#load "raw.jai";

#load "bidi.jai";

#scope_export

// The version of kb_text_shape in the archive.
kbtextshape_version :: () -> string {
    return "2.33";
} @UseResult

// The direction text flows in. `.DONT_KNOW` means "find out from the text".
Kbts_Direction :: enum u32 {
    DONT_KNOW :: 0;
    LTR :: 1;
    RTL :: 2;
}

// What a boundary in the text is. [find_breaks] reports several kinds at once, and a [Glyph_Run] has the kinds that
// fall at its start.
Kbts_Break_Flags :: enum_flags u32 {
    DIRECTION :: 0x1; // The direction changes here.
    SCRIPT :: 0x2; // The script changes here. Digits and punctuation belong to the script around them.
    GRAPHEME :: 0x4; // A grapheme (a user-perceived character) starts here: where a caret may stop.
    WORD :: 0x8; // A word starts here. Not for CJK, which needs dictionaries kb_text_shape lacks.
    LINE_SOFT :: 0x10; // A line may wrap here.
    LINE_HARD :: 0x20; // A line must break here: the text before ends a paragraph.
    MANUAL :: 0x40;
    PARAGRAPH_DIRECTION :: 0x80; // A paragraph's direction is set here.
}

// How strictly Japanese text keeps line breaks away from small kana and some punctuation. Unicode defines no
// difference between `.NORMAL` and `.LOOSE`, and they behave the same.
Japanese_Line_Breaks :: enum u8 {
    STRICT :: 0;
    NORMAL :: 1;
    LOOSE :: 2;
}

// ---- Fonts ----------------------------------------------------------------------------------------------------------

// One parsed TrueType or OpenType font, for its metrics and character coverage. The fields are in font units, which
// [shape] also uses: multiply by `pixel_size / units_per_em` for pixels. Release it with [close].
Kbts_Font :: struct {
    raw: C.font; // kb_text_shape's own font; its tables are a parsed copy in memory it allocated.

    units_per_em: int;
    ascent: int; // Above the baseline: positive.
    descent: int; // Below the baseline: negative, as the font stores it.
    line_gap: int; // Extra space between lines. Line height is `ascent - descent + line_gap`.
    cap_height: int; // 0 when the font doesn't say.
    x_min, y_min, x_max, y_max: int; // The box around every glyph.
}

// Parses font `index` of `data`, a .ttf, .otf, .ttc or .otc file's bytes. The font keeps its own copy of what it
// needs, so `data` may be freed afterwards. Fails on data that isn't a font and on an index past the collection's end.
//
// ```jai,no_run
// bytes: [] u8; // a font file's contents
// font, error := open_font(bytes);
// defer close(*font);
// assert(!error, error);
// print("% units per em, 'A' is glyph %\n", font.units_per_em, glyph_id(*font, #char "A"));
// ```
open_font :: (data: [] u8, index := 0) -> Kbts_Font, error: string {
    count, error := font_count(data);
    if error return .{}, error;
    if index < 0 || index >= count return .{}, tprint("kbtextshape.open_font: there is no font % in this data, which holds %", index, count);

    font: Kbts_Font;
    font.raw = C.FontFromMemory(data.data, cast(s32) data.count, cast(s32) index, null, null);
    if !C.FontIsValid(*font.raw) {
        reason := load_error_text(font.raw.Error);
        C.FreeFont(*font.raw);
        return .{}, tprint("kbtextshape.open_font: %", reason);
    }
    info: C.font_info2_2;
    info.Base.Size = size_of(C.font_info2_2);
    C.GetFontInfo2(*font.raw, cast(*C.font_info2) *info);
    if !info.UnitsPerEm {
        C.FreeFont(*font.raw);
        return .{}, "kbtextshape.open_font: the font has no usable head table: it may be truncated";
    }
    font.units_per_em = info.UnitsPerEm;
    font.ascent, font.descent, font.line_gap = info.Ascent, info.Descent, info.LineGap;
    font.cap_height = info.CapitalHeight;
    font.x_min, font.y_min, font.x_max, font.y_max = info.XMin, info.YMin, info.XMax, info.YMax;
    return font, "";
} @Opens

// Reads the file at `path` and parses font `index` in it, as [open_font] does.
open_font_file :: (path: string, index := 0) -> Kbts_Font, error: string {
    data, ok := read_entire_file(path, log_errors = false);
    if !ok return .{}, tprint("kbtextshape.open_font_file: can't read %", path);
    defer free(data);
    font, error := open_font(cast([] u8) data, index);
    if error return .{}, tprint("% (%)", error, path);
    return font, "";
} @Opens

// Frees the font. Safe twice, and on a zero value. A font given to a [Shaper] belongs to it: don't close that one.
close :: (font: *Kbts_Font) {
    if font.raw.Blob C.FreeFont(*font.raw);
    font.* = .{};
}

// How many fonts `data` holds: 1 for a plain font file, more for a collection. An error for data that isn't a font.
font_count :: (data: [] u8) -> int, error: string {
    if data.count < 12 return 0, "kbtextshape: this data is too short to be a font";
    if data.count > S32_MAX return 0, "kbtextshape: fonts over 2 GB aren't supported";
    count := C.FontCount(data.data, cast(s32) data.count);
    if count <= 0 return 0, "kbtextshape: this data isn't a TrueType or OpenType font or collection";
    return count, "";
} @UseResult

// The glyph the font's character map gives `codepoint`, or 0 (the "missing" glyph) if it has none. Shaping can still
// choose other glyphs: this is only the starting point. 0 on a zero font.
glyph_id :: (font: *Kbts_Font, codepoint: u32) -> u16 {
    if !C.FontIsValid(*font.raw) return 0;
    return cast(u16) C.CodepointToGlyphId(*font.raw, cast(s32) codepoint);
} @UseResult

// True if the font can display all of `text`, taking into account the other ways Unicode can write the same text
// (é as one character, or as e and a combining accent). False on a zero font, and for text that isn't UTF-8.
covers :: (font: *Kbts_Font, text: string) -> bool {
    if !C.FontIsValid(*font.raw) return false;
    test: C.font_coverage_test;
    C.FontCoverageTestBegin(*test, *font.raw);
    rest := text;
    while rest {
        decoded := C.DecodeUtf8(rest.data, cast(u64) rest.count);
        if !decoded.Valid return false;
        C.FontCoverageTestCodepoint(*test, decoded.Codepoint);
        advance(*rest, decoded.SourceCharactersConsumed);
    }
    return C.FontCoverageTestEnd(*test) != 0;
} @UseResult

// The font's family name, such as "Noto Sans", in temporary storage. Empty if the font has no English or Unicode name.
font_family :: (font: *Kbts_Font) -> string {
    if !C.FontIsValid(*font.raw) return "";
    ENGLISH_US :: 0x409;
    for id: u32.[ENGLISH_US, 0] {
        length := C.LookupFontString(*font.raw, cast(u32) C.font_info_string_id_enum.FAMILY, cast(u16) id, null, 0);
        if length <= 0 continue;
        name := talloc_string(length);
        name.count = C.LookupFontString(*font.raw, cast(u32) C.font_info_string_id_enum.FAMILY, cast(u16) id, name.data, length);
        if name.count > length name.count = length;
        return name;
    }
    return "";
} @UseResult

// ---- Shaping --------------------------------------------------------------------------------------------------------

// Shapes text with a list of fonts. Add fonts with [add_font] in order of preference: each piece of text uses the
// first font that covers it, so put the main font first and fallbacks after. A zero value is ready to use. Release it
// with [close], which also frees its fonts.
//
// Not safe to share between threads. Separate shapers may run on separate threads.
Shaper :: struct {
    handle: *C.shape_context;
    fonts: [..] *Kbts_Font; // In the order added: a [Glyph_Run]'s `font_index` indexes this. Owned by the shaper.
    font_handles: [..] u32; // kb_text_shape's handle for each font, for variations.
    allocator: Allocator;
    run_contexts: [..] Run_Context; // Beside `fonts`: what shapes a run of mixed-direction text. Made when first needed.
    variations: [..] Font_Variation; // What [set_variation] was given, for contexts made later.

    // A shaping context with one font. kb_text_shape chooses no font for a run whose direction and script it's told.
    Run_Context :: struct {
        handle: *C.shape_context;
        font_handle: u32;
    }
    Font_Variation :: struct {
        font_index: int;
        tag: u32;
        value: float;
    }
}

// Parses font `index` of `data` and adds it to the end of the shaper's list, as the least preferred so far. Returns its
// place in [Shaper].fonts. The shaper keeps its own copy, so `data` may be freed afterwards. To draw the glyphs, give
// the same bytes to your rasterizer: glyph IDs are the font's own.
add_font :: (shaper: *Shaper, data: [] u8, index := 0) -> font_index: int, error: string {
    font, error := open_font(data, index);
    if error return -1, error;
    font_index, the_error := adopt_font(shaper, font);
    return font_index, the_error;
}

// Reads the file at `path` and adds font `index` in it, as [add_font] does.
add_font_file :: (shaper: *Shaper, path: string, index := 0) -> font_index: int, error: string {
    font, error := open_font_file(path, index);
    if error return -1, error;
    font_index, the_error := adopt_font(shaper, font);
    return font_index, the_error;
}

// Sets a variation axis of a variable font in the shaper, such as `"wght"` to 700, for the shaping that follows.
// Returns false if the font has no such axis. Values outside the axis' range are clamped.
set_variation :: (shaper: *Shaper, font_index: int, axis: string, value: float) -> bool {
    if font_index < 0 || font_index >= shaper.fonts.count return false;
    tag, ok := tag_value(axis);
    if !ok return false;
    if C.ShapeSetFontVariation(shaper.handle, shaper.font_handles[font_index], tag, value) <= 0 return false;
    own := *shaper.run_contexts[font_index];
    if own.handle C.ShapeSetFontVariation(own.handle, own.font_handle, tag, value);
    for * shaper.variations {
        if it.font_index != font_index || it.tag != tag continue;
        it.value = value;
        return true;
    }
    push_allocator(shaper.allocator);
    array_add(*shaper.variations, .{ font_index, tag, value });
    return true;
}

// Frees the shaper and the fonts it holds. Safe twice, and on a zero value.
close :: (shaper: *Shaper) {
    if !shaper.allocator.proc {
        shaper.* = .{};
        return;
    }
    push_allocator(shaper.allocator);
    if shaper.handle C.DestroyShapeContext(shaper.handle);
    for shaper.run_contexts if it.handle C.DestroyShapeContext(it.handle);
    array_free(shaper.run_contexts);
    array_free(shaper.variations);
    for shaper.fonts {
        close(it);
        free(it);
    }
    array_free(shaper.fonts);
    array_free(shaper.font_handles);
    shaper.* = .{};
}

// An OpenType feature to turn on or off, or to set to a value, for some or all of the text: `.{"liga", 0}` turns off
// standard ligatures, `.{"smcp", 1}` turns on small capitals, `.{"salt", 2}` picks the second alternate. The range is
// in bytes of the text, from `start` up to `end`, where `end = -1` means the end of the text.
Feature :: struct {
    tag: string; // Four characters at most, such as "kern"; shorter ones are padded with spaces.
    value: s32 = 1;
    start := 0;
    end := -1;
}

// How to shape. The defaults detect everything from the text.
Shape_Options :: struct {
    // The paragraph's direction, which decides how runs of the other direction sit in it. `.DONT_KNOW` takes the
    // direction of the first letter that has one.
    direction := Kbts_Direction.DONT_KNOW;
    // Picks the fonts' rules for a language, such as Japanese or Serbian letterforms. `.DONT_KNOW` uses their defaults.
    language := Kbts_Language.DONT_KNOW;
    // `.DONT_KNOW` splits the text by script and direction. Anything else turns that off and shapes all of the text as
    // one run in this script, flowing in `direction`, or in the script's own direction when that is `.DONT_KNOW`. Text
    // still splits between fonts.
    script := Kbts_Script.DONT_KNOW;
    // Applied in order, so a later one wins over an earlier one for the same tag.
    features: [] Feature;
}

// One glyph to draw. Positions are in font units, y up. Draw it at the pen position plus the offset, then move the pen
// by the advance.
Shaped_Glyph :: struct {
    id: u16; // The glyph's index in its run's font.
    cluster: s32; // Byte offset in the text of the first character this glyph came from.
    x_advance: s32;
    y_advance: s32;
    x_offset: s32;
    y_offset: s32;
}

// A stretch of glyphs in one font, script and level, so in one direction. Its glyphs are in visual order, left to right, even in a
// right-to-left run.
Glyph_Run :: struct {
    glyphs: [] Shaped_Glyph; // A view into [Shaped_Text].glyphs.
    font_index: int; // Which of [Shaper].fonts to draw them with.
    script: Kbts_Script;
    direction: Kbts_Direction;
    paragraph_direction: Kbts_Direction;
    flags: Kbts_Break_Flags; // The boundaries at the run's start: `.LINE_HARD` means it starts a new line.
    level: u8; // The embedding level (UAX #9): even is left to right, odd right to left. [visual_order] places runs by it.
}

// What [shape] returns. Runs come in the order of the text: [visual_order] gives their places on a line. `glyphs` holds every run's glyphs, one run after another. Release it with [free_shaped_text].
Shaped_Text :: struct {
    glyphs: [] Shaped_Glyph;
    runs: [] Glyph_Run;
    allocator: Allocator;
}

// Shapes `text`, UTF-8, with the shaper's fonts: splits it into runs by script, direction and font, then applies each
// font's OpenType rules, such as ligatures, kerning, Arabic joining and Indic reordering. The result comes from
// `context.allocator`; release it with [free_shaped_text].
//
// Fails if the shaper has no font, if `text` isn't valid UTF-8, if a feature's range doesn't fall on character
// boundaries, and if kb_text_shape runs out of memory.
//
// ```jai,no_run
// shaper: Shaper;
// defer close(*shaper);
// add_font_file(*shaper, "NotoSans-Regular.ttf");
// shaped, error := shape(*shaper, "Hello, world", .{ features = .[.{ tag = "kern", value = 0 }] });
// defer free_shaped_text(*shaped);
// x := 0;
// for run: shaped.runs for run.glyphs {
//     print("glyph % of font % at %,%\n", it.id, run.font_index, x + it.x_offset, it.y_offset);
//     x += it.x_advance;
// }
// ```
shape :: (shaper: *Shaper, text: string, options := Shape_Options.{}) -> Shaped_Text, error: string {
    if !shaper.fonts.count return .{}, "kbtextshape.shape: the shaper has no font; add one with add_font";
    if text.count > S32_MAX return .{}, "kbtextshape.shape: text over 2 GB isn't supported";
    if !is_valid_utf8(text) return .{}, "kbtextshape.shape: the text isn't valid UTF-8";

    // Where features start and stop, so that each piece of text goes in with the features covering it pushed.
    cuts: [..] int;
    cuts.allocator = temp;
    array_add(*cuts, 0, text.count);
    tags := NewArray(options.features.count, u32,, temp);
    for options.features {
        ok: bool;
        tags[it_index], ok = tag_value(it.tag);
        if !ok return .{}, tprint("kbtextshape.shape: \"%\" isn't a feature tag: use up to four ASCII characters", it.tag);
        start, end := feature_range(it, text.count);
        if start < 0 || start > end return .{}, tprint("kbtextshape.shape: the range of feature % is outside the text", it.tag);
        if !on_boundary(text, start) || !on_boundary(text, end) return .{}, tprint("kbtextshape.shape: the range of feature % cuts a character", it.tag);
        array_add(*cuts, start, end);
    }
    quick_sort(cuts, x => x);

    glyphs: [..] Shaped_Glyph;
    runs: [..] Pending_Run;
    runs.allocator = temp;
    shape_error: string;
    if options.script == .DONT_KNOW && options.direction != .RTL && !has_long_paragraph(text) && !may_need_bidi(text) {
        // All of it is left to right, so kb_text_shape can split it itself.
        ctx := shaper.handle;
        C.ShapeBegin(ctx, cast(u32) options.direction, cast(u32) options.language);
        push_text(ctx, text, 0, text.count, options.features, tags, cuts);
        C.ShapeEnd(ctx);
        shape_error = take_runs(shaper, ctx, *glyphs, *runs);
    } else {
        for split_into_runs(shaper, text, options) {
            shape_error = shape_one_run(shaper, text, it, options, tags, cuts, *glyphs, *runs);
            if shape_error break;
        }
    }
    if shape_error {
        array_free(glyphs);
        return .{}, shape_error;
    }

    result: Shaped_Text;
    result.allocator = context.allocator;
    result.glyphs = glyphs;
    result.runs = NewArray(runs.count, Glyph_Run);
    for runs {
        result.runs[it_index] = it.run;
        end := ifx it_index + 1 < runs.count then runs[it_index + 1].first else glyphs.count;
        result.runs[it_index].glyphs = array_view(result.glyphs, it.first, end - it.first);
    }
    return result, "";
}

// Frees what [shape] returned, under the allocator it came from, and zeroes it. Safe twice, and on a zero value.
free_shaped_text :: (shaped: *Shaped_Text) {
    if !shaped.allocator.proc {
        shaped.* = .{};
        return;
    }
    push_allocator(shaped.allocator);
    array_free(shaped.glyphs);
    array_free(shaped.runs);
    shaped.* = .{};
}

// The sum of the glyphs' horizontal advances: how wide the text is, in font units.
total_advance :: (glyphs: [] Shaped_Glyph) -> int {
    total := 0;
    for glyphs total += it.x_advance;
    return total;
} @UseResult

// ---- Segmentation ---------------------------------------------------------------------------------------------------

// A boundary in the text, from [find_breaks].
Text_Break :: struct {
    position: int; // A byte offset in the text: the boundary is just before this byte.
    flags: Kbts_Break_Flags; // Every kind of boundary at this position.
    direction: Kbts_Direction; // The direction from here on, when `flags` has `.DIRECTION`.
    paragraph_direction: Kbts_Direction; // When `flags` has `.PARAGRAPH_DIRECTION`.
    script: Kbts_Script; // The script from here on, when `flags` has `.SCRIPT`.
}

// Finds the boundaries in `text` by Unicode's rules: graphemes, words, line-break opportunities, and changes of
// direction and script, sorted by position, with all kinds at one position merged into one [Text_Break]. `direction`
// is the paragraph's, as in [Shape_Options]. The end of the text counts as a boundary too. The result comes from
// `context.allocator`. Invalid UTF-8 gives `.[]`.
//
// ```jai
// breaks := find_breaks("Hi there",, temp);
// words: [..] int;
// for breaks if it.flags & .WORD array_add(*words, it.position);
// assert(words.count == 4 && words[1] == 2 && words[2] == 3 && words[3] == 8); // "Hi", " ", "there", the end
// ```
find_breaks :: (text: string, direction := Kbts_Direction.DONT_KNOW, japanese := Japanese_Line_Breaks.NORMAL) -> [] Text_Break {
    if !text || text.count > S32_MAX || !is_valid_utf8(text) return .[];
    raw := break_text(text, direction, japanese);
    changes := direction_changes(text, direction);
    next_change := 0;
    merged: [..] Text_Break;
    for raw {
        // Directions come from bidi.jai.
        flags := it.Flags & ~cast(u32) (Kbts_Break_Flags.DIRECTION | .PARAGRAPH_DIRECTION);
        if !flags continue;
        while next_change < changes.count && changes[next_change].position < it.Position {
            array_add(*merged, changes[next_change]);
            next_change += 1;
        }
        b := Text_Break.{ position = it.Position };
        if next_change < changes.count && changes[next_change].position == it.Position {
            b = changes[next_change];
            next_change += 1;
        }
        b.flags |= cast(Kbts_Break_Flags) flags;
        b.script = cast(Kbts_Script) it.Script;
        array_add(*merged, b);
    }
    for next_change..changes.count - 1 array_add(*merged, changes[it]);
    return merged;
}

// The embedding level of each byte of `text` by Unicode's Bidirectional Algorithm (UAX #9), with explicit controls and isolates:
// even is left to right, odd right to left. All bytes of a character have its level. `direction` is the paragraphs', and
// `.DONT_KNOW` takes each one's from its first letter. White space at the end of a paragraph has the paragraph's level; if you
// wrap lines, give white space at the end of a line its paragraph's level too (rule L1). [visual_order] then says where
// everything goes. The result comes from `context.allocator`. Invalid UTF-8 gives `.[]`.
//
// ```jai
// levels := find_levels("ab אב",, temp); // two Latin letters, a space, and two Hebrew letters of two bytes each
// assert(levels.count == 7 && levels[2] == 0 && levels[3] == 1 && levels[6] == 1);
// ```
find_levels :: (text: string, direction := Kbts_Direction.DONT_KNOW) -> [] u8 {
    if !text || text.count > S32_MAX || !is_valid_utf8(text) return .[];
    result := NewArray(text.count, u8);
    if direction != .RTL && !may_need_bidi(text) return result;
    decoded := decode(text);
    resolved := resolve_bidi(decoded.codepoints, direction);
    for level, i: resolved.levels {
        for decoded.offsets[i]..decoded.offsets[i + 1] - 1 result[it] = level;
    }
    return result;
}

// The order in which parts of one line stand, from left to right (UAX #9, rule L2). `levels` has each part's level, in the order of
// the text, such as [Glyph_Run].level for the runs of a line. `order[0]` is the index of the leftmost part. The glyphs in a run
// are already in their order, so only the runs move. The result comes from `context.allocator`.
//
// ```jai
// // "he said CAR 12", with the capitals right to left, in a left-to-right paragraph: the number goes left of the word.
// order := visual_order(u8.[0, 1, 2],, temp);
// assert(order[0] == 0 && order[1] == 2 && order[2] == 1);
// ```
visual_order :: (levels: [] u8) -> [] int {
    order := NewArray(levels.count, int);
    order_by_level(levels, order);
    return order;
} @UseResult

// The same for runs on one line, such as `shaped.runs` of a text without line breaks.
visual_order :: (runs: [] Glyph_Run) -> [] int {
    levels := NewArray(runs.count, u8,, temp);
    for runs levels[it_index] = it.level;
    order := visual_order(levels);
    return order;
} @UseResult

// The direction and script of the first letters in `text` that have one. Only meaningful for text in one script and
// direction; for anything else, use [find_breaks] or let [shape] split it.
//
// ```jai
// direction, script := guess_text_properties("שלום");
// assert(direction == .RTL && script == .HEBREW);
// ```
guess_text_properties :: (text: string) -> Kbts_Direction, Kbts_Script {
    direction, script: u32;
    if text.count > S32_MAX return .DONT_KNOW, .DONT_KNOW;
    C.GuessTextPropertiesUtf8(text.data, cast(s32) text.count, *direction, *script);
    return cast(Kbts_Direction) direction, cast(Kbts_Script) script;
} @UseResult

// The direction a script is written in: `.RTL` for Arabic and Hebrew, `.LTR` for most others.
script_direction :: (script: Kbts_Script) -> Kbts_Direction {
    return cast(Kbts_Direction) C.ScriptDirection(cast(u32) script);
} @UseResult

// The script with OpenType script tag `tag`, such as "arab" or "dev2". `.DONT_KNOW` for a tag it doesn't know, which
// includes the old Indic tags such as "deva": kb_text_shape only shapes with the newer ones.
//
// ```jai
// assert(script_from_tag("arab") == .ARABIC);
// assert(script_from_tag("dev2") == .DEVANAGARI);
// ```
script_from_tag :: (tag: string) -> Kbts_Script {
    value, ok := tag_value(tag);
    if !ok return .DONT_KNOW;
    return cast(Kbts_Script) C.ScriptTagToScript(value);
} @UseResult

// The language with OpenType language tag `tag`, such as "JAN" for Japanese or "SRB" for Serbian. Not checked against
// the list: an unknown tag gives a value that matches no font rules, as `.DONT_KNOW` does.
//
// ```jai
// assert(language_from_tag("JAN") == .JAPANESE);
// ```
language_from_tag :: (tag: string) -> Kbts_Language {
    value, ok := tag_value(tag);
    if !ok return .DONT_KNOW;
    return cast(Kbts_Language) value;
} @UseResult

#scope_file

Pending_Run :: struct {
    run: Glyph_Run; // Without its glyphs, as the array they're in still moves.
    first: int; // The first of them.
}

// Gives `text` from `start` to `end` to a context, with the features that cover each piece of it pushed.
push_text :: (ctx: *C.shape_context, text: string, start: int, end: int, features: [] Feature, tags: [] u32, cuts: [] int) {
    for i: 0..cuts.count - 2 {
        a, b := max(cuts[i], start), min(cuts[i + 1], end);
        if a >= b continue;
        pushed: [..] u32;
        pushed.allocator = temp;
        for features {
            first, last := feature_range(it, text.count);
            if first > a || b > last continue;
            // kb_text_shape keeps the first of two overrides with one tag; ours promise the last.
            overridden := false;
            for later: it_index + 1..features.count - 1 {
                later_first, later_last := feature_range(features[later], text.count);
                if tags[later] == tags[it_index] && later_first <= a && b <= later_last overridden = true;
            }
            if overridden continue;
            C.ShapePushFeature(ctx, tags[it_index], it.value);
            array_add(*pushed, tags[it_index]);
        }
        // User IDs count bytes from `a`, so each glyph's cluster is a byte offset in the whole text.
        C.ShapeUtf8WithUserId(ctx, text.data + a, cast(s32) (b - a), cast(s32) a, cast(u32) C.user_id_generation_mode_enum.SOURCE_INDEX);
        for < pushed C.ShapePopFeature(ctx, it);
    }
}

// Takes the runs of a context that has its text, or returns what went wrong.
take_runs :: (shaper: *Shaper, ctx: *C.shape_context, glyphs: *[..] Shaped_Glyph, runs: *[..] Pending_Run) -> error: string {
    run: C.run;
    while C.ShapeRun(ctx, *run) {
        pending: Pending_Run;
        pending.first = glyphs.count;
        pending.run.font_index = font_index_of(shaper, run.Font);
        pending.run.script = cast(Kbts_Script) run.Script;
        pending.run.direction = cast(Kbts_Direction) run.Direction;
        pending.run.paragraph_direction = cast(Kbts_Direction) run.ParagraphDirection;
        pending.run.flags = cast(Kbts_Break_Flags) run.Flags;
        append_glyphs(ctx, *run, glyphs);
        array_add(runs, pending);
    }
    error := C.ShapeError(ctx);
    if !error return "";
    // A context that has failed stays failed, so start a fresh one for the next call.
    reset_context(shaper);
    return tprint("kbtextshape.shape: %", shape_error_text(error));
}

append_glyphs :: (ctx: *C.shape_context, run: *C.run, glyphs: *[..] Shaped_Glyph) {
    g: *C.glyph;
    while C.GlyphIteratorNext(*run.Glyphs, *g) {
        source: C.shape_codepoint;
        C.ShapeGetShapeCodepoint(ctx, g.UserIdOrCodepointIndex, *source);
        array_add(glyphs, .{ id = g.Id, cluster = source.UserId, x_advance = g.AdvanceX, y_advance = g.AdvanceY, x_offset = g.OffsetX, y_offset = g.OffsetY });
    }
}

// A stretch of text to shape in one go: its bytes, and everything but the glyphs of its [Glyph_Run].
Text_Run :: struct {
    start, end: int;
    run: Glyph_Run;
}

// Splits text by level, script, font and hard line break, by Unicode's rules. With an explicit script, only by font.
split_into_runs :: (shaper: *Shaper, text: string, options: Shape_Options) -> [] Text_Run {
    out: [..] Text_Run;
    out.allocator = temp;
    if !text return out;
    breaks := find_breaks(text, options.direction,, temp);
    levels: [] u8;
    current: Glyph_Run;
    explicit := options.script != .DONT_KNOW;
    if explicit {
        current.script = options.script;
        current.direction = ifx options.direction == .DONT_KNOW then script_direction(options.script) else options.direction;
        current.level = ifx current.direction == .RTL then cast(u8) 1 else 0;
        current.paragraph_direction = current.direction;
    } else {
        levels = find_levels(text, options.direction,, temp);
        // Text before the first that has a script goes with it.
        for breaks if it.flags & .SCRIPT { current.script = it.script; break; }
    }

    for b, i: breaks {
        if b.position >= text.count break;
        if b.flags & .GRAPHEME {
            end := text.count;
            for next: i + 1..breaks.count - 1 {
                if breaks[next].flags & .GRAPHEME { end = breaks[next].position; break; }
            }
            grapheme := text;
            grapheme.data += b.position;
            grapheme.count = end - b.position;
            current.font_index = first_font_covering(shaper, grapheme);
        }
        new_line := false;
        if !explicit {
            if b.flags & .SCRIPT current.script = b.script;
            if b.flags & .PARAGRAPH_DIRECTION current.paragraph_direction = b.paragraph_direction;
            if b.position > 0 && (b.flags & .LINE_HARD) new_line = true;
        }

        // Levels can also change between two breaks, as from 0 to 2, which is the same direction.
        stop := ifx i + 1 < breaks.count then min(breaks[i + 1].position, text.count) else text.count;
        at := b.position;
        while at < stop {
            next := stop;
            if !explicit {
                current.level = levels[at];
                current.direction = ifx current.level & 1 then Kbts_Direction.RTL else .LTR;
                next = at + 1;
                while next < stop && levels[next] == levels[at] next += 1;
            }
            same := out.count > 0 && !(new_line && at == b.position);
            if same {
                last := *out[out.count - 1].run;
                same = last.font_index == current.font_index && last.script == current.script && last.level == current.level && last.paragraph_direction == current.paragraph_direction;
            }
            if same {
                out[out.count - 1].end = next;
            } else {
                current.flags = ifx at == b.position then b.flags else 0;
                array_add(*out, .{ at, next, current });
            }
            at = next;
        }
    }
    // Text that ends with a line break has an empty run after it, for the empty line that this starts.
    last_break := breaks[breaks.count - 1];
    if !explicit && last_break.position == text.count {
        if last_break.flags & .LINE_HARD {
            current.flags = last_break.flags;
            array_add(*out, .{ text.count, text.count, current });
        }
    }
    return out;
}

// The first font with all characters of a grapheme, or the first one of all, as kb_text_shape chooses.
first_font_covering :: (shaper: *Shaper, grapheme: string) -> int {
    if shaper.fonts.count > 1 {
        for shaper.fonts if covers(it, grapheme) return it_index;
    }
    return 0;
}

// Shapes a run whose font, script and direction are known, and adds it to `glyphs` and `runs`.
shape_one_run :: (shaper: *Shaper, text: string, piece: Text_Run, options: Shape_Options, tags: [] u32, cuts: [] int, glyphs: *[..] Shaped_Glyph, runs: *[..] Pending_Run) -> error: string {
    ctx, error := context_for_font(shaper, piece.run.font_index);
    if error return error;
    array_add(runs, .{ piece.run, glyphs.count });
    if piece.start == piece.end return "";
    C.ShapeBegin(ctx, cast(u32) piece.run.direction, cast(u32) options.language);
    C.ShapeBeginManualRuns(ctx);
    C.ShapeNextManualRun(ctx, cast(u32) piece.run.direction, cast(u32) piece.run.script);
    push_text(ctx, text, piece.start, piece.end, options.features, tags, cuts);
    C.ShapeEndManualRuns(ctx);
    C.ShapeEnd(ctx);
    run: C.run;
    while C.ShapeRun(ctx, *run) append_glyphs(ctx, *run, glyphs);
    shape_error := C.ShapeError(ctx);
    if !shape_error return "";
    // As in `take_runs`: the next call makes a fresh one.
    C.DestroyShapeContext(ctx);
    shaper.run_contexts[piece.run.font_index] = .{};
    return tprint("kbtextshape.shape: %", shape_error_text(shape_error));
}

context_for_font :: (shaper: *Shaper, font_index: int) -> *C.shape_context, error: string {
    own := *shaper.run_contexts[font_index];
    if own.handle return own.handle, "";
    made: Shaper.Run_Context;
    made.handle = C.CreateShapeContext2(null, null, 0);
    if !made.handle return null, "kbtextshape: out of memory";
    if !C.ShapePushFont2(made.handle, *shaper.fonts[font_index].raw, null, 0, *made.font_handle) {
        C.DestroyShapeContext(made.handle);
        return null, "kbtextshape: out of memory";
    }
    for shaper.variations if it.font_index == font_index C.ShapeSetFontVariation(made.handle, made.font_handle, it.tag, it.value);
    own.* = made;
    return own.handle, "";
}

// True if a paragraph may be too long for kb_text_shape to split by script itself: see `moved` in `break_text`.
has_long_paragraph :: (text: string) -> bool {
    if text.count < 30000 return false;
    start := 0;
    for 0..text.count - 1 {
        if text[it] == #char "\n" start = it + 1;
        if it - start >= 30000 return true;
    }
    return false;
}

// Every break that kb_text_shape finds, in order, with those at one position as one. In temporary storage. It finds a change of script
// only after the text in that script, and the rest a few characters late. Its own procedure for whole strings leaves them in that
// order, and takes a time that grows with the square of the text.
break_text :: (text: string, direction: Kbts_Direction, japanese: Japanese_Line_Breaks) -> [] C.break_info {
    out: [..] C.break_info;
    out.allocator = temp;
    state: C.break_state;
    // With this flag, kb_text_shape also keeps a closing quotation mark at the end of the text with the word before it (UAX #14, LB15b).
    // It makes a hard line break of the end, which is taken out again below.
    END_IS_HARD :: cast(u32) C.break_config_flags_enum.END_OF_TEXT_GENERATES_HARD_LINE_BREAK;
    C.BreakBegin(*state, cast(u32) direction, cast(u8) japanese, END_IS_HARD);
    at := 0;
    late: [..] C.break_info; // Changes of script, in order themselves.
    late.allocator = temp;
    // How far back the script started is kept in 16 bits, so in a script that goes on for over 32767 bytes the change was lost. Part
    // of the distance is kept here instead.
    moved := 0;
    while at < text.count {
        if state.ScriptPositionOffset < -24000 {
            state.ScriptPositionOffset += 16000;
            moved += 16000;
        }
        decoded := C.DecodeUtf8(text.data + at, cast(u64) (text.count - at));
        at += decoded.SourceCharactersConsumed;
        C.BreakAddCodepoint(*state, decoded.Codepoint, decoded.SourceCharactersConsumed, ifx at >= text.count then cast(s32) 1 else 0);
        found: C.break_info;
        while C.Break(*state, *found) {
            SCRIPT :: cast(u32) Kbts_Break_Flags.SCRIPT;
            if found.Flags & SCRIPT {
                add_break(*late, .{ Position = cast(s32) (found.Position - moved), Flags = SCRIPT, Script = found.Script });
                moved = 0;
                found.Flags &= ~SCRIPT;
            }
            if found.Flags add_break(*out, .{ Position = found.Position, Flags = found.Flags });
        }
    }
    // Both lists are in order.
    merged: [..] C.break_info;
    merged.allocator = temp;
    next := 0;
    for out {
        while next < late.count && late[next].Position < it.Position { array_add(*merged, late[next]); next += 1; }
        b := it;
        if next < late.count && late[next].Position == it.Position {
            b.Flags |= late[next].Flags;
            b.Script = late[next].Script;
            next += 1;
        }
        array_add(*merged, b);
    }
    for next..late.count - 1 array_add(*merged, late[it]);
    if merged.count && !ends_with_line_break(text) {
        end := *merged[merged.count - 1];
        if end.Position == text.count end.Flags &= ~cast(u32) Kbts_Break_Flags.LINE_HARD;
    }
    return merged;
}

// UAX #14's BK, CR, LF and NL: U+000A to U+000D, U+0085, U+2028 and U+2029.
ends_with_line_break :: (text: string) -> bool {
    n := text.count;
    if n == 0 return false;
    last := text[n - 1];
    if last >= 0x0A && last <= 0x0D return true;
    if n >= 2 && text[n - 2] == 0xC2 && last == 0x85 return true;
    return n >= 3 && text[n - 3] == 0xE2 && text[n - 2] == 0x80 && (last == 0xA8 || last == 0xA9);
}

// Puts a break into a list in order, where it belongs at the end or close to it.
add_break :: (list: *[..] C.break_info, new: C.break_info) {
    i := list.count;
    while i > 0 && list.*[i - 1].Position > new.Position i -= 1;
    if i > 0 && list.*[i - 1].Position == new.Position {
        existing := *list.*[i - 1];
        existing.Flags |= new.Flags;
        if new.Flags & cast(u32) Kbts_Break_Flags.SCRIPT existing.Script = new.Script;
        return;
    }
    array_insert_at(list, new, i);
}

Decoded_Text :: struct {
    codepoints: [] u32;
    offsets: [] int; // Where each starts, and the text's length at the end.
}

// Valid UTF-8 to code points, in temporary storage.
decode :: (text: string) -> Decoded_Text {
    count := 0;
    for text if (it & 0xC0) != 0x80 count += 1;
    out: Decoded_Text;
    out.codepoints = NewArray(count, u32, false,, temp);
    out.offsets = NewArray(count + 1, int, false,, temp);
    at := 0;
    for i: 0..count - 1 {
        decoded := C.DecodeUtf8(text.data + at, cast(u64) (text.count - at));
        out.codepoints[i] = cast(u32) decoded.Codepoint;
        out.offsets[i] = at;
        at += decoded.SourceCharactersConsumed;
    }
    out.offsets[count] = text.count;
    return out;
}

// Where paragraphs start and where the direction changes inside them, as [find_breaks] reports both. In temporary storage.
direction_changes :: (text: string, direction: Kbts_Direction) -> [] Text_Break {
    out: [..] Text_Break;
    out.allocator = temp;
    decoded := decode(text);
    resolved: Bidi_Levels;
    plain := direction != .RTL && !may_need_bidi(text);
    if !plain resolved = resolve_bidi(decoded.codepoints, direction);
    new_paragraph := true;
    previous: u8;
    for codepoint, i: decoded.codepoints {
        level, paragraph: u8 = 0, 0;
        if !plain {
            level = resolved.levels[i];
            paragraph = resolved.paragraphs[i];
        }
        if new_paragraph || (level & 1) != (previous & 1) {
            b := Text_Break.{ position = decoded.offsets[i], flags = .DIRECTION };
            b.direction = ifx level & 1 then Kbts_Direction.RTL else .LTR;
            if new_paragraph {
                b.flags |= .PARAGRAPH_DIRECTION;
                b.paragraph_direction = ifx paragraph then Kbts_Direction.RTL else .LTR;
            }
            array_add(*out, b);
        }
        previous = level;
        new_paragraph = is_paragraph_separator(codepoint);
        if codepoint == 0x0D && i + 1 < decoded.codepoints.count && decoded.codepoints[i + 1] == 0x0A new_paragraph = false;
    }
    return out;
}

adopt_font :: (shaper: *Shaper, font: Kbts_Font) -> int, string {
    if !shaper.allocator.proc shaper.allocator = context.allocator;
    push_allocator(shaper.allocator);
    if !shaper.handle {
        error := reset_context(shaper);
        if error {
            f := font;
            close(*f);
            return -1, error;
        }
    }
    stored := New(Kbts_Font);
    stored.* = font;
    handle: u32;
    if !C.ShapePushFont2(shaper.handle, *stored.raw, null, 0, *handle) {
        close(stored);
        free(stored);
        return -1, "kbtextshape.add_font: out of memory";
    }
    array_add(*shaper.fonts, stored);
    array_add(*shaper.font_handles, handle);
    array_add(*shaper.run_contexts, .{});
    return shaper.fonts.count - 1, "";
}

// Makes a fresh shaping context holding the shaper's fonts. kb_text_shape prefers fonts pushed later; this flag
// makes it prefer the first.
reset_context :: (shaper: *Shaper) -> error: string {
    if shaper.handle C.DestroyShapeContext(shaper.handle);
    shaper.handle = C.CreateShapeContext2(null, null, cast(u32) C.shape_context_flags_enum.FONT_PRIORITY_BOTTOM_TO_TOP);
    if !shaper.handle return "kbtextshape: out of memory";
    for shaper.fonts {
        handle: u32;
        C.ShapePushFont2(shaper.handle, *it.raw, null, 0, *handle);
        shaper.font_handles[it_index] = handle;
    }
    for shaper.variations C.ShapeSetFontVariation(shaper.handle, shaper.font_handles[it.font_index], it.tag, it.value);
    return "";
}

font_index_of :: (shaper: *Shaper, font: *C.font) -> int {
    for shaper.fonts if *it.raw == font return it_index;
    return -1;
}

feature_range :: (f: Feature, count: int) -> int, int {
    end := ifx f.end < 0 then count else f.end;
    return f.start, min(end, count);
}

on_boundary :: (text: string, at: int) -> bool {
    if at <= 0 || at >= text.count return true;
    return (text[at] & 0xC0) != 0x80;
}

is_valid_utf8 :: (text: string) -> bool {
    rest := text;
    while rest {
        decoded := C.DecodeUtf8(rest.data, cast(u64) rest.count);
        if !decoded.Valid return false;
        advance(*rest, decoded.SourceCharactersConsumed);
    }
    return true;
}

// A four-character tag as kb_text_shape stores it: the first character in the lowest byte, padded with spaces.
tag_value :: (tag: string) -> u32, bool {
    if tag.count < 1 || tag.count > 4 return 0, false;
    value: u32;
    for i: 0..3 {
        c := ifx i < tag.count then tag[i] else #char " ";
        if c < 0x20 || c > 0x7E return 0, false;
        value |= (cast(u32) c) << cast(u32) (8 * i);
    }
    return value, true;
}

load_error_text :: (error: u32) -> string {
    if error == {
        case cast(u32) C.load_font_error_enum.INVALID_FONT; return "the font data is invalid or uses tables kb_text_shape can't read";
        case cast(u32) C.load_font_error_enum.OUT_OF_MEMORY; return "out of memory";
        case; return tprint("the font couldn't be loaded (error %)", error);
    }
}

shape_error_text :: (error: u32) -> string {
    if error == {
        case cast(u32) C.shape_error_enum.INVALID_FONT; return "a font is invalid";
        case cast(u32) C.shape_error_enum.OUT_OF_MEMORY; return "out of memory";
        case cast(u32) C.shape_error_enum.GENERATED_TOO_MANY_GLYPHS; return "a character produced more than 256 glyphs";
        case; return tprint("error %", error);
    }
}
