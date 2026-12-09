// Left-to-right layout in two steps, so a real shaper can replace the first:
//
// 1. Shaping turns text into glyphs with advances and offsets in font units. [shape_simple] does it with the
//    character map, 'hmtx' and pair kerning: right for Latin, Greek and Cyrillic without ligatures or marks. A shaper
//    for complex scripts (kb_text_shape, HarfBuzz) gives the same thing, a [Font_Shaped_Glyph] per glyph with the
//    byte offset of its cluster in the text.
// 2. [layout_shaped] places shaped glyphs on lines at a size, breaking lines at spaces and hyphens to fit a width
//    and at line feeds. [layout_text] is both steps.
//
// Positions are in 1/64 pixel (26.6 fixed point, as FreeType and HarfBuzz use), with y down: the first line's
// baseline is at y = 0, the next one line height below.

// A glyph from a shaper: what to draw, where its text is, and how it moves the pen, in font units. `cluster` is the
// byte offset in the text of the first character the glyph stands for; glyphs of one cluster share it.
Font_Shaped_Glyph :: struct {
    glyph: u32;
    cluster: int;
    x_advance: int;
    y_advance: int;
    x_offset: int; // from the pen to where the glyph is drawn, y up as in the font
    y_offset: int;
}

// One glyph placed by a layout: draw `glyph` with its origin at (x, y), in 1/64 pixel.
Font_Glyph_Placement :: struct {
    glyph: u32;
    cluster: int;
    x: s64;
    y: s64;
}

// A line: glyphs[first] to glyphs[first + count - 1], and the bytes of text it holds, text[text_start] up to
// text[text_end], without its line feed; spaces it broke at stay at its end. `width` leaves them out.
Font_Line :: struct {
    first: int;
    count: int;
    text_start: int;
    text_end: int;
    width: s64;
    baseline: s64;
}

Font_Layout_Options :: struct {
    size: float64 = 16; // pixels per em
    max_width: float64 = 0; // pixels; lines break to fit it, and 0 never breaks but at line feeds
    line_spacing: float64 = 1; // times the font's line height
    kerning := true; // for layout_text
}

// Lines of placed glyphs. All 26.6: `width` is the widest line's, `height` from the first line's top (its
// ascender) to the last's descender. Release with [free_layout].
Font_Layout :: struct {
    glyphs: [..] Font_Glyph_Placement;
    lines: [..] Font_Line;
    width: s64;
    height: s64;
    ascender: s64;
    descender: s64;
    line_height: s64;
    ppem64: s64; // the size, in 1/64 pixels per em
}

free_layout :: (layout: *Font_Layout) {
    array_free(layout.glyphs);
    array_free(layout.lines);
    layout.* = .{};
}

// UTF-8 `text` as glyphs, one a code point, with 'hmtx' advances and, if `kern`, pair kerning between neighbours.
// Allocated from `context.allocator`. Invalid UTF-8 gives U+FFFD's glyph for each bad byte.
shape_simple :: (face: *Font_Face, text: string, kern := true) -> [..] Font_Shaped_Glyph {
    glyphs: [..] Font_Shaped_Glyph;
    at := 0;
    while at < text.count {
        codepoint, length := font_decode_utf8(text, at);
        g := glyph_index(face, codepoint);
        advance := glyph_advance(face, g);
        if kern && glyphs.count {
            previous := *glyphs[glyphs.count - 1];
            previous.x_advance += kerning(face, previous.glyph, g);
        }
        array_add(*glyphs, .{ glyph = g, cluster = at, x_advance = advance });
        at += length;
    }
    return glyphs;
}

// `text` shaped with [shape_simple] and laid out with [layout_shaped]. Allocated from `context.allocator`.
layout_text :: (face: *Font_Face, text: string, options := Font_Layout_Options.{}) -> Font_Layout {
    shaped := shape_simple(face, text, options.kerning,, temp);
    return layout_shaped(face, text, shaped, options);
}

// Glyphs from a shaper, for `text`, placed on lines. Clusters needn't increase: where a shaper puts a later
// cluster first (as for an Indic pre-base matra), the glyphs between are kept together as one. A line breaks before a
// glyph whose cluster follows a space, a tab or a hyphen, when the next word would pass `max_width`, and after a line feed (whose glyph isn't placed). A
// word wider than the line breaks between glyphs. Allocated from `context.allocator`.
layout_shaped :: (face: *Font_Face, text: string, shaped: [] Font_Shaped_Glyph, options := Font_Layout_Options.{}) -> Font_Layout {
    layout: Font_Layout;
    ppem64 := font_size_to_ppem64(options.size);
    layout.ppem64 = ppem64;
    layout.ascender = font_scale(face, face.ascender, ppem64);
    layout.descender = font_scale(face, face.descender, ppem64);
    natural := font_scale(face, face.ascender - face.descender + face.line_gap, ppem64);
    layout.line_height = cast(s64) floor(cast(float64) natural * options.line_spacing + 0.5);
    max_width := ifx options.max_width > 0 then cast(s64) floor(options.max_width * 64 + 0.5) else 0;

    // First the lines, as ranges of shaped glyphs, from pens in font units; then the glyphs on them.
    Range :: struct {
        start: int;
        end: int;
        text_start: int;
        text_end: int;
    }
    ranges: [..] Range;
    ranges.allocator = temp;
    // Clusters, merged where a shaper gives them out of order (an Indic pre-base matra comes before its base, with a
    // later cluster): a line may break between glyphs i - 1 and i only if every cluster before is below every
    // cluster from i on, and each group between such places takes its least cluster.
    group := NewArray(shaped.count, int,, temp);
    suffix_min := NewArray(shaped.count + 1, int,, temp);
    suffix_min[shaped.count] = S64_MAX;
    for < k: 0..shaped.count - 1 suffix_min[k] = min(shaped[k].cluster, suffix_min[k + 1]);
    {
        k, prefix_max := 0, S64_MIN;
        while k < shaped.count {
            first, least := k, shaped[k].cluster;
            prefix_max = max(prefix_max, shaped[k].cluster);
            k += 1;
            while k < shaped.count && prefix_max >= suffix_min[k] {
                prefix_max = max(prefix_max, shaped[k].cluster);
                least = min(least, shaped[k].cluster);
                k += 1;
            }
            for j: first..k - 1 group[j] = least;
        }
    }
    start, text_start, pen := 0, 0, 0;
    break_at := -1;
    i := 0;
    while i < shaped.count {
        s := shaped[i];
        c := char_at(text, s.cluster);
        if c == #char "\n" {
            array_add(*ranges, .{ start, i, text_start, s.cluster });
            start, text_start, pen, break_at = i + 1, s.cluster + 1, 0, -1;
            i += 1;
            continue;
        }
        // A break is allowed before a new group whose text follows a space, tab or hyphen (not a no-break space).
        if i > start && group[i - 1] != group[i] && !is_space(c) && group[i] > 0 {
            p := text[group[i] - 1];
            if p == #char " " || p == #char "\t" || p == #char "-" break_at = i;
        }
        if max_width && i > start && !is_space(c) && font_scale(face, pen + s.x_advance, ppem64) > max_width {
            end := ifx break_at > start then break_at else i;
            // A glyph of a cluster stays with the rest of it; a line that is all one cluster doesn't break.
            while end > start && group[end - 1] == group[end] end -= 1;
            if end > start {
                array_add(*ranges, .{ start, end, text_start, group[end] });
                start, text_start, break_at = end, group[end], -1;
                pen = 0;
                for k: end..i - 1 pen += shaped[k].x_advance;
            }
        }
        pen += s.x_advance;
        i += 1;
    }
    array_add(*ranges, .{ start, shaped.count, text_start, text.count });

    baseline: s64 = 0;
    for r: ranges {
        line: Font_Line;
        line.first = layout.glyphs.count;
        line.text_start = r.text_start;
        line.text_end = r.text_end;
        line.baseline = baseline;
        pen := 0;
        for k: r.start..r.end - 1 {
            s := shaped[k];
            array_add(*layout.glyphs, .{ glyph = s.glyph, cluster = s.cluster, x = font_scale(face, pen + s.x_offset, ppem64), y = baseline - font_scale(face, s.y_offset, ppem64) });
            pen += s.x_advance;
            if !is_space(char_at(text, s.cluster)) line.width = font_scale(face, pen, ppem64);
        }
        line.count = layout.glyphs.count - line.first;
        layout.width = max(layout.width, line.width);
        array_add(*layout.lines, line);
        baseline += layout.line_height;
    }
    layout.height = (layout.lines.count - 1) * layout.line_height + layout.ascender - layout.descender;
    return layout;
}

// The width of `text` on one line at `size` pixels per em, in 1/64 pixel, with kerning: what [layout_text] would
// make its first line's width.
measure_text :: (face: *Font_Face, text: string, size: float64) -> s64 {
    pen := 0;
    previous: u32;
    width: s64;
    ppem64 := font_size_to_ppem64(size);
    at := 0;
    first := true;
    while at < text.count {
        codepoint, length := font_decode_utf8(text, at);
        at += length;
        if codepoint == #char "\n" break;
        g := glyph_index(face, codepoint);
        if !first pen += kerning(face, previous, g);
        pen += glyph_advance(face, g);
        if !is_space(codepoint) width = font_scale(face, pen, ppem64);
        previous = g;
        first = false;
    }
    return width;
}

// Decodes the code point at byte `at`, returning it and its length in bytes; a bad byte is U+FFFD, length 1.
font_decode_utf8 :: (s: string, at: int) -> codepoint: u32, length: int {
    b := cast(u32) s[at];
    if b < 0x80 return b, 1;
    n: int;
    v: u32;
    if b & 0xE0 == 0xC0 {
        n = 2;
        v = b & 0x1F;
    } else if b & 0xF0 == 0xE0 {
        n = 3;
        v = b & 0x0F;
    } else if b & 0xF8 == 0xF0 {
        n = 4;
        v = b & 0x07;
    } else return 0xFFFD, 1;
    if at + n > s.count return 0xFFFD, 1;
    for 1..n - 1 {
        cb := cast(u32) s[at + it];
        if cb & 0xC0 != 0x80 return 0xFFFD, 1;
        v = (v << 6) | (cb & 0x3F);
    }
    // Overlong forms and surrogates are errors.
    MIN :: u32.[0, 0, 0x80, 0x800, 0x10000];
    if v < MIN[n] || v > 0x10FFFF || (v >= 0xD800 && v <= 0xDFFF) return 0xFFFD, 1;
    return v, n;
}

#scope_module

is_space :: (c: u32) -> bool #no_context {
    return c == #char " " || c == #char "\t" || c == 0xA0 || c == 0x3000;
}

char_at :: (text: string, at: int) -> u32 {
    if at < 0 || at >= text.count return 0;
    c := font_decode_utf8(text, at);
    return c;
}
