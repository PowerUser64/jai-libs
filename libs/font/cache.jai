// Glyphs as bitmaps: one at a time with [render_glyph], or kept in a [Font_Glyph_Cache], whose atlas holds every
// glyph drawn so far, for a software renderer or for uploading to a GPU texture.

// Glyph `glyph` at `size` pixels per em, its origin moved right by `x_offset` pixels (for subpixel positioning), as
// coverage allocated from `context.allocator`. The bitmap's `left` and `top` place it from the glyph's origin on
// the baseline. A glyph with no outline gives an empty bitmap.
render_glyph :: (face: *Font_Face, glyph: u32, size: float64, x_offset: float64 = 0) -> Font_Bitmap, Font_Error {
    outline: Font_Outline;
    outline.points.allocator = temp;
    outline.contour_ends.allocator = temp;
    error := load_glyph_outline(face, glyph, *outline);
    if error.kind return .{}, error;
    path: Font_Path;
    path.lines.allocator = temp;
    outline_to_path(face, *outline, font_size_to_ppem64(size), to_raster(x_offset), *path);
    bitmap: Font_Bitmap;
    rasterize_lines(path.lines, *bitmap);
    return bitmap, .{};
}

// Adds an outline (from [glyph_outline]) to `path`, scaled to `ppem64` (1/64 pixels per em), y flipped to point
// down, and moved right by `x_shift` (1/256 pixel). Off-curve points become quadratic curves.
outline_to_path :: (face: *Font_Face, outline: *Font_Outline, ppem64: s64, x_shift: s64, path: *Font_Path) {
    upem16 := cast(s64) face.units_per_em * 16;
    Q :: struct {
        x: s64;
        y: s64;
        on: bool;
    }
    scale :: (p: Font_Point, ppem64: s64, upem16: s64, x_shift: s64) -> Q {
        return .{ font_div_round(p.x * ppem64, upem16) + x_shift, -font_div_round(p.y * ppem64, upem16), p.on_curve };
    }
    mid :: (a: Q, b: Q) -> Q {
        return .{ font_div_floor(a.x + b.x, 2), font_div_floor(a.y + b.y, 2), true };
    }
    first := 0;
    for end: outline.contour_ends {
        defer first = end + 1;
        n := end - first + 1;
        if n < 2 || end >= outline.points.count continue;
        pts := array_view(outline.points, first, n);
        start: Q;
        begin, count: int;
        p0 := scale(pts[0], ppem64, upem16, x_shift);
        pn := scale(pts[n - 1], ppem64, upem16, x_shift);
        if p0.on {
            start = p0;
            begin = 1;
            count = n - 1;
        } else if pn.on {
            start = pn;
            begin = 0;
            count = n - 1;
        } else {
            start = mid(pn, p0);
            begin = 0;
            count = n;
        }
        move_to_fixed(path, start.x, start.y);
        control: Q;
        pending := false;
        for k: 0..count - 1 {
            q := scale(pts[(begin + k) % n], ppem64, upem16, x_shift);
            if q.on {
                if pending quad_to_fixed(path, control.x, control.y, q.x, q.y);
                else line_to_fixed(path, q.x, q.y);
                pending = false;
            } else {
                if pending {
                    m := mid(control, q);
                    quad_to_fixed(path, control.x, control.y, m.x, m.y);
                }
                control = q;
                pending = true;
            }
        }
        if pending quad_to_fixed(path, control.x, control.y, start.x, start.y);
        close_path(path);
    }
}

// Subpixel positions a cache keeps for each glyph and size: quarter pixels.
FONT_SUBPIXEL_STEPS :: 4;

// A glyph in the atlas: its rectangle there, and where it goes from its origin (as in [Font_Bitmap]).
Font_Cached_Glyph :: struct {
    atlas_x: s32;
    atlas_y: s32;
    width: s32;
    height: s32;
    left: s32;
    top: s32;
}

// A cached glyph's coverage, viewed in place: `pixels` is its first row, rows `stride` bytes apart. Borrowed from the
// cache until the next call that adds to it.
Font_Glyph_Image :: struct {
    width: int;
    height: int;
    left: int;
    top: int;
    stride: int;
    pixels: *u8;
}

// Glyph bitmaps kept by glyph, size and subpixel position in one atlas, a coverage texture `atlas_width` wide that
// grows in height to `max_atlas_height` and is emptied when full (`flushes` counts those times). Make one with
// [make_glyph_cache], which allocates nothing; the first glyph allocates from `context.allocator` as it is then, and
// the cache keeps using that allocator. Release with [free_glyph_cache].
Font_Glyph_Cache :: struct {
    face: Font_Face;
    atlas_width := 512;
    max_atlas_height := 2048;
    atlas: [] u8; // atlas_width * atlas_height coverage values
    atlas_height: int;
    atlas_changed: bool; // set when a glyph is added; clear it when you've uploaded the atlas
    flushes: int;
    glyph_count: int;

    allocator: Allocator;
    entries: Table(u64, Font_Cached_Glyph);
    shelves: [..] Font_Shelf;
    next_y: int;
    outline: Font_Outline;
    path: Font_Path;
    oversize: Font_Bitmap; // a glyph too big for the atlas, kept only until the next call
}

Font_Shelf :: struct {
    y: int;
    height: int;
    x: int;
}

// A cache for `face`'s glyphs. It allocates nothing until it is used.
make_glyph_cache :: (face: Font_Face, atlas_width := 512, max_atlas_height := 2048) -> Font_Glyph_Cache {
    c: Font_Glyph_Cache;
    c.face = face;
    c.atlas_width = atlas_width;
    c.max_atlas_height = max(max_atlas_height, 16);
    return c;
}

free_glyph_cache :: (c: *Font_Glyph_Cache) {
    if c.allocator.proc {
        push_allocator(c.allocator);
        array_free(c.atlas);
        deinit(*c.entries);
        array_free(c.shelves);
        free_outline(*c.outline);
        free_path(*c.path);
        free_bitmap(*c.oversize);
    }
    c.* = .{};
}

// Glyph `glyph` at `ppem64` (1/64 pixels per em) and subpixel position `subpixel` (0 to FONT_SUBPIXEL_STEPS - 1,
// in quarters of a pixel to the right), rendering it into the atlas if it isn't there yet. The image is borrowed
// until the next call. A glyph that can't be read draws as nothing.
cached_glyph :: (c: *Font_Glyph_Cache, glyph: u32, ppem64: s64, subpixel := 0) -> Font_Cached_Glyph, Font_Glyph_Image {
    assert(c.face.data.count > 0, "font: a Font_Glyph_Cache needs a face; make it with make_glyph_cache");
    if !c.allocator.proc c.allocator = context.allocator;
    push_allocator(c.allocator);
    sub := clamp(subpixel, 0, FONT_SUBPIXEL_STEPS - 1);
    key := ((cast(u64) glyph) << 32) | ((cast(u64) (ppem64 & 0xFFFFFF)) << 4) | cast(u64) sub;
    found := table_find_pointer(*c.entries, key);
    if found return found.*, image_of(c, found.*);

    load_glyph_outline(*c.face, glyph, *c.outline);
    c.path.lines.count = 0;
    c.path.open = false;
    outline_to_path(*c.face, *c.outline, ppem64, sub * (FONT_RASTER_ONE / FONT_SUBPIXEL_STEPS), *c.path);
    bitmap: Font_Bitmap;
    rasterize_lines(c.path.lines, *bitmap,, temp);

    entry: Font_Cached_Glyph;
    entry.width = cast(s32) bitmap.width;
    entry.height = cast(s32) bitmap.height;
    entry.left = cast(s32) bitmap.left;
    entry.top = cast(s32) bitmap.top;
    if bitmap.width + 1 > c.atlas_width || bitmap.height + 1 > c.max_atlas_height {
        // Too big for the atlas: kept by itself until the next call.
        free_bitmap(*c.oversize);
        c.oversize = bitmap;
        c.oversize.pixels = array_copy(bitmap.pixels);
        return entry, .{ bitmap.width, bitmap.height, bitmap.left, bitmap.top, bitmap.width, c.oversize.pixels.data };
    }
    x, y, ok := place(c, bitmap.width, bitmap.height);
    if !ok {
        flush(c);
        x, y, ok = place(c, bitmap.width, bitmap.height);
        assert(ok);
    }
    entry.atlas_x = cast(s32) x;
    entry.atlas_y = cast(s32) y;
    for row: 0..bitmap.height - 1 {
        memcpy(c.atlas.data + (y + row) * c.atlas_width + x, bitmap.pixels.data + row * bitmap.width, bitmap.width);
    }
    table_add(*c.entries, key, entry);
    c.glyph_count += 1;
    c.atlas_changed = true;
    return entry, image_of(c, entry);
}

// A 26.6 position as a whole pixel and a subpixel step for [cached_glyph], rounded to the nearest step.
split_position :: (x: s64) -> pixel: int, subpixel: int #no_context {
    STEP :: 64 / FONT_SUBPIXEL_STEPS;
    steps := font_div_floor(x + STEP / 2, STEP);
    return font_div_floor(steps, FONT_SUBPIXEL_STEPS), steps - font_div_floor(steps, FONT_SUBPIXEL_STEPS) * FONT_SUBPIXEL_STEPS;
}

// Draws `layout`'s glyphs into `target` with the first line's baseline starting at pixel (x, y), each glyph's
// coverage composited over what's there (a + b - a b), and anything outside cut off. Glyphs come from `cache`, whose
// face must be the layout's.
draw_layout :: (cache: *Font_Glyph_Cache, layout: *Font_Layout, target: *Font_Bitmap, x: int, y: int) {
    for g: layout.glyphs {
        px, sub := split_position(g.x);
        py := font_div_floor(g.y + 32, 64);
        _, image := cached_glyph(cache, g.glyph, layout.ppem64, sub);
        ox := x + px + image.left;
        oy := y + py - image.top;
        for row: 0..image.height - 1 {
            ty := oy + row;
            if ty < 0 || ty >= target.height continue;
            for col: 0..image.width - 1 {
                tx := ox + col;
                if tx < 0 || tx >= target.width continue;
                a := cast(u32) image.pixels[row * image.stride + col];
                if !a continue;
                d := *target.pixels[ty * target.width + tx];
                b := cast(u32) d.*;
                d.* = cast(u8) (a + b - (a * b + 127) / 255);
            }
        }
    }
}

#scope_module

image_of :: (c: *Font_Glyph_Cache, g: Font_Cached_Glyph) -> Font_Glyph_Image {
    return .{ g.width, g.height, g.left, g.top, c.atlas_width, c.atlas.data + g.atlas_y * c.atlas_width + g.atlas_x };
}

// Finds room for a w x h glyph, with a pixel of space right and below so neighbours don't bleed under filtering.
place :: (c: *Font_Glyph_Cache, w: int, h: int) -> x: int, y: int, ok: bool {
    if w == 0 || h == 0 return 0, 0, true;
    for *c.shelves {
        if h < it.height && it.height <= h + 1 + h / 4 + 2 && it.x + w < c.atlas_width {
            x := it.x;
            it.x += w + 1;
            return x, it.y, true;
        }
    }
    if c.next_y + h + 1 > c.atlas_height {
        need := c.next_y + h + 1;
        if need > c.max_atlas_height return 0, 0, false;
        height := max(c.atlas_height, 64);
        while height < need height *= 2;
        height = min(height, c.max_atlas_height);
        grown := NewArray(c.atlas_width * height, u8);
        if c.atlas.count memcpy(grown.data, c.atlas.data, c.atlas.count);
        array_free(c.atlas);
        c.atlas = grown;
        c.atlas_height = height;
    }
    array_add(*c.shelves, .{ c.next_y, h + 1, w + 1 });
    y := c.next_y;
    c.next_y += h + 1;
    return 0, y, true;
}

flush :: (c: *Font_Glyph_Cache) {
    table_reset_keeping_memory(*c.entries);
    c.shelves.count = 0;
    c.next_y = 0;
    memset(c.atlas.data, 0, c.atlas.count);
    c.flushes += 1;
    c.glyph_count = 0;
}
