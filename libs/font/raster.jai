// The rasterizer: outlines are flattened into lines and each line adds its exact signed area to an accumulation
// buffer, which a running sum along each row turns into coverage. This is the signed-area accumulation of
// Raph Levien's font-rs (https://github.com/raphlinus/font-rs, Apache-2.0 or MIT) and of stb_truetype 2's
// rasterizer (Sean Barrett, public domain or MIT), done here in integers: coordinates are in 1/256 pixel, and each
// piece of a line within one pixel adds the trapezoid it bounds there, so a pixel's coverage is exact for the
// flattened outline. Only the algorithm is followed; the code is written here.
//
// Coverage is the absolute value of the winding area, clamped to one: exact for outlines whose contours don't
// overlap, and where they do, the nonzero rule inside, with pixels on overlapping edges a little darker.

// Units per pixel in [Font_Path] coordinates and in the rasterizer.
FONT_RASTER_ONE :: 256;

// Coverage, 0 to 255, for a rectangle of pixels, rows top to bottom. `left` and `top` place it: its top-left pixel is
// at (left, -top) from the origin it was drawn about, as FreeType's bitmap_left and bitmap_top do, so for a glyph
// `top` is how far it reaches above the baseline.
Font_Bitmap :: struct {
    width: int;
    height: int;
    left: int;
    top: int;
    pixels: [] u8;
}

free_bitmap :: (bitmap: *Font_Bitmap) {
    array_free(bitmap.pixels);
    bitmap.* = .{};
}

// A shape to fill, in pixels with y down, kept as lines in 1/256 pixel. Curves are flattened as they're added, to
// within 1/64 pixel. Release with [free_path].
Font_Path :: struct {
    lines: [..] Font_Line_Segment;
    start_x: s64;
    start_y: s64;
    x: s64;
    y: s64;
    open: bool;
}

Font_Line_Segment :: struct {
    x0: s32;
    y0: s32;
    x1: s32;
    y1: s32;
}

free_path :: (path: *Font_Path) {
    array_free(path.lines);
    path.* = .{};
}

// Starts a contour at (x, y) pixels, closing the one before.
move_to :: (path: *Font_Path, x: float64, y: float64) {
    move_to_fixed(path, to_raster(x), to_raster(y));
}

line_to :: (path: *Font_Path, x: float64, y: float64) {
    line_to_fixed(path, to_raster(x), to_raster(y));
}

// A quadratic Bezier curve from the current point, with control point (cx, cy), to (x, y).
quad_to :: (path: *Font_Path, cx: float64, cy: float64, x: float64, y: float64) {
    quad_to_fixed(path, to_raster(cx), to_raster(cy), to_raster(x), to_raster(y));
}

// A cubic Bezier curve from the current point, with control points (c1x, c1y) and (c2x, c2y), to (x, y).
cubic_to :: (path: *Font_Path, c1x: float64, c1y: float64, c2x: float64, c2y: float64, x: float64, y: float64) {
    cubic_to_fixed(path, to_raster(c1x), to_raster(c1y), to_raster(c2x), to_raster(c2y), to_raster(x), to_raster(y));
}

// Closes the contour with a line back to its start. Rasterizing closes open contours too.
close_path :: (path: *Font_Path) {
    if path.open && (path.x != path.start_x || path.y != path.start_y) add_line(path, path.x, path.y, path.start_x, path.start_y);
    path.x, path.y = path.start_x, path.start_y;
    path.open = false;
}

// The same, in 1/256 pixel.
move_to_fixed :: (path: *Font_Path, x: s64, y: s64) {
    close_path(path);
    path.start_x, path.start_y = x, y;
    path.x, path.y = x, y;
    path.open = true;
}

line_to_fixed :: (path: *Font_Path, x: s64, y: s64) {
    add_line(path, path.x, path.y, x, y);
    path.x, path.y = x, y;
}

quad_to_fixed :: (path: *Font_Path, cx: s64, cy: s64, x: s64, y: s64) {
    // Uniform steps in t: n lines from a quadratic with second difference D are within |D| / (4 n^2) of it.
    x0, y0 := path.x, path.y;
    dd := max(abs(x0 - 2 * cx + x), abs(y0 - 2 * cy + y));
    n := steps_for(dd, 4);
    nn := n * n;
    px, py := x0, y0;
    for i: 1..n - 1 {
        s := n - i;
        qx := font_div_round(s * s * x0 + 2 * s * i * cx + i * i * x, nn);
        qy := font_div_round(s * s * y0 + 2 * s * i * cy + i * i * y, nn);
        add_line(path, px, py, qx, qy);
        px, py = qx, qy;
    }
    add_line(path, px, py, x, y);
    path.x, path.y = x, y;
}

cubic_to_fixed :: (path: *Font_Path, c1x: s64, c1y: s64, c2x: s64, c2y: s64, x: s64, y: s64) {
    // The second derivative is at most 6 max(|P0 - 2 P1 + P2|, |P1 - 2 P2 + P3|), so n lines are within
    // 6 D / (8 n^2) of the curve.
    x0, y0 := path.x, path.y;
    dd := max(max(abs(x0 - 2 * c1x + c2x), abs(y0 - 2 * c1y + c2y)), max(abs(c1x - 2 * c2x + x), abs(c1y - 2 * c2y + y)));
    n := steps_for(dd * 6, 8);
    nnn := n * n * n;
    px, py := x0, y0;
    for i: 1..n - 1 {
        s := n - i;
        a, b, c, e := s * s * s, 3 * s * s * i, 3 * s * i * i, i * i * i;
        qx := font_div_round(a * x0 + b * c1x + c * c2x + e * x, nnn);
        qy := font_div_round(a * y0 + b * c1y + c * c2y + e * y, nnn);
        add_line(path, px, py, qx, qy);
        px, py = qx, qy;
    }
    add_line(path, px, py, x, y);
    path.x, path.y = x, y;
}

// The path filled, as coverage, over the pixels it touches (the bitmap's left and top say where they are), allocated
// from `context.allocator`.
rasterize_path :: (path: *Font_Path) -> Font_Bitmap {
    close_path(path);
    bitmap: Font_Bitmap;
    rasterize_lines(path.lines, *bitmap);
    return bitmap;
}

// The path filled, over the pixels from (0, 0) to (width, height), allocated from `context.allocator`; parts of the
// path outside are cut off.
rasterize_path :: (path: *Font_Path, width: int, height: int) -> Font_Bitmap {
    full := rasterize_path(path,, temp);
    bitmap: Font_Bitmap;
    bitmap.width, bitmap.height = width, height;
    bitmap.pixels = NewArray(width * height, u8);
    for row: 0..full.height - 1 {
        y := row - full.top;
        if y < 0 || y >= height continue;
        for col: 0..full.width - 1 {
            x := col + full.left;
            if x < 0 || x >= width continue;
            bitmap.pixels[y * width + x] = full.pixels[row * full.width + col];
        }
    }
    return bitmap;
}

#scope_module

FLATNESS :: FONT_RASTER_ONE / 64; // lines stay within this of a curve
MAX_CURVE_STEPS :: 256;

to_raster :: (v: float64) -> s64 {
    return cast(s64) floor(v * FONT_RASTER_ONE + 0.5);
}

// The number of lines for a curve: the least n with dd / (k n^2) <= FLATNESS.
steps_for :: (dd: s64, k: s64) -> s64 {
    if dd <= k * FLATNESS return 1;
    n := isqrt(font_div_floor(dd + k * FLATNESS - 1, k * FLATNESS));
    while k * FLATNESS * n * n < dd n += 1;
    return min(n, MAX_CURVE_STEPS);
}

isqrt :: (v: s64) -> s64 {
    if v <= 0 return 0;
    x := v;
    y := (x + 1) / 2;
    while y < x {
        x = y;
        y = (x + v / x) / 2;
    }
    return x;
}

add_line :: (path: *Font_Path, x0: s64, y0: s64, x1: s64, y1: s64) {
    if y0 == y1 return; // horizontal lines add no area
    array_add(*path.lines, .{ cast(s32) x0, cast(s32) y0, cast(s32) x1, cast(s32) y1 });
}

// Fills `bitmap` (its pixels from context.allocator) with the lines' coverage, sized to their bounds.
rasterize_lines :: (lines: [] Font_Line_Segment, bitmap: *Font_Bitmap) {
    if !lines.count {
        bitmap.* = .{};
        return;
    }
    U :: FONT_RASTER_ONE;
    min_x, min_y, max_x, max_y := lines[0].x0, lines[0].y0, lines[0].x0, lines[0].y0;
    for lines {
        min_x = min(min_x, min(it.x0, it.x1));
        max_x = max(max_x, max(it.x0, it.x1));
        min_y = min(min_y, min(it.y0, it.y1));
        max_y = max(max_y, max(it.y0, it.y1));
    }
    left := font_div_floor(min_x, U);
    top := font_div_floor(min_y, U);
    width := font_div_floor(max_x + U - 1, U) - left;
    height := font_div_floor(max_y + U - 1, U) - top;
    bitmap.left = left;
    bitmap.top = -top;
    bitmap.width = width;
    bitmap.height = height;
    bitmap.pixels = NewArray(width * height, u8);
    stride := width + 2;
    acc := NewArray(stride * height, s32,, temp);
    ox, oy := left * U, top * U;
    for lines accumulate_line(acc, stride, height, it.x0 - ox, it.y0 - oy, it.x1 - ox, it.y1 - oy);
    FULL :: 2 * U * U;
    for row: 0..height - 1 {
        sum: s64;
        for col: 0..width - 1 {
            sum += acc[row * stride + col];
            a := min(abs(sum), FULL);
            bitmap.pixels[row * width + col] = cast(u8) ((a * 255 + FULL / 2) / FULL);
        }
    }
}

// Adds one line's signed area. Coordinates are in 1/256 pixel from the buffer's top left, all inside it. Each row
// the line crosses is split at pixel columns, and each piece adds the trapezoid between it and the pixel's right
// edge to its own cell and the rest of its height to the next, in units of 1/(2 * 256 * 256) pixel.
accumulate_line :: (acc: [] s32, stride: int, height: int, x0: s64, y0: s64, x1: s64, y1: s64) {
    U :: FONT_RASTER_ONE;
    if y0 == y1 return;
    dir: s64 = 1;
    if y0 > y1 {
        x0, y0, x1, y1 = x1, y1, x0, y0;
        dir = -1;
    }
    dx := x1 - x0;
    dy := y1 - y0;
    first_row := y0 / U;
    last_row := (y1 - 1) / U;
    for row: first_row..last_row {
        if row < 0 || row >= height continue;
        top := row * U;
        ya := max(y0, top);
        yb := min(y1, top + U);
        xa := ifx ya == y0 then x0 else x0 + font_div_floor((ya - y0) * dx, dy);
        xb := ifx yb == y1 then x1 else x0 + font_div_floor((yb - y0) * dx, dy);
        accumulate_row(acc, row * stride, xa, ya - top, xb, yb - top, dir);
    }
}

// One row's piece of a line, from (xa, ya) to (xb, yb), ya < yb within the row, split at pixel columns.
accumulate_row :: (acc: [] s32, base: int, xa: s64, ya: s64, xb: s64, yb: s64, dir: s64) {
    U :: FONT_RASTER_ONE;
    ca := xa / U;
    cb := xb / U;
    if ca == cb {
        add_cell(acc, base, ca, xa - ca * U, xb - ca * U, (yb - ya) * dir);
        return;
    }
    dx := xb - xa;
    dy := yb - ya;
    px, py := xa, ya;
    if xa < xb {
        for c: ca..cb - 1 {
            boundary := (c + 1) * U;
            by := ya + font_div_floor((boundary - xa) * dy, dx);
            add_cell(acc, base, c, px - c * U, U, (by - py) * dir);
            px, py = boundary, by;
        }
        add_cell(acc, base, cb, px - cb * U, xb - cb * U, (yb - py) * dir);
    } else {
        // Leftwards: the boundaries are the left edges of the cells from ca down.
        c := ca;
        while c > cb {
            boundary := c * U;
            by := ya + font_div_floor((xa - boundary) * dy, xa - xb);
            add_cell(acc, base, c, px - c * U, 0, (by - py) * dir);
            px, py = boundary, by;
            c -= 1;
        }
        add_cell(acc, base, cb, px - cb * U, xb - cb * U, (yb - py) * dir);
    }
}

// A piece within cell `c` from x offset fa to fb (0 to 256) and signed height h: its area to the right of the piece
// in this cell, and the rest of the row's height in the next.
add_cell :: (acc: [] s32, base: int, c: s64, fa: s64, fb: s64, h: s64) #no_context {
    if !h return;
    U :: FONT_RASTER_ONE;
    acc[base + c] += cast(s32) (h * (2 * U - fa - fb));
    acc[base + c + 1] += cast(s32) (h * (fa + fb));
}
