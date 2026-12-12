// The font file: its table directory, the tables of metrics, and the character map.
// Spec: the OpenType specification 1.9.1 (https://learn.microsoft.com/typography/opentype/spec/), chapters on the
// font file, cmap, head, hhea, hmtx, maxp and OS/2.

Font_Error_Kind :: enum u8 {
    NONE;
    NOT_A_FONT; // not a TrueType, OpenType or collection file
    UNSUPPORTED; // a kind of font this library doesn't read yet, such as CFF outlines
    MISSING_TABLE; // a required table isn't there
    MALFORMED; // a table is cut short or inconsistent
    NO_SUCH_FONT; // the index is past the end of a collection
    NO_SUCH_GLYPH; // a glyph index is past the font's glyph count
}

// What went wrong. `message` is static or temporary.
Font_Error :: struct {
    kind: Font_Error_Kind;
    message: string;
}

// One line, in temporary storage: "no error", or "MISSING_TABLE: no 'cmap' table".
error_text :: (error: Font_Error) -> string {
    if error.kind == .NONE return "no error";
    return tprint("%: %", error.kind, error.message);
}

// The 'head' table's values the library uses.
Font_Head :: struct {
    units_per_em: int;
    x_min: int;
    y_min: int;
    x_max: int;
    y_max: int;
    mac_style: int;
    index_to_loc_format: int; // 0 for 16-bit loca offsets, 1 for 32-bit
}

// The 'hhea' table.
Font_Hhea :: struct {
    ascender: int;
    descender: int;
    line_gap: int;
    advance_width_max: int;
    number_of_h_metrics: int;
}

// The 'OS/2' table's metrics, if it has one (`present`).
Font_Os2 :: struct {
    present: bool;
    version: int;
    weight_class: int;
    fs_selection: int;
    typo_ascender: int;
    typo_descender: int;
    typo_line_gap: int;
    win_ascent: int;
    win_descent: int;
    x_height: int; // version 2 and later; else 0
    cap_height: int;
}

// A font, read from its bytes by [open_font]. It allocates nothing: it holds the offsets of its tables in `data`,
// which it borrows, so the bytes must outlive it. The metrics are in font units; scale them by size / units_per_em.
Font_Face :: struct {
    data: string; // the whole file, borrowed
    glyph_count: int;
    units_per_em: int;

    // The line metrics to use: OS/2's typographic ones if its USE_TYPO_METRICS bit is set, else hhea's. The
    // descender is negative, below the baseline.
    ascender: int;
    descender: int;
    line_gap: int;
    cap_height: int; // OS/2's, or the height of 'H' when OS/2 doesn't say
    x_height: int; // OS/2's, or the height of 'x'

    head: Font_Head;
    hhea: Font_Hhea;
    os2: Font_Os2;

    // Where things are, as offsets into `data`, and lengths. 0 when absent.
    cmap: int; // the subtable chosen, see `cmap_format`
    cmap_length: int;
    cmap_format: int;
    hmtx: int;
    hmtx_length: int;
    loca: int;
    loca_length: int;
    glyf: int;
    glyf_length: int;
    kern: int;
    kern_length: int;
    gpos: int;
    gpos_length: int;
    kern_lookups: [FONT_MAX_KERN_LOOKUPS] u16; // GPOS lookups of the 'kern' feature, in lookup order
    kern_lookup_count: int;
}

FONT_MAX_KERN_LOOKUPS :: 32;

// Reads the font at `index` in `data` (a .ttf or .otf file, or the index'th font of a .ttc collection). Nothing is
// copied or allocated: the face borrows `data`. Fonts with CFF outlines ('OTTO') fail with UNSUPPORTED for now.
open_font :: (data: string, index := 0) -> Font_Face, Font_Error {
    face: Font_Face;
    face.data = data;
    if data.count < 12 return .{}, .{ .NOT_A_FONT, "shorter than a table directory" };
    start := 0;
    tag := font_u32(data, 0);
    if tag == TAG_TTCF {
        count := cast(int) font_u32(data, 8);
        if index < 0 || index >= count return .{}, .{ .NO_SUCH_FONT, tprint("font % of a collection of %", index, count) };
        start = cast(int) font_u32(data, 12 + 4 * index);
        tag = font_u32(data, start);
    } else if index != 0 {
        return .{}, .{ .NO_SUCH_FONT, tprint("font % of a file holding one", index) };
    }
    if tag == TAG_OTTO return .{}, .{ .UNSUPPORTED, "CFF outlines (an 'OTTO' font) aren't supported yet" };
    if tag != 0x00010000 && tag != TAG_TRUE return .{}, .{ .NOT_A_FONT, tprint("unknown tag 0x%", formatInt(tag, base = 16)) };

    table_count := cast(int) font_u16(data, start + 4);
    if start + 12 + 16 * table_count > data.count return .{}, .{ .MALFORMED, "the table directory is cut short" };
    tables: [10] Font_Table_Record;
    TAGS :: string.["head", "hhea", "maxp", "hmtx", "cmap", "loca", "glyf", "OS/2", "kern", "GPOS"];
    for TAGS {
        t := find_table(data, start, table_count, make_tag(it));
        if t.length && (t.offset < 0 || t.length < 0 || t.offset + t.length > data.count) {
            return .{}, .{ .MALFORMED, tprint("the '%' table runs past the end of the file", it) };
        }
        if it_index < 7 && !t.length return .{}, .{ .MISSING_TABLE, tprint("no '%' table", it) };
        tables[it_index] = t;
    }
    head, hhea, maxp, hmtx, cmap, loca, glyf, os2, kern, gpos := tables[0], tables[1], tables[2], tables[3], tables[4], tables[5], tables[6], tables[7], tables[8], tables[9];

    if head.length < 54 return .{}, .{ .MALFORMED, "the 'head' table is cut short" };
    h := head.offset;
    if font_u32(data, h + 12) != 0x5F0F3CF5 return .{}, .{ .MALFORMED, "the 'head' table's magic number is wrong" };
    face.head.units_per_em = font_u16(data, h + 18);
    face.head.x_min = font_s16(data, h + 36);
    face.head.y_min = font_s16(data, h + 38);
    face.head.x_max = font_s16(data, h + 40);
    face.head.y_max = font_s16(data, h + 42);
    face.head.mac_style = font_u16(data, h + 44);
    face.head.index_to_loc_format = font_s16(data, h + 50);
    face.units_per_em = face.head.units_per_em;
    if face.units_per_em < 16 || face.units_per_em > 16384 return .{}, .{ .MALFORMED, tprint("% units per em", face.units_per_em) };

    if maxp.length < 6 return .{}, .{ .MALFORMED, "the 'maxp' table is cut short" };
    face.glyph_count = font_u16(data, maxp.offset + 4);

    if hhea.length < 36 return .{}, .{ .MALFORMED, "the 'hhea' table is cut short" };
    face.hhea.ascender = font_s16(data, hhea.offset + 4);
    face.hhea.descender = font_s16(data, hhea.offset + 6);
    face.hhea.line_gap = font_s16(data, hhea.offset + 8);
    face.hhea.advance_width_max = font_u16(data, hhea.offset + 10);
    face.hhea.number_of_h_metrics = font_u16(data, hhea.offset + 34);
    if face.hhea.number_of_h_metrics < 1 || hmtx.length < 4 * face.hhea.number_of_h_metrics {
        return .{}, .{ .MALFORMED, "the 'hmtx' table is shorter than 'hhea' says" };
    }
    face.hmtx = hmtx.offset;
    face.hmtx_length = hmtx.length;

    if os2.length >= 78 {
        o := os2.offset;
        face.os2.present = true;
        face.os2.version = font_u16(data, o);
        face.os2.weight_class = font_u16(data, o + 4);
        face.os2.fs_selection = font_u16(data, o + 62);
        face.os2.typo_ascender = font_s16(data, o + 68);
        face.os2.typo_descender = font_s16(data, o + 70);
        face.os2.typo_line_gap = font_s16(data, o + 72);
        face.os2.win_ascent = font_u16(data, o + 74);
        face.os2.win_descent = font_u16(data, o + 76);
        if face.os2.version >= 2 && os2.length >= 90 {
            face.os2.x_height = font_s16(data, o + 86);
            face.os2.cap_height = font_s16(data, o + 88);
        }
    }

    face.loca = loca.offset;
    face.loca_length = loca.length;
    face.glyf = glyf.offset;
    face.glyf_length = glyf.length;
    entry := ifx face.head.index_to_loc_format == 0 then 2 else 4;
    if face.head.index_to_loc_format != 0 && face.head.index_to_loc_format != 1 {
        return .{}, .{ .MALFORMED, tprint("indexToLocFormat is %", face.head.index_to_loc_format) };
    }
    if loca.length < entry * (face.glyph_count + 1) return .{}, .{ .MALFORMED, "the 'loca' table is shorter than the glyph count" };

    ok := choose_cmap(*face, cmap.offset, cmap.length);
    if !ok return .{}, .{ .UNSUPPORTED, "no Unicode character map of format 0, 4, 6 or 12" };

    face.kern = kern.offset;
    face.kern_length = kern.length;
    face.gpos = gpos.offset;
    face.gpos_length = gpos.length;
    find_kern_lookups(*face);

    USE_TYPO_METRICS :: 1 << 7;
    if face.os2.present && (face.os2.fs_selection & USE_TYPO_METRICS) {
        face.ascender, face.descender, face.line_gap = face.os2.typo_ascender, face.os2.typo_descender, face.os2.typo_line_gap;
    } else {
        face.ascender, face.descender, face.line_gap = face.hhea.ascender, face.hhea.descender, face.hhea.line_gap;
    }
    face.cap_height = face.os2.cap_height;
    if !face.cap_height {
        box, found := glyph_box(*face, glyph_index(*face, #char "H"));
        if found face.cap_height = box.y_max;
    }
    face.x_height = face.os2.x_height;
    if !face.x_height {
        box, found := glyph_box(*face, glyph_index(*face, #char "x"));
        if found face.x_height = box.y_max;
    }
    return face, .{};
}

// The glyph for Unicode code point `codepoint`, or 0 (the font's .notdef glyph) if it has none.
glyph_index :: (face: *Font_Face, codepoint: u32) -> u32 {
    d := face.data;
    t := face.cmap;
    if !t return 0;
    if face.cmap_format == {
        case 0;
            if codepoint < 256 return font_u8(d, t + 6 + cast(int) codepoint);
            return 0;
        case 4;
            if codepoint > 0xFFFF return 0;
            seg_x2 := cast(int) font_u16(d, t + 6);
            ends := t + 14;
            starts := ends + seg_x2 + 2;
            deltas := starts + seg_x2;
            ranges := deltas + seg_x2;
            // Binary search for the first segment whose end is >= codepoint.
            lo, hi := 0, seg_x2 / 2;
            while lo < hi {
                mid := (lo + hi) / 2;
                if font_u16(d, ends + 2 * mid) < codepoint lo = mid + 1;
                else hi = mid;
            }
            if lo >= seg_x2 / 2 return 0;
            start := font_u16(d, starts + 2 * lo);
            if codepoint < start return 0;
            delta := font_u16(d, deltas + 2 * lo);
            range := font_u16(d, ranges + 2 * lo);
            if range == 0 return (codepoint + delta) & 0xFFFF;
            g := cast(u32) font_u16(d, ranges + 2 * lo + range + 2 * cast(int) (codepoint - start));
            if g == 0 return 0;
            return (g + delta) & 0xFFFF;
        case 6;
            first := font_u16(d, t + 6);
            count := font_u16(d, t + 8);
            if codepoint < first || codepoint >= first + count return 0;
            return font_u16(d, t + 10 + 2 * cast(int) (codepoint - first));
        case 12;
            groups := cast(int) font_u32(d, t + 12);
            lo, hi := 0, groups;
            while lo < hi {
                mid := (lo + hi) / 2;
                g := t + 16 + 12 * mid;
                if font_u32(d, g + 4) < codepoint lo = mid + 1;
                else hi = mid;
            }
            if lo >= groups return 0;
            g := t + 16 + 12 * lo;
            first := font_u32(d, g);
            if codepoint < first return 0;
            glyph := font_u32(d, g + 8) + (codepoint - first);
            return ifx glyph < cast(u32) face.glyph_count then glyph else 0;
    }
    return 0;
}

// A glyph's advance width and left side bearing, in font units, from 'hmtx'. 0 and 0 for a glyph past the end.
glyph_advance :: (face: *Font_Face, glyph: u32) -> advance: int, left_side_bearing: int {
    n := face.hhea.number_of_h_metrics;
    if glyph >= cast(u32) face.glyph_count return 0, 0;
    g := cast(int) glyph;
    if g < n return font_u16(face.data, face.hmtx + 4 * g), font_s16(face.data, face.hmtx + 4 * g + 2);
    // Past the long metrics, glyphs share the last advance and have only a bearing each.
    advance := font_u16(face.data, face.hmtx + 4 * (n - 1));
    lsb_at := face.hmtx + 4 * n + 2 * (g - n);
    if lsb_at + 2 > face.hmtx + face.hmtx_length return advance, 0;
    return advance, font_s16(face.data, lsb_at);
}

// A box, in font units, y up.
Font_Box :: struct {
    x_min: int;
    y_min: int;
    x_max: int;
    y_max: int;
}

// A glyph's bounding box as its 'glyf' header gives it, in font units. `found` is false for a glyph with no outline
// (a space) or past the end.
glyph_box :: (face: *Font_Face, glyph: u32) -> Font_Box, found: bool {
    at, length := glyph_location(face, glyph);
    if length < 10 return .{}, false;
    d := face.data;
    return .{ font_s16(d, at + 2), font_s16(d, at + 4), font_s16(d, at + 6), font_s16(d, at + 8) }, true;
}

// The vertical metrics at `size` pixels per em, in 1/64 pixel, rounded: ascender above the baseline (positive),
// descender below it (negative), and the distance from one baseline to the next.
line_metrics :: (face: *Font_Face, size: float64) -> ascender: s64, descender: s64, line_height: s64 {
    ppem64 := font_size_to_ppem64(size);
    a := font_scale(face, face.ascender, ppem64);
    d := font_scale(face, face.descender, ppem64);
    return a, d, font_scale(face, face.ascender - face.descender + face.line_gap, ppem64);
}

// A size in pixels per em, as 1/64 pixels. The only floating-point step: one multiply and a rounding, which give the
// same result everywhere.
font_size_to_ppem64 :: (size: float64) -> s64 {
    if !(size == size && size > 0) return 0;
    return cast(s64) floor(size * 64 + 0.5);
}

// `value` font units at `ppem64` (1/64 pixels per em), as 1/64 pixels, rounded to nearest.
font_scale :: (face: *Font_Face, value: int, ppem64: s64) -> s64 {
    return font_div_round(value * ppem64, face.units_per_em);
}

#scope_module

TAG_TTCF :: #run make_tag("ttcf");
TAG_OTTO :: #run make_tag("OTTO");
TAG_TRUE :: #run make_tag("true");

make_tag :: (s: string) -> u32 {
    return ((cast(u32) s[0]) << 24) | ((cast(u32) s[1]) << 16) | ((cast(u32) s[2]) << 8) | cast(u32) s[3];
}

// Big-endian reads that return 0 outside the data, so a malformed font gives wrong numbers but never reads past
// its bytes.
font_u8 :: (d: string, at: int) -> u32 #no_context {
    if at < 0 || at >= d.count return 0;
    return d[at];
}

font_u16 :: (d: string, at: int) -> u32 #no_context {
    if at < 0 || at + 2 > d.count return 0;
    return ((cast(u32) d[at]) << 8) | cast(u32) d[at + 1];
}

font_s16 :: (d: string, at: int) -> int #no_context {
    v := cast(int) font_u16(d, at);
    return ifx v >= 0x8000 then v - 0x10000 else v;
}

font_u32 :: (d: string, at: int) -> u32 #no_context {
    if at < 0 || at + 4 > d.count return 0;
    return ((cast(u32) d[at]) << 24) | ((cast(u32) d[at + 1]) << 16) | ((cast(u32) d[at + 2]) << 8) | cast(u32) d[at + 3];
}

// a / b rounded down, for b > 0.
font_div_floor :: (a: s64, b: s64) -> s64 #no_context {
    q := a / b;
    if (a % b != 0) && (a < 0) q -= 1;
    return q;
}

// a / b rounded to nearest, halves up, for b > 0.
font_div_round :: (a: s64, b: s64) -> s64 #no_context {
    return font_div_floor(2 * a + b, 2 * b);
}

Font_Table_Record :: struct {
    offset: int;
    length: int;
}

find_table :: (data: string, start: int, count: int, tag: u32) -> Font_Table_Record {
    for i: 0..count - 1 {
        record := start + 12 + 16 * i;
        if font_u32(data, record) == tag return .{ cast(int) font_u32(data, record + 8), cast(int) font_u32(data, record + 12) };
    }
    return .{};
}

// Where glyph `glyph`'s data is in 'glyf', and its length (0 for an empty glyph or one past the end).
glyph_location :: (face: *Font_Face, glyph: u32) -> at: int, length: int {
    if glyph >= cast(u32) face.glyph_count return 0, 0;
    g := cast(int) glyph;
    d := face.data;
    a, b: int;
    if face.head.index_to_loc_format == 0 {
        a = 2 * cast(int) font_u16(d, face.loca + 2 * g);
        b = 2 * cast(int) font_u16(d, face.loca + 2 * g + 2);
    } else {
        a = cast(int) font_u32(d, face.loca + 4 * g);
        b = cast(int) font_u32(d, face.loca + 4 * g + 4);
    }
    if b <= a || b > face.glyf_length return 0, 0;
    return face.glyf + a, b - a;
}

// Picks the best Unicode subtable: a full-repertoire one (format 12) first, then a BMP one.
choose_cmap :: (face: *Font_Face, cmap: int, length: int) -> bool {
    d := face.data;
    count := cast(int) font_u16(d, cmap + 2);
    best_score := 0;
    for i: 0..count - 1 {
        record := cmap + 4 + 8 * i;
        platform := font_u16(d, record);
        encoding := font_u16(d, record + 2);
        offset := cast(int) font_u32(d, record + 4);
        if offset < 0 || offset >= length continue;
        at := cmap + offset;
        format := cast(int) font_u16(d, at);
        unicode := platform == 0 || (platform == 3 && (encoding == 1 || encoding == 10));
        if !unicode continue;
        score := 0;
        sub_length: int;
        if format == {
            case 12;
                score = 4;
                sub_length = cast(int) font_u32(d, at + 4);
            case 4;
                score = 3;
                sub_length = cast(int) font_u16(d, at + 2);
            case 6;
                score = 2;
                sub_length = cast(int) font_u16(d, at + 2);
            case 0;
                score = 1;
                sub_length = cast(int) font_u16(d, at + 2);
        }
        // Formats 4 and 6 give a 16-bit length, which some fonts overflow; trust the table's end instead.
        if format == 4 || format == 6 sub_length = length - offset;
        if score <= best_score || offset + sub_length > length || sub_length < 8 continue;
        if format == 12 && 16 + 12 * cast(int) font_u32(d, at + 12) > sub_length continue;
        if format == 4 && 16 + 8 * (cast(int) font_u16(d, at + 6) / 2) > sub_length continue;
        best_score = score;
        face.cmap = at;
        face.cmap_length = sub_length;
        face.cmap_format = format;
    }
    return best_score > 0;
}
