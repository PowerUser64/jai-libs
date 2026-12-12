// The rasterizer against exact areas: rectangles with edges anywhere, a circle made of quadratic curves against the
// true circle's area in each pixel, glyphs whose areas are known, and FreeType's rendering of real glyphs.

rectangles_cover_their_exact_area :: (t: *Test) {
    // Each pixel's coverage is the area of the rectangle in it, rounded: exact, as edges are in 1/256 pixel.
    Rect :: struct {
        x0: float64;
        y0: float64;
        x1: float64;
        y1: float64;
    }
    RECTS :: Rect.[.{ 1.5, 1.25, 4.5, 3.75 }, .{ 0.1015625, 0.3984375, 6.89453125, 2.0 }, .{ 2, 2, 3, 3 }, .{ 0.75, 0.5, 0.875, 5.25 }];
    for r: RECTS {
        for reversed: 0..1 {
            path: Font_Path;
            defer free_path(*path);
            if reversed {
                move_to(*path, r.x0, r.y0);
                line_to(*path, r.x0, r.y1);
                line_to(*path, r.x1, r.y1);
                line_to(*path, r.x1, r.y0);
            } else {
                move_to(*path, r.x0, r.y0);
                line_to(*path, r.x1, r.y0);
                line_to(*path, r.x1, r.y1);
                line_to(*path, r.x0, r.y1);
            }
            b := rasterize_path(*path, 8, 6);
            defer free_bitmap(*b);
            for y: 0..5 for x : 0..7 {
                w := max(cast(float64) 0, min(r.x1, x + 1.0) - max(r.x0, cast(float64) x));
                h := max(cast(float64) 0, min(r.y1, y + 1.0) - max(r.y0, cast(float64) y));
                want := cast(int) floor(w * h * 255 + 0.5);
                expect_equal(cast(int) b.pixels[y * 8 + x], want, tprint("% pixel (%, %)", r, x, y));
            }
        }
    }
} @test

// The area of the disc of radius r at (cx, cy) within the pixel at (px, py), by Simpson's rule over x of the
// clipped chord: an independent reference, good to about 1e-6 of a pixel with 2000 steps.
disc_area_in_pixel :: (cx: float64, cy: float64, r: float64, px: int, py: int) -> float64 {
    N :: 2000;
    x0 := cast(float64) px;
    chord :: (x: float64, cx: float64, cy: float64, r: float64, py: int) -> float64 {
        dx := x - cx;
        if abs(dx) >= r return 0; // no NaN: a pixel and the circle given
        h := sqrt(r * r - dx * dx);
        return max(cast(float64) 0, min(cy + h, py + 1.0) - max(cy - h, cast(float64) py));
    }
    sum := chord(x0, cx, cy, r, py) + chord(x0 + 1, cx, cy, r, py);
    for i: 1..N - 1 sum += (ifx i % 2 then 4.0 else 2.0) * chord(x0 + cast(float64) i / N, cx, cy, r, py);
    return sum / (3 * N);
}

a_circle_of_curves_covers_the_circles_area :: (t: *Test) {
    // 16 quadratic arcs, each through its ends on the circle with the control point where their tangents meet:
    // within 0.0002 r of the circle. The rasterizer flattens them into lines within 1/64 pixel of the curves, inside
    // them, and rounds coverage to 1/255. So a pixel may lose up to sqrt(2)/64 of its area to the flattening, plus
    // half a level, and the whole up to the perimeter times 1/64.
    cx, cy, r: float64 = 9.3, 8.6, 6.7;
    N :: 16;
    path: Font_Path;
    defer free_path(*path);
    k := r / cos(PI64 / N);
    move_to(*path, cx + r, cy);
    for i: 0..N - 1 {
        a := TAU64 * (i + 0.5) / N;
        b := TAU64 * (i + 1) / N;
        quad_to(*path, cx + k * cos(a), cy + k * sin(a), cx + r * cos(b), cy + r * sin(b));
    }
    bitmap := rasterize_path(*path, 20, 18);
    defer free_bitmap(*bitmap);
    worst: float64 = 0;
    total: float64 = 0;
    for y: 0..17 for x : 0..19 {
        want := disc_area_in_pixel(cx, cy, r, x, y);
        got := cast(float64) bitmap.pixels[y * 20 + x] / 255;
        worst = max_or_nan(worst, abs(got - want));
        total += got;
    }
    if !assert_that(worst, at_most(sqrt(2.0) / 64 + 0.5 / 255 + 0.0002 * r)) print("worst pixel off by % of 255\n", worst * 255);
    if !assert_that(total, at_most(PI64 * r * r)) || !assert_that(PI64 * r * r - total, at_most(TAU64 * r / 64)) print("area %, the disc's %\n", total, PI64 * r * r);
} @test

synthetic_glyphs_cover_their_areas :: (t: *Test) {
    face := open_test_font("SYNTHETIC");
    // At 1000 units per em and 25.6 pixels per em, the square (100 to 600 units across, 0 to 500 up) is from 2.56
    // to 15.36 pixels right and 12.8 pixels tall: its total
    // coverage is 12.8^2 * 255 to within rounding, its inside pixels full, and its box where the outline says.
    b := render_glyph(*face, glyph_index(*face, #char "A"), 25.6);
    defer free_bitmap(*b);
    expect(b.left == 2 && b.top == 13 && b.width == 14 && b.height == 13, tprint("% % % %", b.left, b.top, b.width, b.height));
    sum := 0;
    for b.pixels sum += it;
    if !assert_that(abs(sum - 12.8 * 12.8 * 255), at_most(cast(float64) b.pixels.count / 2)) print("sum %\n", sum);
    expect(b.pixels[5 * b.width + 5] == 255);
    // The ring is the outer circle less the inner: pi (300^2 - 150^2) units, scaled.
    ring := render_glyph(*face, glyph_index(*face, #char "Q"), 40, 0.25);
    defer free_bitmap(*ring);
    s: float64 = 40.0 / 1000;
    want := PI64 * (300 * 300 - 150 * 150) * s * s;
    got: float64 = 0;
    for ring.pixels got += cast(float64) it / 255;
    if !assert_that(abs(got - want), at_most(0.005 * want)) print("ring area %, want %\n", got, want);
    expect(ring.pixels[(ring.height / 2) * ring.width + ring.width / 2] == 0, "the ring's hole is empty");
} @test

// Coverage against FreeType 2.14.1's, from tools/oracle. Both compute exact areas of flattened outlines, but
// FreeType flattens a quadratic until its second difference is under 1/4 pixel, so its lines stray up to 1/16 pixel
// from the curve, where these stray up to 1/64; and it rounds points to 1/64 pixel, these to 1/256. A pixel that an
// edge crosses can so differ by about (1/16 + 1/64) * 255 = 20 levels on a curve, and less on straight edges. The
// test allows 24 at any pixel and a mean of 6 over the pixels an edge crosses (those not 0 or 255 in either).
coverage_matches_freetype :: (t: *Test) {
    worst_all, count := 0, 0;
    worst_mean: float64;
    for e: EXPECTED_FREETYPE {
        face := open_test_font(e.font);
        outline := glyph_outline(*face, e.glyph);
        defer free_outline(*outline);
        path: Font_Path;
        defer free_path(*path);
        outline_to_path(*face, *outline, e.ppem64, 0, *path);
        b := rasterize_path(*path);
        defer free_bitmap(*b);
        // Compare over the union of both boxes, in pixels from the origin, y down.
        x0 := min(b.left, e.left);
        y0 := min(-b.top, -e.top);
        x1 := max(b.left + b.width, e.left + e.width);
        y1 := max(-b.top + b.height, -e.top + e.height);
        worst, total, edges := 0, 0, 0;
        for y: y0..y1 - 1 for x : x0..x1 - 1 {
            ours, theirs := 0, 0;
            bx, by := x - b.left, y + b.top;
            if bx >= 0 && bx < b.width && by >= 0 && by < b.height ours = b.pixels[by * b.width + bx];
            ex, ey := x - e.left, y + e.top;
            if ex >= 0 && ex < e.width && ey >= 0 && ey < e.height {
                at := 2 * (ey * e.width + ex);
                theirs = hex_value(e.hex[at]) * 16 + hex_value(e.hex[at + 1]);
            }
            d := abs(ours - theirs);
            if (ours % 255) || (theirs % 255) edges += 1;
            worst = max(worst, d);
            total += d;
        }
        mean := cast(float64) total / max(edges, 1);
        if !assert_that(worst, at_most(24)) || !assert_that(mean, at_most(6)) print("% glyph % at %/64: worst %, mean % over % edge pixels\n", e.font, e.glyph, e.ppem64, worst, mean, edges);
        worst_mean = max_or_nan(worst_mean, mean);
        worst_all = max(worst_all, worst);
        count += 1;
    }
    expect(count >= 30, tprint("only % glyphs", count));
    print("% glyphs, worst pixel % of 255, worst mean over edge pixels %\n", count, worst_all, worst_mean);
} @test
