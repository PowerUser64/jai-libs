// Glyph outlines from the 'glyf' table: simple glyphs, and composites, which place other glyphs with an offset or
// by matching points, and a scale, an x and y scale or a 2x2 matrix.

// A point of an outline, in font units times 64 (26.6 fixed point), y up. A simple glyph's points are whole font
// units; a composite's transforms can put points between them, which the extra bits keep.
Font_Point :: struct {
    x: s32;
    y: s32;
    on_curve: bool; // else the control point of a quadratic Bezier curve
}

// A glyph's outline, as TrueType stores it: contours of points, on or off the curve. Between two off-curve points is
// an implied on-curve point midway. Release with [free_outline].
Font_Outline :: struct {
    points: [..] Font_Point;
    contour_ends: [..] int; // the index of each contour's last point
}

free_outline :: (outline: *Font_Outline) {
    array_free(outline.points);
    array_free(outline.contour_ends);
    outline.* = .{};
}

// Glyph `glyph`'s outline, with composites flattened into one list of contours, allocated from `context.allocator`.
// A glyph with no outline, such as a space, gives an empty one.
glyph_outline :: (face: *Font_Face, glyph: u32) -> Font_Outline, Font_Error {
    outline: Font_Outline;
    error := load_glyph_outline(face, glyph, *outline);
    if error.kind {
        free_outline(*outline);
        return .{}, error;
    }
    return outline, .{};
}

// Like [glyph_outline], but into `outline`, which is emptied first and keeps its memory, so a loop can reuse one.
load_glyph_outline :: (face: *Font_Face, glyph: u32, outline: *Font_Outline) -> Font_Error {
    outline.points.count = 0;
    outline.contour_ends.count = 0;
    if glyph >= cast(u32) face.glyph_count return .{ .NO_SUCH_GLYPH, tprint("glyph % of %", glyph, face.glyph_count) };
    return append_glyph(face, glyph, outline, 0);
}

#scope_module

MAX_COMPOSITE_DEPTH :: 8;
MAX_OUTLINE_POINTS :: 65536;

append_glyph :: (face: *Font_Face, glyph: u32, outline: *Font_Outline, depth: int) -> Font_Error {
    at, length := glyph_location(face, glyph);
    if !length return .{};
    d := face.data;
    end := at + length;
    contours := font_s16(d, at);
    if contours >= 0 return append_simple(d, at, end, contours, outline, glyph);
    if depth >= MAX_COMPOSITE_DEPTH return .{ .MALFORMED, tprint("glyph %: composites nested more than % deep", glyph, MAX_COMPOSITE_DEPTH) };

    ARG_1_AND_2_ARE_WORDS :: 0x0001;
    ARGS_ARE_XY_VALUES :: 0x0002;
    WE_HAVE_A_SCALE :: 0x0008;
    MORE_COMPONENTS :: 0x0020;
    WE_HAVE_AN_X_AND_Y_SCALE :: 0x0040;
    WE_HAVE_A_TWO_BY_TWO :: 0x0080;
    SCALED_COMPONENT_OFFSET :: 0x0800;

    p := at + 10;
    while true {
        if p + 4 > end return .{ .MALFORMED, tprint("glyph %: a component is cut short", glyph) };
        flags := font_u16(d, p);
        component := font_u16(d, p + 2);
        p += 4;
        arg1, arg2: int;
        if flags & ARG_1_AND_2_ARE_WORDS {
            if flags & ARGS_ARE_XY_VALUES {
                arg1 = font_s16(d, p);
                arg2 = font_s16(d, p + 2);
            } else {
                arg1 = font_u16(d, p);
                arg2 = font_u16(d, p + 2);
            }
            p += 4;
        } else {
            if flags & ARGS_ARE_XY_VALUES {
                arg1 = cast(int) font_u8(d, p);
                if arg1 >= 128 arg1 -= 256;
                arg2 = cast(int) font_u8(d, p + 1);
                if arg2 >= 128 arg2 -= 256;
            } else {
                arg1 = font_u8(d, p);
                arg2 = font_u8(d, p + 1);
            }
            p += 2;
        }
        // The transform as 2.14 fixed point: x' = a x + c y, y' = b x + d y.
        a, b, c, e := 0x4000, 0, 0, 0x4000;
        transformed := false;
        if flags & WE_HAVE_A_SCALE {
            a = font_s16(d, p);
            e = a;
            p += 2;
            transformed = true;
        } else if flags & WE_HAVE_AN_X_AND_Y_SCALE {
            a = font_s16(d, p);
            e = font_s16(d, p + 2);
            p += 4;
            transformed = true;
        } else if flags & WE_HAVE_A_TWO_BY_TWO {
            a = font_s16(d, p);
            b = font_s16(d, p + 2);
            c = font_s16(d, p + 4);
            e = font_s16(d, p + 6);
            p += 8;
            transformed = true;
        }
        if p > end return .{ .MALFORMED, tprint("glyph %: a component is cut short", glyph) };
        if component >= cast(u32) face.glyph_count return .{ .MALFORMED, tprint("glyph %: component % is past the end", glyph, component) };

        first := outline.points.count;
        error := append_glyph(face, component, outline, depth + 1);
        if error.kind return error;

        if transformed {
            for k: first..outline.points.count - 1 {
                it := *outline.points[k];
                x, y := cast(s64) it.x, cast(s64) it.y;
                it.x = cast(s32) font_div_round(a * x + c * y, 0x4000);
                it.y = cast(s32) font_div_round(b * x + e * y, 0x4000);
            }
        }
        dx, dy: s64;
        if flags & ARGS_ARE_XY_VALUES {
            dx, dy = arg1 * 64, arg2 * 64;
            if transformed && (flags & SCALED_COMPONENT_OFFSET) {
                // The Apple way: the offset is transformed too. Without the flag, the Microsoft way: it isn't.
                dx, dy = font_div_round(a * dx + c * dy, 0x4000), font_div_round(b * dx + e * dy, 0x4000);
            }
        } else {
            // Point matching: the component's point arg2 goes on the glyph-so-far's point arg1.
            if arg1 >= first || first + arg2 >= outline.points.count {
                return .{ .MALFORMED, tprint("glyph %: matched points % and % don't exist", glyph, arg1, arg2) };
            }
            parent := outline.points[arg1];
            child := outline.points[first + arg2];
            dx, dy = cast(s64) parent.x - child.x, cast(s64) parent.y - child.y;
        }
        if dx || dy {
            for k: first..outline.points.count - 1 {
                it := *outline.points[k];
                it.x = cast(s32) (it.x + dx);
                it.y = cast(s32) (it.y + dy);
            }
        }
        if outline.points.count > MAX_OUTLINE_POINTS return .{ .MALFORMED, tprint("glyph %: more than % points", glyph, MAX_OUTLINE_POINTS) };
        if !(flags & MORE_COMPONENTS) break;
    }
    return .{};
}

append_simple :: (d: string, at: int, end: int, contours: int, outline: *Font_Outline, glyph: u32) -> Font_Error {
    if contours == 0 return .{};
    ends := at + 10;
    point_count := cast(int) font_u16(d, ends + 2 * (contours - 1)) + 1;
    instructions := ends + 2 * contours;
    if instructions + 2 > end return .{ .MALFORMED, tprint("glyph %: cut short", glyph) };
    p := instructions + 2 + cast(int) font_u16(d, instructions);
    if p > end return .{ .MALFORMED, tprint("glyph %: cut short", glyph) };

    first := outline.points.count;
    previous := -1;
    for i: 0..contours - 1 {
        e := cast(int) font_u16(d, ends + 2 * i);
        if e <= previous return .{ .MALFORMED, tprint("glyph %: contour ends go backwards", glyph) };
        previous = e;
        array_add(*outline.contour_ends, first + e);
    }

    ON_CURVE :: 0x01;
    X_SHORT :: 0x02;
    Y_SHORT :: 0x04;
    REPEAT :: 0x08;
    X_SAME :: 0x10; // or, with X_SHORT, positive
    Y_SAME :: 0x20;

    array_resize(*outline.points, first + point_count, initialize = false);
    points := array_view(outline.points, first, point_count);
    // Flags, with runs. The x and y coordinates follow, as deltas whose sizes the flags give.
    flags: [..] u8;
    flags.allocator = temp;
    array_reserve(*flags, point_count);
    while flags.count < point_count {
        if p >= end return .{ .MALFORMED, tprint("glyph %: flags cut short", glyph) };
        f := d[p];
        p += 1;
        array_add(*flags, f);
        if f & REPEAT {
            if p >= end return .{ .MALFORMED, tprint("glyph %: flags cut short", glyph) };
            n := cast(int) d[p];
            p += 1;
            for 1..n {
                if flags.count < point_count array_add(*flags, f);
            }
        }
    }
    x := 0;
    for i: 0..point_count - 1 {
        f := flags[i];
        if f & X_SHORT {
            v := cast(int) font_u8(d, p);
            p += 1;
            x += ifx f & X_SAME then v else -v;
        } else if !(f & X_SAME) {
            x += font_s16(d, p);
            p += 2;
        }
        points[i].x = cast(s32) (x * 64);
        points[i].on_curve = (f & ON_CURVE) != 0;
    }
    y := 0;
    for i: 0..point_count - 1 {
        f := flags[i];
        if f & Y_SHORT {
            v := cast(int) font_u8(d, p);
            p += 1;
            y += ifx f & Y_SAME then v else -v;
        } else if !(f & Y_SAME) {
            y += font_s16(d, p);
            p += 2;
        }
        points[i].y = cast(s32) (y * 64);
    }
    if p > end return .{ .MALFORMED, tprint("glyph %: coordinates cut short", glyph) };
    return .{};
}
