// The software renderer against pixels that are known: from geometry, from arithmetic, and from stored pictures that were looked at.
//
// The frames here are partly made by hand, as a renderer gets them: triangles, colors, a texture and a rectangle to stay in. So nothing depends on how Dear ImGui makes its shapes.
#import "Basic";
#import "Math";
#import "File";
#import "Random";
#import "Extensions/Testing";
#import "dear-imgui";
#import "dear-imgui/software";
Noto :: #import "font";

// ---- Triangles by hand --------------------------------------------------------------------------------------------------------------------------------

Hand_Made :: struct {
    vertices: [..] Imgui_Vertex;
    indices: [..] u16;
    commands: [..] C.ImDrawCmd;
    list: C.ImDrawList;
    list_pointer: *C.ImDrawList;
    data: C.ImDrawData;
    picture: Imgui_Picture;
    white: [1] u32;
    size: Vector2;
    scale: Vector2 = .{ 1, 1 };
}

start_frame :: (h: *Hand_Made, width: float, height: float) {
    h.vertices.allocator = temp;
    h.indices.allocator = temp;
    h.commands.allocator = temp;
    h.white[0] = 0xFFFF_FFFF;
    h.picture = .{ h.white, 1, 1, false };
    h.size = .{ width, height };
}

triangle :: (h: *Hand_Made, a: Imgui_Vertex, b: Imgui_Vertex, c: Imgui_Vertex, clip := Vector4.{ 0, 0, 10000, 10000 }, picture: *Imgui_Picture = null) {
    first := h.vertices.count;
    array_add(*h.vertices, a, b, c);
    command: C.ImDrawCmd;
    command.ClipRect = clip;
    command.TexRef._TexID = cast(u64) ifx picture then picture else *h.picture;
    command.IdxOffset = cast(u32) h.indices.count;
    command.ElemCount = 3;
    for 0..2 array_add(*h.indices, cast(u16) (first + it));
    array_add(*h.commands, command);
}

at :: (x: float, y: float, color: u32 = 0xFFFF_FFFF, u: float = 0, v: float = 0) -> Imgui_Vertex { return .{ .{ x, y }, .{ u, v }, color }; }

render :: (h: *Hand_Made, canvas: *Imgui_Canvas) {
    h.list.VtxBuffer = .{ cast(s32) h.vertices.count, cast(s32) h.vertices.count, cast(*C.ImDrawVert) h.vertices.data };
    h.list.IdxBuffer = .{ cast(s32) h.indices.count, cast(s32) h.indices.count, h.indices.data };
    h.list.CmdBuffer = .{ cast(s32) h.commands.count, cast(s32) h.commands.count, h.commands.data };
    h.list_pointer = *h.list;
    h.data.Valid = true;
    h.data.CmdLists = .{ 1, 1, *h.list_pointer };
    frame: Imgui_Frame;
    frame.size = h.size;
    frame.pixel_scale = h.scale;
    frame.raw = *h.data;
    draw_frame(canvas, frame);
}

expect_picture :: (canvas: Imgui_Canvas, want: string, loc := #caller_location) {
    // `#` for a pixel that isn't 0, and `.` for one that is.
    builder: String_Builder;
    builder.allocator = temp;
    for y: 0..canvas.height - 1 {
        for x: 0..canvas.width - 1 append(*builder, ifx canvas.pixels[y * canvas.width + x] then "#" else ".");
        append(*builder, "\n");
    }
    got := builder_to_string(*builder);
    defer free(got);
    expect_equal(got, want, loc = loc);
}

// A pixel belongs to a triangle if its middle is inside, and on an edge if that's a left or an upper one.
triangles_cover_the_pixels_whose_middle_is_inside :: (t: *Test) {
    canvas := make_canvas(8, 6);
    defer free_canvas(*canvas);
    h: Hand_Made;
    start_frame(*h, 8, 6);
    triangle(*h, at(1, 1), at(6, 1), at(1, 6));
    render(*h, *canvas);
    // The slanted edge goes through the middles of the pixels with x + y = 6: (5.5, 1.5) and so on. It's a lower right one, so they aren't covered.
    expect_picture(canvas, #string END
........
.####...
.###....
.##.....
.#......
........
END);

    // The same the other way round, with the opposite order of corners. Together they fill the square.
    other := make_canvas(8, 6);
    defer free_canvas(*other);
    h2: Hand_Made;
    start_frame(*h2, 8, 6);
    triangle(*h2, at(6, 6), at(6, 1), at(1, 6));
    render(*h2, *other);
    expect_picture(other, #string END
........
.....#..
....##..
...###..
..####..
.#####..
END);

    // An upper edge at 1.5 covers the row whose middle is there, and a lower one doesn't.
    third := make_canvas(5, 5);
    defer free_canvas(*third);
    h3: Hand_Made;
    start_frame(*h3, 5, 5);
    triangle(*h3, at(0.5, 1.5), at(3.5, 1.5), at(3.5, 3.5));
    triangle(*h3, at(0.5, 1.5), at(3.5, 3.5), at(0.5, 3.5));
    render(*h3, *third);
    expect_picture(third, #string END
.....
###..
###..
.....
.....
END);
} @test

// Half transparent triangles that share edges draw each pixel exactly once, whatever the shape: a fan around a point, 2,000 times at random.
shared_edges_are_drawn_once :: (t: *Test) {
    random_seed(1234);
    canvas := make_canvas(40, 40);
    defer free_canvas(*canvas);
    for 1..2000 {
        clear_canvas(*canvas, .{ 0, 0, 0, 1 });
        h: Hand_Made;
        start_frame(*h, 40, 40);
        corners := Vector2.[ .{ -5, -5 }, .{ 45, -5 }, .{ 45, 45 }, .{ -5, 45 } ];
        center := Vector2.{ random_get_within_range(1, 39), random_get_within_range(1, 39) };
        for 0..3 {
            a := corners[it];
            b := corners[(it + 1) % 4];
            half := a + (b - a) * random_get_within_range(0.1, 0.9);
            triangle(*h, at(center.x, center.y, 0x80FF_FFFF), at(a.x, a.y, 0x80FF_FFFF), at(half.x, half.y, 0x80FF_FFFF));
            triangle(*h, at(half.x, half.y, 0x80FF_FFFF), at(center.x, center.y, 0x80FF_FFFF), at(b.x, b.y, 0x80FF_FFFF));
        }
        render(*h, *canvas);
        wrong := 0;
        for canvas.pixels if it != 0xFF80_8080 wrong += 1;
        if wrong {
            expect_equal(wrong, 0, tprint("with the center at %", center));
            return;
        }
        reset_temporary_storage();
    }
} @test

// new = source * alpha + old * (1 - alpha), rounded, against the same in plain arithmetic, for every alpha and many values.
alpha_blends_exactly :: (t: *Test) {
    wrong := 0;
    for alpha: 0..255 for step: 0..15 {
        source := (step * 17 * 7) % 256;
        old := (step * 17 * 3 + alpha) % 256;
        canvas := make_canvas(1, 1);
        defer free_canvas(*canvas);
        canvas.pixels[0] = cast(u32) (0xFF00_0000 | old | (old << 8) | (old << 16));
        h: Hand_Made;
        start_frame(*h, 1, 1);
        color := cast(u32) ((alpha << 24) | source | (source << 8) | (source << 16));
        triangle(*h, at(-5, -5, color), at(5, -5, color), at(-5, 9, color));
        render(*h, *canvas);
        want := (source * alpha + old * (255 - alpha) + 127) / 255;
        if canvas.pixels[0] != cast(u32) (0xFF00_0000 | want | (want << 8) | (want << 16)) wrong += 1;
    }
    expect_equal(wrong, 0);
} @test

// On nothing, the alpha is kept and the color comes out multiplied by it. Two halves make three quarters.
alpha_adds_up_on_a_transparent_canvas :: (t: *Test) {
    canvas := make_canvas(1, 1);
    defer free_canvas(*canvas);
    h: Hand_Made;
    start_frame(*h, 1, 1);
    RED :: 0x8000_00FF;
    triangle(*h, at(-5, -5, RED), at(5, -5, RED), at(-5, 9, RED));
    render(*h, *canvas);
    expect_equal(canvas.pixels[0], cast(u32) 0x8000_0080);
    triangle(*h, at(-5, -5, RED), at(5, -5, RED), at(-5, 9, RED));
    canvas.pixels[0] = 0;
    render(*h, *canvas);
    expect_equal(canvas.pixels[0], cast(u32) 0xC000_00C0);
} @test

colors_change_evenly_between_the_corners :: (t: *Test) {
    canvas := make_canvas(255, 1);
    defer free_canvas(*canvas);
    h: Hand_Made;
    start_frame(*h, 255, 1);
    // From black at 0 to white at 255, so the pixel x has the value x + 0.5, rounded up, and the alpha stays.
    triangle(*h, at(0, -10, 0xFF00_0000), at(255, -10, 0xFFFF_FFFF), at(0, 1000, 0xFF00_0000));
    render(*h, *canvas);
    wrong := 0;
    for canvas.pixels {
        if it_index > 250 break;       // beyond the slanted edge
        want := cast(u32) (it_index + 1);
        if it != (0xFF00_0000 | want | (want << 8) | (want << 16)) wrong += 1;
    }
    expect_equal(wrong, 0);
} @test

// ---- Clipping -----------------------------------------------------------------------------------------------------------------------------------------

full_square :: (h: *Hand_Made, clip: Vector4, color: u32 = 0xFFFF_FFFF) {
    triangle(h, at(-100, -100, color), at(100, -100, color), at(100, 100, color), clip);
    triangle(h, at(-100, -100, color), at(100, 100, color), at(-100, 100, color), clip);
}

nothing_is_drawn_outside_the_rectangle :: (t: *Test) {
    canvas := make_canvas(7, 5);
    defer free_canvas(*canvas);
    h: Hand_Made;
    start_frame(*h, 7, 5);
    full_square(*h, .{ 2, 1, 5, 3 });
    render(*h, *canvas);
    expect_picture(canvas, #string END
.......
..###..
..###..
.......
.......
END);
} @test

// A frame larger than the canvas, rectangles that are negative, empty or far away, and a canvas that's part of a larger one: the bytes around it stay as they are.
nothing_is_drawn_outside_the_canvas :: (t: *Test) {
    GUARD :: 0x1234_5678;
    memory: [12 * 9] u32;
    for * memory it.* = GUARD;
    canvas: Imgui_Canvas;
    canvas.pixels.data = memory.data + 2 * 12 + 3;
    canvas.pixels.count = 4 * 12 + 6;
    canvas.width = 6;
    canvas.height = 5;
    canvas.stride = 12;
    h: Hand_Made;
    start_frame(*h, 1000, 1000);
    for Vector4.[ .{ -50, -50, 900, 900 }, .{ 3, 3, 3, 9 }, .{ 5, 5, 2, 2 }, .{ 600, 600, 700, 700 }, .{ -20, -20, -10, -10 } ] full_square(*h, it);
    render(*h, *canvas);
    inside, outside := 0, 0;
    for memory {
        x := it_index % 12 - 3;
        y := it_index / 12 - 2;
        if x >= 0 && x < 6 && y >= 0 && y < 5 { if it == 0xFFFF_FFFF inside += 1; }
        else if it != GUARD outside += 1;
    }
    expect_equal(inside, 30);
    expect_equal(outside, 0);
} @test

// Corners that are very far away, or not numbers, must neither crash nor draw outside. A triangle of them may look like anything.
strange_corners_are_harmless :: (t: *Test) {
    strange := float.[ 0, 5, -1.0e30, 1.0e30, FLOAT32_MAX, -FLOAT32_MAX, FLOAT32_INFINITY, -FLOAT32_INFINITY, FLOAT32_NAN, 1.0e-30 ];
    canvas := make_canvas(8, 8);
    defer free_canvas(*canvas);
    for a: strange for b: strange for c: strange {
        h: Hand_Made;
        start_frame(*h, 8, 8);
        triangle(*h, at(a, b, u = c), at(b, c), at(c, a, v = b));
        render(*h, *canvas);
        reset_temporary_storage();
    }
    // A very large triangle that covers everything still does.
    clear_canvas(*canvas, .{});
    h: Hand_Made;
    start_frame(*h, 8, 8);
    triangle(*h, at(-500_000, -500_000), at(1_000_000, -500_000), at(-500_000, 1_000_000));
    render(*h, *canvas);
    for canvas.pixels expect_equal(it, cast(u32) 0xFFFF_FFFF);

    // Also one whose corners are out of any range.
    for far: float.[ 1.0e30, FLOAT32_MAX, FLOAT32_INFINITY ] {
        clear_canvas(*canvas, .{});
        beyond: Hand_Made;
        start_frame(*beyond, 8, 8);
        triangle(*beyond, at(-10, -10), at(far, -10), at(-10, far));
        render(*beyond, *canvas);
        for canvas.pixels expect_equal(it, cast(u32) 0xFFFF_FFFF);
    }
} @test

// A coordinate that isn't a number counts as 2^20 pixels up or to the left. These thin triangles reach from there to the canvas, and draw two of its rows or columns:
// with the NaN at 0 or at any other place, they'd draw less or other pixels.
a_coordinate_that_is_not_a_number_is_far_up_and_left :: (t: *Test) {
    FAR :: -1048576.0;
    draw :: (canvas: *Imgui_Canvas, a: Vector2, b: Vector2, c: Vector2) -> [] u32 {
        clear_canvas(canvas, .{});
        h: Hand_Made;
        start_frame(*h, 8, 8);
        triangle(*h, at(a.x, a.y), at(b.x, b.y), at(c.x, c.y));
        render(*h, canvas);
        return array_copy(canvas.pixels,, temp);
    }
    canvas := make_canvas(8, 8);
    defer free_canvas(*canvas);
    for sideways: bool.[false, true] {
        flip :: (v: Vector2) -> Vector2 #expand { return ifx sideways then Vector2.{ v.y, v.x } else v; }
        b, c := flip(.{ 16, 3 }), flip(.{ 16, 5 });
        with_nan := draw(*canvas, flip(.{ FLOAT32_NAN, 4 }), b, c);
        far := draw(*canvas, flip(.{ FAR, 4 }), b, c);
        drawn := 0;
        for far if it == 0xFFFF_FFFF drawn += 1;
        expect_equal(drawn, 16, ifx sideways then "columns" else "rows");
        expect_equal(with_nan, far, ifx sideways then "a NaN in y" else "a NaN in x");
    }
} @test

// ---- Textures -----------------------------------------------------------------------------------------------------------------------------------------

draw_picture :: (canvas: *Imgui_Canvas, picture: *Imgui_Picture, x: float, y: float, w: float, h_: float, tint: u32 = 0xFFFF_FFFF) {
    h: Hand_Made;
    start_frame(*h, cast(float) canvas.width, cast(float) canvas.height);
    a := at(x, y, tint, 0, 0);
    b := at(x + w, y, tint, 1, 0);
    c := at(x + w, y + h_, tint, 1, 1);
    d := at(x, y + h_, tint, 0, 1);
    triangle(*h, a, b, c, picture = picture);
    triangle(*h, a, c, d, picture = picture);
    render(*h, canvas);
}

// At its own size, on whole pixels, a picture comes out as it is, in both orders of bytes.
pictures_at_their_own_size_are_exact :: (t: *Test) {
    random_seed(99);
    pixels: [37 * 23] u32;
    for * pixels it.* = 0xFF00_0000 | (cast(u32) random_get() & 0xFF_FFFF);
    picture := Imgui_Picture.{ pixels, 37, 23, false };
    for order: Imgui_Pixel_Order.[ .RGBA, .BGRA ] {
        canvas := make_canvas(50, 40, order);
        defer free_canvas(*canvas);
        draw_picture(*canvas, *picture, 5, 7, 37, 23);
        wrong := 0;
        for y: 0..22 for x: 0..36 {
            want := pixels[y * 37 + x];
            if order == .BGRA want = (want & 0xFF00_FF00) | ((want & 0xFF) << 16) | ((want >> 16) & 0xFF);
            if canvas.pixels[(y + 7) * 50 + x + 5] != want wrong += 1;
        }
        expect_equal(wrong, 0);
        expect_equal(canvas.pixels[0], cast(u32) 0);
    }
} @test

// Twice as large, each pixel is a mixture of the four nearest: 3/4 and 1/4 in each direction, and at the edge the edge's own.
larger_pictures_are_mixed_or_not :: (t: *Test) {
    pixels := u32.[ 0xFF00_0000, 0xFFFF_FFFF ];
    picture := Imgui_Picture.{ pixels, 2, 1, false };
    canvas := make_canvas(4, 1);
    defer free_canvas(*canvas);
    draw_picture(*canvas, *picture, 0, 0, 4, 1);
    expect_equal(canvas.pixels[0], cast(u32) 0xFF00_0000);
    expect_equal(canvas.pixels[1], cast(u32) 0xFF40_4040);     // 255 / 4 = 63.75
    expect_equal(canvas.pixels[2], cast(u32) 0xFFBF_BFBF);     // 255 * 3 / 4 = 191.25
    expect_equal(canvas.pixels[3], cast(u32) 0xFFFF_FFFF);
    picture.nearest = true;
    draw_picture(*canvas, *picture, 0, 0, 4, 1);
    expect_equal(canvas.pixels[1], cast(u32) 0xFF00_0000);
    expect_equal(canvas.pixels[2], cast(u32) 0xFFFF_FFFF);
} @test

pictures_are_tinted :: (t: *Test) {
    pixels := u32.[ 0xFF80_FF40 ];
    picture := Imgui_Picture.{ pixels, 1, 1, false };
    canvas := make_canvas(1, 1);
    defer free_canvas(*canvas);
    draw_picture(*canvas, *picture, 0, 0, 1, 1, tint = 0xFFFF_8000);
    expect_equal(canvas.pixels[0], cast(u32) 0xFF80_8000);      // 255 * 128 / 255 = 128, 64 * 0 = 0
} @test

// ---- With Dear ImGui ----------------------------------------------------------------------------------------------------------------------------------

// Dear ImGui draws a letter into its texture when it's first used, and takes a new texture when there's no room. A text that comes late must look as it does in an interface that had it from the start, and so must
// the text that was there before.
letters_that_come_later_look_the_same :: (t: *Test) {
    show :: (ui: *Imgui, canvas: *Imgui_Canvas, late: bool, size: float) {
        begin_frame(ui, 300, 120);
        set_next_window_position(.{});
        set_next_window_size(.{ 300, 120 });
        window("Letters", #code {
            text("Here from the start");
            if late { with_font(.{}, size, #code { text("ÄÖ ΩЖ zqx 0123"); }); }
        }, flags = .NO_DECORATION);
        clear_canvas(canvas, .{ 0, 0, 0, 1 });
        draw_frame(canvas, end_frame(ui));
    }
    old_ui := create_imgui();
    defer close(*old_ui);
    add_font(*old_ui, Noto.FONT_NOTO_SANS_DATA);
    old := make_canvas(300, 120);
    defer free_canvas(*old);
    for 1..3 show(*old_ui, *old, false, 0);
    textures_before := first_texture(*old_ui);

    // Other sizes fill the texture, until it's replaced by a larger one.
    for 10..60 show(*old_ui, *old, true, cast(float) it);
    expect(first_texture(*old_ui) != textures_before, "the texture was never replaced, so this tests too little");
    for 1..3 show(*old_ui, *old, true, 31);

    new_ui := create_imgui();
    defer close(*new_ui);
    add_font(*new_ui, Noto.FONT_NOTO_SANS_DATA);
    new := make_canvas(300, 120);
    defer free_canvas(*new);
    for 1..3 show(*new_ui, *new, true, 31);

    different := 0;
    for old.pixels if it != new.pixels[it_index] different += 1;
    expect_equal(different, 0);
    white := 0;
    for old.pixels if (it & 0xFF) > 200 white += 1;
    assert_that(white, greater_than(500));
    // The ones that were replaced are gone.
    assert_that(cast(int) old_ui.state.io.Fonts.TexList.Size, at_most(2));
} @test

first_texture :: (ui: *Imgui) -> *void { return ui.state.io.Fonts.TexData; }

// Drawing says that the textures are up to date, unless another renderer does that.
textures_are_acknowledged_by_their_owner :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    canvas := make_canvas(100, 100);
    defer free_canvas(*canvas);
    begin_frame(*ui, 100, 100);
    draw_text(foreground_draw_list(), .{ 5, 5 }, .{ 1, 1, 1, 1 }, "text");
    frame := end_frame(*ui);
    requests := texture_requests(frame);
    expect(requests.count == 1 && requests[0].kind == .CREATE);
    draw_frame(*canvas, frame, owns_textures = false);
    expect_equal(texture_requests(frame).count, 1);
    white := 0;
    for canvas.pixels if it == 0xFFFF_FFFF white += 1;
    assert_that(white, greater_than(10));               // it draws all the same
    draw_frame(*canvas, frame);
    expect_equal(texture_requests(frame).count, 0);
} @test

// Where a unit is two pixels, shapes are twice as large, and letters have twice the detail.
two_pixels_to_a_unit :: (t: *Test) {
    ui := create_imgui();
    defer close(*ui);
    canvas := make_canvas(200, 200);
    defer free_canvas(*canvas);
    for 1..2 {
        begin_frame(*ui, 100, 100, pixel_scale = 2);
        list := background_draw_list();
        draw_rect_filled(list, .{ 10, 20 }, .{ 30, 25 }, .{ 1, 0, 0, 1 });
        clear_canvas(*canvas, .{ 0, 0, 0, 1 });
        draw_frame(*canvas, end_frame(*ui));
    }
    for y: 0..199 for x: 0..199 {
        inside := x >= 20 && x < 60 && y >= 40 && y < 50;
        want: u32 = ifx inside then cast(u32) 0xFF00_00FF else cast(u32) 0xFF00_0000;
        if canvas.pixels[y * 200 + x] != want { expect_equal(canvas.pixels[y * 200 + x], want, tprint("at % %", x, y)); return; }
    }
} @test

// ---- Stored pictures ----------------------------------------------------------------------------------------------------------------------------------

Wave_Shape :: enum { SINE; SAW; }

// An interface with most kinds of widgets, against tests/golden/widgets.ppm, which a person has looked at. To write it anew after a change that's meant: IMGUI_WRITE_PICTURES=1 jacket test looks_as_stored
interface_looks_as_stored :: (t: *Test) {
    WIDTH :: 420;
    HEIGHT :: 300;
    ui := create_imgui();
    defer close(*ui);
    add_font(*ui, Noto.FONT_NOTO_SANS_DATA, 15);
    canvas := make_canvas(WIDTH, HEIGHT);
    defer free_canvas(*canvas);
    value: float = 0.3;
    vector := Vector3.{ 1, 2, 3 };
    on := true;
    shape := Wave_Shape.SAW;
    color := Vector3.{ 0.9, 0.4, 0.1 };
    name := copy_string("Grüße, Κόσμε");
    defer free(name);
    curve: [30] float;
    for * curve it.* = cast(float) ((it_index * it_index) % 13);
    picture_pixels: [16] u32;
    for * picture_pixels it.* = ifx (it_index + it_index / 4) % 2 then cast(u32) 0xFF00_C0FF else cast(u32) 0xFF40_4040;
    picture := Imgui_Picture.{ picture_pixels, 4, 4, true };
    for 1..3 {
        begin_frame(*ui, WIDTH, HEIGHT);
        set_next_window_position(.{ 10, 10 });
        set_next_window_size(.{ 280, 280 });
        window("Widgets", #code {
            text("Text in Noto Sans");
            checkbox("On", *on); same_line(); button("Button"); same_line(); radio_button("Round", true);
            slider("Slider", *value, 0, 1, "% dB", decimals = 1);
            drag("Vector", *vector, decimals = 0);
            combo("Shape", *shape);
            input_text("Name", *name);
            color_edit("Color", *color);
            progress_bar(value);
            plot_bars("Bars", curve, 0, 13, .{ 0, 30 });
        });
        set_next_window_position(.{ 300, 40 });
        set_next_window_size(.{ 110, 0 });
        window("Half", #code {
            image(software_texture(*picture), .{ 48, 48 });
            tree_node("Tree", #code { bullet_text("Leaf"); }, .DEFAULT_OPEN);
        });
        list := foreground_draw_list();
        draw_circle_filled(list, .{ 290, 240 }, 40, .{ 0.2, 0.8, 0.4, 0.5 });
        draw_bezier(list, .{ 250, 180 }, .{ 300, 120 }, .{ 320, 300 }, .{ 400, 190 }, .{ 1, 1, 0, 1 }, 3);
        clear_canvas(*canvas, .{ 0.15, 0.2, 0.3, 1 });
        draw_frame(*canvas, end_frame(*ui));
    }
    compare_with_stored(canvas, "widgets.ppm");
} @test

compare_with_stored :: (canvas: Imgui_Canvas, name: string) {
    builder: String_Builder;
    print_to_builder(*builder, "P6\n% %\n255\n", canvas.width, canvas.height);
    for canvas.pixels { append(*builder, cast,trunc(u8) it); append(*builder, cast,trunc(u8) (it >> 8)); append(*builder, cast,trunc(u8) (it >> 16)); }
    got := builder_to_string(*builder);
    defer free(got);
    path := tprint("%golden/%", #filepath, name);
    if environment_variable("IMGUI_WRITE_PICTURES") {
        assert(write_entire_file(path, got));
        return;
    }
    want, ok := read_entire_file(path);
    defer free(want);
    expect(ok && want.count == got.count, tprint("% can't be compared", path));
    if !ok || want.count != got.count return;
    worst, different := 0, 0;
    for 0..got.count - 1 {
        difference := abs((cast(int) got[it]) - (cast(int) want[it]));
        worst = max(worst, difference);
        if difference different += 1;
    }
    // Exactly the same where it was made. Other C libraries' sines can move a circle's corner by less than a millionth, which can change the last bit of a few pixels.
    #if OS == .LINUX && CPU == .X64 expect_equal(different, 0, tprint("bytes of %, by % at most", name, worst));
    else {
        expect(worst <= 8 && different < 200, tprint("% bytes of % are different, by % at most", different, name, worst));
    }
    if different write_entire_file(tprint("%.actual", path), got);
}

#import "Extensions/Environment";
