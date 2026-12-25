// Draws a Dear ImGui frame into pixels in memory. No window, graphics card or system library, and the same pixels each time: for pictures, tests, and windows that show a bitmap, such as
// the editors of audio plugins.
//
// ```jai
// #import "dear-imgui";
// #import "Math";
//
// ui := create_imgui();
// defer close(*ui);
// canvas := make_canvas(320, 200);
// defer free_canvas(*canvas);
//
// for 1..2 {                      // a window is shown from its second frame on
//     begin_frame(*ui, 320, 200);
//     set_next_window_position(.{ 10, 10 });
//     window("Hello", #code { text("Drawn without a window"); });
//     clear_canvas(*canvas, .{ 0.2, 0.3, 0.4, 1 });
//     draw_frame(*canvas, end_frame(*ui));
// }
// assert(get_pixel(canvas, 0, 0) == Vector4.{ 51/255.0, 77/255.0, 102/255.0, 1 });
// assert(get_pixel(canvas, 20, 15) != get_pixel(canvas, 0, 0));
// ```
//
// Memory: a canvas allocates its pixels with `context.allocator`, and drawing allocates only temporary storage, which it gives back. The state of Dear ImGui's textures is in the [Imgui] itself, so there's
// nothing else to make or close.

#import "Basic";
#import "Math";
#import "dear-imgui";

// The order of a pixel's bytes in memory.
Imgui_Pixel_Order :: enum u8 {
    RGBA;   // As in PNG files and most image libraries: the value is 0xAABBGGRR.
    BGRA;   // As X11, Windows and macOS show bitmaps: the value is 0xAARRGGBB.
}

// Pixels to draw on. Make one with [make_canvas], or fill in the members for memory of your own.
Imgui_Canvas :: struct {
    pixels: [] u32;         // Row by row from the top.
    width, height: int;
    stride: int;            // How many pixels to go on for the next row. 0 is `width`.
    order: Imgui_Pixel_Order;
}

// A canvas whose pixels are all 0, which is transparent. Release it with [free_canvas].
make_canvas :: (width: int, height: int, order := Imgui_Pixel_Order.RGBA) -> Imgui_Canvas {
    assert(width >= 0 && height >= 0, "dear-imgui: a canvas of % * % pixels", width, height);
    canvas: Imgui_Canvas;
    canvas.width = width;
    canvas.height = height;
    canvas.order = order;
    canvas.pixels = NewArray(width * height, u32);
    return canvas;
} @Opens

// Releases what [make_canvas] allocated, with the same `context.allocator`.
free_canvas :: (canvas: *Imgui_Canvas) {
    array_free(canvas.pixels);
    canvas.* = .{};
}

// Makes every pixel this color, red, green, blue and alpha from 0 to 1.
clear_canvas :: (canvas: *Imgui_Canvas, color: Vector4) {
    value := to_pixel(canvas.order, color);
    stride := stride_of(canvas);
    for y: 0..canvas.height - 1 {
        row := canvas.pixels.data + y * stride;
        for x: 0..canvas.width - 1 row[x] = value;
    }
}

// The color of one pixel, red, green, blue and alpha from 0 to 1.
get_pixel :: (canvas: Imgui_Canvas, x: int, y: int) -> Vector4 {
    assert(x >= 0 && y >= 0 && x < canvas.width && y < canvas.height, "dear-imgui: no pixel (%, %) in a canvas of % * %", x, y, canvas.width, canvas.height);
    value := canvas.pixels[y * stride_of(*canvas) + x];
    if canvas.order == .BGRA value = swap_red_and_blue(value);
    return .{ channel(value, 0) / 255.0, channel(value, 1) / 255.0, channel(value, 2) / 255.0, channel(value, 3) / 255.0 };
} @UseResult

// A picture for [image]: pixels of your own, with red in the lowest 8 bits, then green, blue and alpha, not multiplied by alpha. Both the pixels and this struct must stay where they are until the frame has been
// drawn: pass it to [software_texture].
Imgui_Picture :: struct {
    pixels: [] u32;
    width, height: int;
    nearest := false;   // When it's shown at another size: the nearest pixel, in place of a mixture of four.
}

// What [image] takes for a picture. Only [draw_frame] understands it, not another renderer.
software_texture :: (picture: *Imgui_Picture) -> Imgui_Texture {
    return .{ id = cast(u64) picture };
} @UseResult

// Draws what [end_frame] gave, over what's on the canvas. The frame's upper left corner is the canvas's, and what doesn't fit isn't drawn.
//
// With a transparent canvas, the result's colors are multiplied by their alpha, as with Dear ImGui's own renderers.
//
// - owns_textures: tells Dear ImGui that its textures are up to date. Say false to take a picture of an interface that another renderer draws too, such as `dear-imgui/app`.
draw_frame :: (canvas: *Imgui_Canvas, frame: Imgui_Frame, owns_textures := true) {
    auto_release_temp();
    stride := stride_of(canvas);
    assert(canvas.width >= 0 && canvas.height >= 0 && stride >= canvas.width && (canvas.height == 0 || canvas.pixels.count >= stride * (canvas.height - 1) + canvas.width),
        "dear-imgui: a canvas of % * % with % pixels to a row needs more than % pixels", canvas.width, canvas.height, stride, canvas.pixels.count);

    // Dear ImGui's own textures are read where it keeps them, so there's nothing to upload. They only have to be acknowledged.
    if owns_textures for texture_requests(frame) finish_texture(it, id = 1);

    target: Target;
    target.pixels = canvas.pixels.data;
    target.stride = stride;
    target.swap = canvas.order == .BGRA;
    for draw: draw_commands(frame) {
        target.x0 = draw.x0;
        target.y0 = draw.y0;
        target.x1 = min(draw.x1, canvas.width);
        target.y1 = min(draw.y1, canvas.height);
        if target.x1 <= target.x0 || target.y1 <= target.y0 continue;
        source := source_of(draw.texture);
        i := 0;
        while i + 2 < draw.indices.count {
            corners: [3] Corner = ---;
            for * corners {
                vertex := *draw.vertices[draw.indices[i + it_index]];
                x := (vertex.position.x - frame.position.x) * frame.pixel_scale.x;
                y := (vertex.position.y - frame.position.y) * frame.pixel_scale.y;
                // Rounded to 1/256 of a pixel, as graphics cards do, so that triangles with a common edge fit together exactly.
                it.x = to_subpixel(x);
                it.y = to_subpixel(y);
                it.u = vertex.uv.x;
                it.v = vertex.uv.y;
                it.color = vertex.color;
            }
            draw_triangle(*target, *source, corners);
            i += 3;
        }
    }
}

#scope_file

SUBPIXEL :: 256;

Target :: struct {
    pixels: *u32;
    stride: int;
    swap: bool;
    x0, y0, x1, y1: int;    // what may be drawn on
}

Source :: struct {
    pixels: *u32;
    width, height: int;
    nearest: bool;
}

Corner :: struct {
    x, y: s64;              // in 1/256 pixel
    u, v: float64;
    color: u32;
}

stride_of :: (canvas: *Imgui_Canvas) -> int { return ifx canvas.stride then canvas.stride else canvas.width; }

// A vertex far outside, or one that isn't a number, must not overflow the edge functions below. Nothing within 2^20 pixels is changed, and a NaN is -2^20.
// `!(value == value && ...)` is a form that the official compiler gets right for a NaN, and `value >= LIMIT` alone is another: see docs/OFFICIAL_JAI_COMPATIBILITY.md, entry 49.
to_subpixel :: (value: float) -> s64 {
    LIMIT :: 1048576.0;
    if !(value == value && value > -LIMIT) return -1048576 * SUBPIXEL;
    if value >= LIMIT return 1048576 * SUBPIXEL;
    return cast(s64) floor(value * 256.0 + 0.5);
}

channel :: (value: u32, index: int) -> int #expand { return cast(int) ((value >> cast(u32) (index * 8)) & 0xFF); }

swap_red_and_blue :: (value: u32) -> u32 { return (value & 0xFF00_FF00) | ((value & 0xFF) << 16) | ((value >> 16) & 0xFF); }

to_pixel :: (order: Imgui_Pixel_Order, color: Vector4) -> u32 {
    byte :: (x: float) -> u32 { return cast(u32) (clamp(x, 0, 1) * 255 + 0.5); }
    value := byte(color.x) | (byte(color.y) << 8) | (byte(color.z) << 16) | (byte(color.w) << 24);
    return ifx order == .BGRA then swap_red_and_blue(value) else value;
}

source_of :: (texture: Imgui_Texture) -> Source {
    source: Source;
    if texture.managed {
        source.pixels = cast(*u32) texture.managed.Pixels;
        source.width = texture.managed.Width;
        source.height = texture.managed.Height;
    } else {
        picture := cast(*Imgui_Picture) texture.id;
        assert(picture != null, "dear-imgui: an image has no texture. For this renderer, it's from software_texture");
        assert(picture.width > 0 && picture.height > 0 && picture.pixels.count >= picture.width * picture.height, "dear-imgui: a picture of % * % pixels has only %", picture.width, picture.height, picture.pixels.count);
        source.pixels = picture.pixels.data;
        source.width = picture.width;
        source.height = picture.height;
        source.nearest = picture.nearest;
    }
    assert(source.pixels != null, "dear-imgui: a texture of this frame is gone");
    return source;
}

// x / 255, rounded, for 0 <= x <= 255 * 255 * 2.
divide_by_255 :: (x: int) -> int #expand { return (x + 128 + ((x + 128) >> 8)) >> 8; }

// The color between the four nearest texels, whose middles are at 0.5, 1.5 and so on. In steps of 1/256 of a texel, so that a texture drawn at its own size gives its exact pixels.
read_texture :: (source: *Source, u: float64, v: float64) -> u32 {
    if source.nearest {
        x := clamp(cast(int) floor(u * source.width), 0, source.width - 1);
        y := clamp(cast(int) floor(v * source.height), 0, source.height - 1);
        return source.pixels[y * source.width + x];
    }
    fx := cast(int) floor((u * source.width - 0.5) * 256 + 0.5);
    fy := cast(int) floor((v * source.height - 0.5) * 256 + 0.5);
    wx := fx & 255;
    wy := fy & 255;
    x0 := fx >> 8;
    y0 := fy >> 8;
    x1 := clamp(x0 + 1, 0, source.width - 1);
    y1 := clamp(y0 + 1, 0, source.height - 1);
    x0 = clamp(x0, 0, source.width - 1);
    y0 = clamp(y0, 0, source.height - 1);
    a := source.pixels[y0 * source.width + x0];
    if wx == 0 && wy == 0 return a;
    b := source.pixels[y0 * source.width + x1];
    c := source.pixels[y1 * source.width + x0];
    d := source.pixels[y1 * source.width + x1];
    if a == b && a == c && a == d return a;
    result: u32;
    for 0..3 {
        top    := channel(a, it) * (256 - wx) + channel(b, it) * wx;
        bottom := channel(c, it) * (256 - wx) + channel(d, it) * wx;
        result |= (cast(u32) ((top * (256 - wy) + bottom * wy + 32768) >> 16)) << cast(u32) (it * 8);
    }
    return result;
}

// One color times another.
multiply :: (a: u32, b: u32) -> u32 {
    if b == 0xFFFF_FFFF return a;
    if a == 0xFFFF_FFFF return b;
    result: u32;
    for 0..3 result |= (cast(u32) divide_by_255(channel(a, it) * channel(b, it))) << cast(u32) (it * 8);
    return result;
}

// Draws `color` over a pixel.
blend :: (to: *u32, color: u32, swap: bool) {
    alpha := cast(int) (color >> 24);
    if alpha == 0 return;
    source := ifx swap then swap_red_and_blue(color) else color;
    if alpha == 255 { to.* = source; return; }
    old := to.*;
    rest := 255 - alpha;
    result: u32;
    for 0..2 result |= (cast(u32) divide_by_255(channel(source, it) * alpha + channel(old, it) * rest)) << cast(u32) (it * 8);
    result |= (cast(u32) (alpha + divide_by_255(channel(old, 3) * rest))) << 24;
    to.* = result;
}

floor_divide :: (a: s64, b: s64) -> s64 {  // b > 0
    q := a / b;
    if a % b < 0 q -= 1;
    return q;
}

// Draws the pixels whose middle is inside the triangle. A middle that's exactly on an edge counts if it's the left or upper edge, so that two triangles with a common edge draw each pixel once.
draw_triangle :: (target: *Target, source: *Source, corners: [3] Corner) {
    a, b, c := corners[0], corners[1], corners[2];
    area := (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    if area == 0 return;
    if area < 0 {
        b, c = c, b;
        area = -area;
    }

    top    := max(cast(s64) target.y0, floor_divide(min(a.y, min(b.y, c.y)) - SUBPIXEL / 2 + SUBPIXEL - 1, SUBPIXEL));
    bottom := min(cast(s64) target.y1 - 1, floor_divide(max(a.y, max(b.y, c.y)) - SUBPIXEL / 2, SUBPIXEL));
    if bottom < top return;

    // For each edge, a value that's 0 or more on the inside: start + x * dx + y * dy, with x and y in whole pixels, at their middle.
    Edge :: struct { start: s64; dx: s64; dy: s64; }
    edge :: (p: Corner, q: Corner) -> Edge {
        ex := q.x - p.x;
        ey := q.y - p.y;
        e: Edge;
        e.start = ex * (SUBPIXEL / 2 - p.y) - ey * (SUBPIXEL / 2 - p.x);
        e.dx = -ey * SUBPIXEL;
        e.dy = ex * SUBPIXEL;
        // With y down and the corners in this order, an edge that goes up is a left one, and one that goes right is an upper one.
        if !(ey < 0 || (ey == 0 && ex > 0)) e.start -= 1;
        return e;
    }
    edges := Edge.[ edge(a, b), edge(b, c), edge(c, a) ];

    // Between the corners, everything changes evenly.
    same_color := a.color == b.color && a.color == c.color;
    same_place := a.u == b.u && a.u == c.u && a.v == b.v && a.v == c.v;
    fixed_texel: u32;
    if same_place fixed_texel = read_texture(source, a.u, a.v);
    if same_color && same_place {
        fixed_texel = multiply(fixed_texel, a.color);
        if fixed_texel >> 24 == 0 return;
    }

    for y: top..bottom {
        // The first and last pixel of this row that's inside all three edges.
        left  := cast(s64) target.x0;
        right := cast(s64) target.x1 - 1;
        for * edges {
            value := it.start + y * it.dy;
            if it.dx == 0 {
                if value < 0 { right = left - 1; break; }
            } else if it.dx > 0 {
                left = max(left, -floor_divide(value, it.dx));
            } else {
                right = min(right, floor_divide(value, -it.dx));
            }
        }
        if right < left continue;
        row := target.pixels + y * target.stride;

        if same_color && same_place {
            for x: left..right blend(row + x, fixed_texel, target.swap);
            continue;
        }

        // How much of b and c there is at each pixel, from 0 to 1, and the rest is a's.
        py := cast(float64) (y * SUBPIXEL + SUBPIXEL / 2 - a.y);
        for x: left..right {
            px := cast(float64) (x * SUBPIXEL + SUBPIXEL / 2 - a.x);
            of_b := (px * cast(float64) (c.y - a.y) - py * cast(float64) (c.x - a.x)) / cast(float64) area;
            of_c := (py * cast(float64) (b.x - a.x) - px * cast(float64) (b.y - a.y)) / cast(float64) area;
            color := a.color;
            if !same_color {
                color = 0;
                for 0..3 {
                    first := cast(float64) channel(a.color, it);
                    value := first + of_b * (cast(float64) channel(b.color, it) - first) + of_c * (cast(float64) channel(c.color, it) - first);
                    color |= (cast(u32) clamp(cast(int) floor(value + 0.5), 0, 255)) << cast(u32) (it * 8);
                }
            }
            texel := fixed_texel;
            if !same_place texel = read_texture(source, a.u + of_b * (b.u - a.u) + of_c * (c.u - a.u), a.v + of_b * (b.v - a.v) + of_c * (c.v - a.v));
            blend(row + x, multiply(texel, color), target.swap);
        }
    }
}
