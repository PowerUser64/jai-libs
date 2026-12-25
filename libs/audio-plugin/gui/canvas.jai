// The software renderer: a pixel buffer and the shapes the widgets need, anti-aliased by exact coverage at each
// pixel's centre. Output is deterministic: only +, -, *, / and sqrt, which IEEE 754 rounds the same on every
// platform, and no libm (angles use [det_atan2], [det_sin] and [det_cos] below), so the same calls give the same
// pixels on every platform, which is what lets the tests compare against golden images exactly.

// 0x00RRGGBB. In memory, little-endian, that's B, G, R, 0: what X11's 24-bit TrueColor, a Windows 32-bit DIB and
// Core Graphics' 32-bit little-endian "no alpha, skip first" images read, so a canvas is blitted as it is.
Color :: u32;

rgb :: (r: int, g: int, b: int) -> Color #no_context {
    return (cast(u32) (r & 0xFF) << 16) | (cast(u32) (g & 0xFF) << 8) | cast(u32) (b & 0xFF);
}

// A pixel buffer in physical pixels.
Canvas :: struct {
    width: int;
    height: int;
    pixels: [] Color;    // width * height, rows top to bottom
    // While `clipped`, drawing changes only the pixels from (clip_x0, clip_y0) up to, not including, (clip_x1, clip_y1). [clear] ignores it.
    clipped: bool;
    clip_x0: int;
    clip_y0: int;
    clip_x1: int;
    clip_y1: int;
}

// Limits drawing to a rectangle, in physical pixels, until [unclip].
clip :: (c: *Canvas, x: int, y: int, w: int, h: int) {
    c.clipped = true;
    c.clip_x0, c.clip_y0, c.clip_x1, c.clip_y1 = x, y, x + w, y + h;
}

unclip :: (c: *Canvas) {
    c.clipped = false;
}

make_canvas :: (width: int, height: int) -> Canvas {
    c: Canvas;
    c.width = width;
    c.height = height;
    c.pixels = NewArray(width * height, Color);
    return c;
}

free_canvas :: (c: *Canvas) {
    array_free(c.pixels);
    c.* = .{};
}

clear :: (c: *Canvas, color: Color) {
    for * c.pixels it.* = color;
}

// Blends `color` over the pixel at (x, y) with coverage 0 to 1. Outside the canvas, nothing.
blend :: (c: *Canvas, x: int, y: int, color: Color, coverage: float64) #no_context {
    if x < 0 || y < 0 || x >= c.width || y >= c.height || coverage <= 0 return;
    if c.clipped && (x < c.clip_x0 || y < c.clip_y0 || x >= c.clip_x1 || y >= c.clip_y1) return;
    a := cast(u32) (coverage * 255 + 0.5);
    if a >= 255 { c.pixels[y * c.width + x] = color; return; }
    d := c.pixels[y * c.width + x];
    mix :: (s: u32, d: u32, a: u32) -> u32 #expand { return (s * a + d * (255 - a) + 127) / 255; }
    r := mix((color >> 16) & 0xFF, (d >> 16) & 0xFF, a);
    g := mix((color >> 8) & 0xFF, (d >> 8) & 0xFF, a);
    b := mix(color & 0xFF, d & 0xFF, a);
    c.pixels[y * c.width + x] = (r << 16) | (g << 8) | b;
}

fill_rect :: (c: *Canvas, x: int, y: int, w: int, h: int, color: Color) {
    x0 := max(x, 0);
    y0 := max(y, 0);
    x1 := min(x + w, c.width);
    y1 := min(y + h, c.height);
    if c.clipped {
        x0, y0, x1, y1 = max(x0, c.clip_x0), max(y0, c.clip_y0), min(x1, c.clip_x1), min(y1, c.clip_y1);
    }
    for py: y0..y1 - 1 for px: x0..x1 - 1 c.pixels[py * c.width + px] = color;
}

// A rectangle with corners of radius `r`, anti-aliased, in physical pixels.
fill_rounded_rect :: (c: *Canvas, x: float64, y: float64, w: float64, h: float64, r: float64, color: Color) {
    x0 := cast(int) floor(x);
    y0 := cast(int) floor(y);
    x1 := cast(int) ceil(x + w);
    y1 := cast(int) ceil(y + h);
    cx := x + w / 2;
    cy := y + h / 2;
    hx := w / 2 - r;
    hy := h / 2 - r;
    for py: y0..y1 - 1 for px: x0..x1 - 1 {
        // The signed distance from the pixel's centre to the rounded box.
        qx := abs(px + 0.5 - cx) - hx;
        qy := abs(py + 0.5 - cy) - hy;
        ox := max(qx, 0.0);
        oy := max(qy, 0.0);
        d := sqrt(ox * ox + oy * oy) + min(max(qx, qy), 0.0) - r;
        blend(c, px, py, color, clamp(0.5 - d, 0.0, 1.0));
    }
}

// The outline of a rounded rectangle, `thickness` wide inside its edge, anti-aliased, in physical pixels.
stroke_rounded_rect :: (c: *Canvas, x: float64, y: float64, w: float64, h: float64, r: float64, thickness: float64, color: Color) {
    x0 := cast(int) floor(x);
    y0 := cast(int) floor(y);
    x1 := cast(int) ceil(x + w);
    y1 := cast(int) ceil(y + h);
    cx := x + w / 2;
    cy := y + h / 2;
    hx := w / 2 - r;
    hy := h / 2 - r;
    t := thickness / 2;
    for py: y0..y1 - 1 for px: x0..x1 - 1 {
        qx := abs(px + 0.5 - cx) - hx;
        qy := abs(py + 0.5 - cy) - hy;
        ox := max(qx, 0.0);
        oy := max(qy, 0.0);
        d := sqrt(ox * ox + oy * oy) + min(max(qx, qy), 0.0) - r;
        blend(c, px, py, color, clamp(t + 0.5 - abs(d + t), 0.0, 1.0));
    }
}

fill_circle :: (c: *Canvas, cx: float64, cy: float64, r: float64, color: Color) {
    for py: cast(int) floor(cy - r - 1)..cast(int) ceil(cy + r + 1) {
        for px: cast(int) floor(cx - r - 1)..cast(int) ceil(cx + r + 1) {
            dx := px + 0.5 - cx;
            dy := py + 0.5 - cy;
            blend(c, px, py, color, clamp(r + 0.5 - sqrt(dx * dx + dy * dy), 0.0, 1.0));
        }
    }
}

// A line `thickness` wide with round ends.
draw_line :: (c: *Canvas, x0: float64, y0: float64, x1: float64, y1: float64, thickness: float64, color: Color) {
    h := thickness / 2;
    for py: cast(int) floor(min(y0, y1) - h - 1)..cast(int) ceil(max(y0, y1) + h + 1) {
        for px: cast(int) floor(min(x0, x1) - h - 1)..cast(int) ceil(max(x0, x1) + h + 1) {
            d := segment_distance(px + 0.5, py + 0.5, x0, y0, x1, y1);
            blend(c, px, py, color, clamp(h + 0.5 - d, 0.0, 1.0));
        }
    }
}

// An arc of the circle at (cx, cy) with radius `r`, `thickness` wide with round ends, from angle `a0` to `a1`
// (radians, a1 > a0), measured clockwise from straight up.
draw_arc :: (c: *Canvas, cx: float64, cy: float64, r: float64, thickness: float64, a0: float64, a1: float64, color: Color) {
    h := thickness / 2;
    ex0, ey0 := cx + r * det_sin(a0), cy - r * det_cos(a0);
    ex1, ey1 := cx + r * det_sin(a1), cy - r * det_cos(a1);
    for py: cast(int) floor(cy - r - h - 1)..cast(int) ceil(cy + r + h + 1) {
        for px: cast(int) floor(cx - r - h - 1)..cast(int) ceil(cx + r + h + 1) {
            dx := px + 0.5 - cx;
            dy := py + 0.5 - cy;
            a := det_atan2(dx, -dy);        // clockwise from up, -pi to pi
            if a < a0 a += TAU64;
            d: float64;
            if a >= a0 && a <= a1 {
                d = abs(sqrt(dx * dx + dy * dy) - r);
            } else {
                // Past an end: the distance to the nearer end cap.
                d0 := sqrt((px + 0.5 - ex0) * (px + 0.5 - ex0) + (py + 0.5 - ey0) * (py + 0.5 - ey0));
                d1 := sqrt((px + 0.5 - ex1) * (px + 0.5 - ex1) + (py + 0.5 - ey1) * (py + 0.5 - ey1));
                d = min(d0, d1);
            }
            blend(c, px, py, color, clamp(h + 0.5 - d, 0.0, 1.0));
        }
    }
}

// Text in the 8x8 font, each font pixel `scale` physical pixels square, its top left at (x, y). Characters outside
// printable ASCII draw as '?'.
draw_text :: (c: *Canvas, x: int, y: int, text: string, color: Color, scale: int) {
    for i: 0..text.count - 1 {
        ch := cast(int) text[i];
        if ch < FONT_FIRST || ch > FONT_LAST ch = #char "?";
        glyph := (ch - FONT_FIRST) * FONT_SIZE;
        for row: 0..FONT_SIZE - 1 {
            bits := FONT8X8[glyph + row];
            for col: 0..FONT_SIZE - 1 {
                if (bits >> col) & 1 fill_rect(c, x + (i * FONT_SIZE + col) * scale, y + row * scale, scale, scale, color);
            }
        }
    }
}

text_width :: (text: string, scale: int) -> int #no_context {
    return text.count * FONT_SIZE * scale;
}

// --- Deterministic math: polynomials in plain arithmetic, the same on every platform

det_sin :: (x: float64) -> float64 {
    // Reduce to [-pi, pi], then to [-pi/2, pi/2], then a Taylor series to x^15: under 1e-12 off there.
    t := x - TAU64 * floor((x + PI64) / TAU64);
    if t > PI64 / 2 t = PI64 - t;
    if t < -PI64 / 2 t = -PI64 - t;
    t2 := t * t;
    s := t;
    term := t;
    for k: 1..7 {
        term = -term * t2 / ((2 * k) * (2 * k + 1));
        s += term;
    }
    return s;
}

det_cos :: (x: float64) -> float64 {
    return det_sin(x + PI64 / 2);
}

// The angle of (x, y) from the positive y axis towards the positive x axis... in the usual atan2(y, x) sense,
// -pi to pi, from an odd polynomial for atan on [0, 1] (Abramowitz and Stegun 4.4.49, under 1e-8 off).
det_atan2 :: (y: float64, x: float64) -> float64 {
    ax := abs(x);
    ay := abs(y);
    if ax == 0 && ay == 0 return 0;
    swap := ay > ax;
    z := ifx swap then ax / ay else ay / ax;
    z2 := z * z;
    a := z * (0.9998660 + z2 * (-0.3302995 + z2 * (0.1801410 + z2 * (-0.0851330 + z2 * 0.0208351))));
    if swap a = PI64 / 2 - a;
    if x < 0 a = PI64 - a;
    if y < 0 a = -a;
    return a;
}

#scope_file

segment_distance :: (px: float64, py: float64, x0: float64, y0: float64, x1: float64, y1: float64) -> float64 {
    vx := x1 - x0;
    vy := y1 - y0;
    l := vx * vx + vy * vy;
    t := ifx l > 0 then ((px - x0) * vx + (py - y0) * vy) / l else 0.0;
    if t < 0 t = 0;
    if t > 1 t = 1;
    dx := px - (x0 + t * vx);
    dy := py - (y0 + t * vy);
    return sqrt(dx * dx + dy * dy);
}
