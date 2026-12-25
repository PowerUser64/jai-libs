// Images (gui/image.jai, gui/png.jai, gui/inflate.jai): the PNG reader against files whose pixels are known, broken
// files, and drawing against values worked out by hand and golden images.
//
// tests/images/*.png come from tests/images/make_pngs.py, which writes them with its own PNG writer (every colour type
// and bit depth, Adam7, tRNS, each filter, split IDAT, zlib levels 0, 1 and 9) and, beside each, a .argb of the
// pixels it must give, worked out from its source pixels; Pillow read every file back to those pixels when they were
// made.

images_folder :: () -> string { return tprint("%images", #filepath); }

read_test_file :: (name: string) -> [] u8 {
    bytes, ok := read_entire_file(tprint("%/%", images_folder(), name), log_errors = false,, temp);
    expect(ok, tprint("can't read %", name));
    return cast([] u8) bytes;
}

every_colour_type_and_depth_reads_to_its_pixels :: (t: *Test) {
    list := read_test_file("cases.txt");
    names := split(cast(string) list, "\n",, temp);
    count := 0;
    for name: names {
        if !name continue;
        png := read_test_file(tprint("%.png", name));
        want := read_test_file(tprint("%.argb", name));
        image, error := load_image(png);
        defer free_image(*image);
        expect_equal(error, "", name);
        if error continue;
        w := cast(int) (cast(*u32) want.data).*;
        h := cast(int) (cast(*u32) (want.data + 4)).*;
        expect(image.width == w && image.height == h, tprint("% is % x %, want % x %", name, image.width, image.height, w, h));
        if image.width != w || image.height != h continue;
        pixels := cast(*u32) (want.data + 8);
        differ := 0;
        first := -1;
        for image.pixels if it != pixels[it_index] { differ += 1; if first < 0 first = it_index; }
        if differ expect(false, tprint("% differs in % pixels, the first at % (0x%, want 0x%)", name, differ, first, formatInt(image.pixels[first], base = 16), formatInt(pixels[first], base = 16)));
        count += 1;
    }
    // Every colour type with each of its bit depths, plain and interlaced: 5 + 2 + 4 + 2 + 2 = 15, twice.
    expect_equal(count, 30);
} @test

// 240 x 160 RGBA from the formula in make_pngs.py: R = 7x, G = 3y, B = 5 (x xor y), each mod 256, and A = 255 except
// in every third 16-pixel square (counting x / 16 + y / 16), where it's (x + y) mod 256.
a_large_image_reads_to_its_formula :: (t: *Test) {
    image, error := load_image(read_test_file("large_rgba.png"));
    defer free_image(*image);
    expect_equal(error, "");
    expect(image.width == 240 && image.height == 160);
    if error || image.width != 240 || image.height != 160 return;
    differ := 0;
    for y: 0..159 for x: 0..239 {
        a := ifx (x / 16 + y / 16) % 3 then 255 else (x + y) & 0xFF;
        r, g, b := (x * 7) & 0xFF, (y * 3) & 0xFF, ((x ^ y) * 5) & 0xFF;
        m :: (c: int, a: int) -> u32 { return cast(u32) ((c * a + 127) / 255); }
        want := ((cast(u32) a) << 24) | (m(r, a) << 16) | (m(g, a) << 8) | m(b, a);
        if image.pixels[y * 240 + x] != want differ += 1;
    }
    expect_equal(differ, 0);
} @test

// A QOI file with alpha, made here op by op (QOI_OP_RGBA, QOI_OP_RGB, QOI_OP_RUN, QOI_OP_INDEX), to the pixels the
// QOI specification gives them.
qoi_keeps_alpha :: (t: *Test) {
    b: [..] u8;
    b.allocator = temp;
    for "qoif" array_add(*b, it);
    array_add(*b, 0, 0, 0, 5, 0, 0, 0, 1, 4, 0);          // 5 x 1, RGBA, sRGB
    array_add(*b, 0xFF, 200, 100, 50, 128);               // (200, 100, 50) at alpha 128
    array_add(*b, 0xFE, 10, 20, 30);                      // (10, 20, 30), alpha still 128
    array_add(*b, 0xC0 | 1);                              // two more of it
    array_add(*b, cast(u8) ((200 * 3 + 100 * 5 + 50 * 7 + 128 * 11) % 64));   // the first again, from the index
    array_add(*b, 0, 0, 0, 0, 0, 0, 0, 1);
    image, error := load_image(b);
    defer free_image(*image);
    expect_equal(error, "");
    if error || image.pixels.count != 5 return;
    // Premultiplied: round(200 * 128 / 255) = 100, round(100 * 128 / 255) = 50, round(50 * 128 / 255) = 25; 10, 20, 30 give 5, 10, 15.
    expect_equal(image.pixels[0], 0x80643219);
    expect_equal(image.pixels[1], 0x80050A0F);
    expect_equal(image.pixels[3], 0x80050A0F);
    expect_equal(image.pixels[4], 0x80643219);
} @test

// Broken files: each cut short at every length, every byte of one changed (then with its chunk's CRC made right
// again, so the change reaches the inflater and the filters), and headers that ask for too much. Each gives an error
// or an image of the size its header says, and never reads outside the file (the bounds checks would stop the test).
broken_files_give_errors :: (t: *Test) {
    for name: string.["c6_d8_plain.png", "c3_d4_adam7.png", "c2_d16_adam7.png"] {
        png := read_test_file(name);
        for n: 0..png.count - 1 {
            image, error := load_image(array_view(png, 0, n));
            expect(error != "", tprint("% cut to % bytes read as an image", name, n));
            free_image(*image);
        }
        copy := array_copy(png,, temp);
        for i: 8..png.count - 1 {
            for flip: u8.[0x01, 0x80, 0xFF] {
                copy[i] = png[i] ^ flip;
                fix_crc(copy, i);
                image, error := load_image(copy);
                if !error expect(image.pixels.count == image.width * image.height && image.width > 0, name);
                free_image(*image);
                copy[i] = png[i];
                fix_crc(copy, i);
            }
        }
    }
    // A changed byte in a chunk that doesn't matter to the pixels (tEXt, its bytes from 57 in every file of make_pngs.py that has
    // it), with the CRC left as it was: the CRC is checked.
    {
        png := read_test_file("c6_d8_plain.png");
        copy := array_copy(png,, temp);
        expect(cast(string) array_view(copy, 53, 4) == "tEXt", "the test file has no tEXt where it's expected");
        copy[62] ^= 1;
        _, error := load_image(copy);
        expect(contains(error, "CRC"), error);
    }
    // 1 x 1 grey 0x80: one stored block of the filter byte 0 and 0x80, whose Adler-32 is a = 1 + 0 + 128 = 129,
    // b = 1 + 129 = 130, so 0x00820081. With any other, the stream is refused.
    {
        good := u8.[0x78, 0x01, 0x01, 0x02, 0x00, 0xFD, 0xFF, 0x00, 0x80, 0x00, 0x82, 0x00, 0x81];
        image, error := load_image(png_with(1, 1, 8, 0, good));
        expect(error == "" && image.pixels.count == 1 && image.pixels[0] == 0xFF808080, tprint("% %", error, image.pixels));
        free_image(*image);
        bad := good;
        bad[12] = 0x82;
        _, error = load_image(png_with(1, 1, 8, 0, bad));
        expect(contains(error, "check doesn't match"), error);
    }
    // RGB with a tRNS key of (10, 20, 30): (10, 20, 31) differs from it in blue only, and stays opaque. 2 x 1, stored.
    {
        raw := u8.[0, 10, 20, 30, 10, 20, 31];
        z: [..] u8;
        z.allocator = temp;
        array_add(*z, 0x78, 0x01, 0x01, 7, 0, 0xF8, 0xFF);
        array_add(*z, ..raw);
        a := adler_of(raw);
        for 0..3 array_add(*z, cast(u8) ((a >> (24 - 8 * it)) & 0xFF));
        image, error := load_image(png_with(2, 1, 8, 2, z, trns = u8.[0, 10, 0, 20, 0, 30]));
        expect(error == "" && image.pixels.count == 2 && image.pixels[0] == 0 && image.pixels[1] == 0xFF0A141F, tprint("% %", error, image.pixels));
        free_image(*image);
    }
    // A header of 100000 x 100000 is refused before anything is read or allocated for it.
    _, error := load_image(png_with(100000, 100000, 8, 6, .[0x78, 0x01, 0x01, 0x00, 0x00, 0xFF, 0xFF, 0, 0, 0, 1]));
    expect(contains(error, "larger than this library reads"), error);
    // 64 x 64 RGBA is 16448 bytes filtered. A stream of 20000 zeros (stored) is more than the image and is refused as it
    // inflates, not after.
    big: [..] u8;
    big.allocator = temp;
    array_add(*big, 0x78, 0x01);
    for block: 0..1 {
        n := 10000;
        array_add(*big, cast(u8) (ifx block == 1 then 1 else 0), cast(u8) (n & 0xFF), cast(u8) (n >> 8), cast(u8) (~n & 0xFF), cast(u8) ((~n >> 8) & 0xFF));
        for 1..n array_add(*big, 0);
    }
    array_add(*big, 0, 0, 0, 0);
    _, error = load_image(png_with(64, 64, 8, 6, big));
    expect(contains(error, "larger than the image"), error);
    // Too little data for the image.
    _, error = load_image(png_with(64, 64, 8, 6, .[0x78, 0x01, 0x01, 0x01, 0x00, 0xFE, 0xFF, 0, 0, 1, 0, 1]));
    expect(error != "", "a one-byte image read as 64 x 64");
    // A QOI header of 2^32 - 1 by 2^32 - 1, whose product overflows 64 bits to a negative number.
    {
        q: [..] u8;
        q.allocator = temp;
        for "qoif" array_add(*q, it);
        array_add(*q, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 4, 0);
        for 1..30 array_add(*q, 0);
        _, error = load_image(q);
        expect(contains(error, "strange size"), error);
    }
    // Not a PNG or QOI at all.
    _, error = load_image(cast([] u8) "GIF89a and so on");
    expect(error != "");
} @test

// The chunk holding byte `i` of a PNG gets a right CRC.
fix_crc :: (png: [] u8, i: int) {
    at := 8;
    while at + 12 <= png.count {
        len := cast(int) (((cast(u32) png[at]) << 24) | ((cast(u32) png[at + 1]) << 16) | ((cast(u32) png[at + 2]) << 8) | png[at + 3]);
        if len < 0 || at + 12 + len > png.count return;
        if i < at + 12 + len {
            crc := test_crc32(array_view(png, at + 4, len + 4));
            for 0..3 png[at + 8 + len + it] = cast(u8) ((crc >> (24 - 8 * it)) & 0xFF);
            return;
        }
        at += 12 + len;
    }
}

test_crc32 :: (data: [] u8) -> u32 {
    c: u32 = 0xFFFFFFFF;
    for data {
        c ^= it;
        for 0..7 c = ifx c & 1 then (c >> 1) ^ 0xEDB88320 else c >> 1;
    }
    return c ^ 0xFFFFFFFF;
}

adler_of :: (data: [] u8) -> u32 {
    a, b: u32 = 1, 0;
    for data { a = (a + it) % 65521; b = (b + a) % 65521; }
    return (b << 16) | a;
}

// A PNG of one IHDR, a tRNS if there's one, and one IDAT holding `z`.
png_with :: (w: int, h: int, depth: u8, colour: u8, z: [] u8, trns: [] u8 = .[]) -> [] u8 {
    out: [..] u8;
    out.allocator = temp;
    put32 :: (v: u32) #expand { for 0..3 array_add(*out, cast(u8) ((v >> (24 - 8 * it)) & 0xFF)); }
    chunk :: (type: string, data: [] u8) #expand {
        put32(cast(u32) data.count);
        start := out.count;
        for type array_add(*out, it);
        array_add(*out, ..data);
        put32(test_crc32(array_view(out, start, out.count - start)));
    }
    array_add(*out, 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A);
    ihdr: [13] u8;
    for 0..3 { ihdr[it] = cast(u8) ((w >> (24 - 8 * it)) & 0xFF); ihdr[4 + it] = cast(u8) ((h >> (24 - 8 * it)) & 0xFF); }
    ihdr[8] = depth;
    ihdr[9] = colour;
    chunk("IHDR", ihdr);
    if trns.count chunk("tRNS", trns);
    chunk("IDAT", z);
    chunk("IEND", .[]);
    return out;
}

// --- Drawing

// A 2 x 1 image, black then white, both opaque, drawn 4 pixels wide: the canvas pixels' centres fall at 0.25, 0.75,
// 1.25 and 1.75 image pixels, which BILINEAR reads at -0.25 (clamped to 0), 0.25, 0.75 and 1.25 (clamped to 1) past
// the first pixel's centre: 0, 64/256 and 192/256 of the way, and white. 255 * 64 / 256 = 63.75 rounds to 64, and
// 255 * 192 / 256 = 191.25 to 191. NEAREST gives black, black, white, white.
scaling_takes_the_pixels_it_should :: (t: *Test) {
    pixels := u32.[0xFF000000, 0xFFFFFFFF];
    image: Image;
    image.width, image.height = 2, 1;
    image.pixels = pixels;
    c := make_canvas(4, 1);
    defer free_canvas(*c);
    draw_image(*c, *image, 0, 0, 2, 1, 0, 0, 4, 1);
    expect(c.pixels[0] == 0 && c.pixels[1] == 0x404040 && c.pixels[2] == 0xBFBFBF && c.pixels[3] == 0xFFFFFF, tprint("%", c.pixels));
    draw_image(*c, *image, 0, 0, 2, 1, 0, 0, 4, 1, .NEAREST);
    expect(c.pixels[0] == 0 && c.pixels[1] == 0 && c.pixels[2] == 0xFFFFFF && c.pixels[3] == 0xFFFFFF, tprint("%", c.pixels));
} @test

// Premultiplied red at alpha 128 (0x80800000) over (0, 100, 200): R = 128 + 0 = 128, G = 0 + round(100 * 127 / 255)
// = 50, B = 0 + round(200 * 127 / 255) = 100. Fully transparent leaves the canvas. A clip keeps all but its rectangle.
alpha_blends_and_clips :: (t: *Test) {
    pixels: [1] u32 = .[0x80800000];
    image: Image;
    image.width, image.height = 1, 1;
    image.pixels = pixels;
    c := make_canvas(3, 1);
    defer free_canvas(*c);
    clear(*c, rgb(0, 100, 200));
    draw_image(*c, *image, 0, 0, 1, 1, 0, 0, 1, 1);
    expect_equal(c.pixels[0], 0x803264);
    image.pixels[0] = 0;
    draw_image(*c, *image, 0, 0, 1, 1, 1, 0, 2, 1);
    expect_equal(c.pixels[1], 0x0064C8);
    image.pixels[0] = 0xFF112233;
    clip(*c, 2, 0, 1, 1);
    draw_image(*c, *image, 0, 0, 1, 1, 0, 0, 3, 1, .NEAREST);
    expect(c.pixels[0] == 0x803264 && c.pixels[1] == 0x0064C8 && c.pixels[2] == 0x112233, tprint("%", c.pixels));
    unclip(*c);
} @test

// A panel narrower than its borders: they share the room as their widths do. 4 x 1 art, its left border 3 red pixels
// and its right 1 blue, drawn 2 pixels wide: the left border's share, 2 * 3 / 4 = 1.5, rounds to 2, so both are red.
nine_slice_borders_share_what_room_there_is :: (t: *Test) {
    pixels := u32.[0xFFFF0000, 0xFFFF0000, 0xFFFF0000, 0xFF0000FF];
    art: Image;
    art.width, art.height = 4, 1;
    art.pixels = pixels;
    canvas := make_canvas(2, 1);
    defer free_canvas(*canvas);
    ui: Ui;
    ui.canvas = *canvas;
    nine_slice(*ui, *art, 0, 0, 2, 1, 3, 0, 1, 0, .NEAREST);
    expect(canvas.pixels[0] == 0xFF0000 && canvas.pixels[1] == 0xFF0000, tprint("%", canvas.pixels));
} @test

Image_Tester :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.gui-images", name = "Images", vendor = "jai-libs"};
    drive: float = 0.3;       @Param(min=0,max=1)
    EDITOR_SIZE :: int.[200, 120];
    editor :: (t: *Image_Tester, ui: *Ui) {
        clear(ui.canvas, ui.theme.background);
        // A panel from the 33 x 17 RGBA test file with borders of 6, at two sizes; the file at its own size, scaled up
        // three times and clipped; the 13 x 7 palette file scaled; and a knob from a filmstrip of 4 frames.
        nine_slice(ui, *test_panel, 4, 4, 90, 40, 6, 6, 6, 6);
        nine_slice(ui, *test_panel, 4, 50, 20, 10, 6, 6, 6, 6);
        image(ui, *test_panel, 100, 4);
        set_clip(ui, 100, 30, 60, 30);
        image(ui, *test_panel, 100, 30, 99, 51, .NEAREST);
        clear_clip(ui);
        image(ui, *test_palette, 100, 70, 39, 21);
        image_knob(ui, "drive", *test_strip, 4, 30, 70);
        filmstrip(ui, *test_strip, 4, 3, 60, 70, 24, 24, .NEAREST);
    }
    process :: (t: *Image_Tester, b: *Process_Block) {}
}

test_panel: Image;
test_palette: Image;
test_strip: Image;

// A filmstrip of 4 frames of 8 x 8, one under another: frame f is opaque grey 60 f + 40, with its top left pixel
// transparent.
make_test_strip :: () -> Image {
    strip: Image;
    strip.width, strip.height = 8, 32;
    strip.pixels = NewArray(8 * 32, u32);
    for y: 0..31 for x: 0..7 {
        g := cast(u32) (60 * (y / 8) + 40);
        strip.pixels[y * 8 + x] = ifx x == 0 && y % 8 == 0 then cast(u32) 0 else 0xFF000000 | (g << 16) | (g << 8) | g;
    }
    return strip;
}

images_render_the_golden_image :: (t: *Test) {
    test_panel = load_image(read_test_file("c6_d8_plain.png"));
    test_palette = load_image(read_test_file("c3_d8_plain.png"));
    test_strip = make_test_strip();
    defer { free_image(*test_panel); free_image(*test_palette); free_image(*test_strip); }
    expect(test_panel.width == 33 && test_palette.width == 13, tprint("% %", test_panel.width, test_palette.width));
    class := make_plugin_class(Image_Tester);
    for scale: float.[1, 2] {
        host: Fake_Host;
        e, instance := make_test_editor(*class, *host, scale);
        defer { destroy_editor(e); destroy_instance(instance); }
        // At 2x the same art as twice as dense draws at the same logical size, one image pixel to one canvas pixel.
        test_panel.density = scale;
        render(e);
        expect_golden(e.canvas, ifx scale == 1 then "images" else "images_2x");
        // Drive 0.3 of 4 frames is frame round(0.3 * 3) = 1, grey 100, at (30, 70) and 8 x 8 logical; its top left pixel
        // shows the background. Frame 3 (grey 220) is drawn 24 x 24 at (60, 70), 3 canvas pixels an image pixel at 1x.
        s := cast(int) scale;
        px :: (x: int, y: int) -> u32 #expand { return e.canvas.pixels[y * e.canvas.width + x]; }
        expect_equal(px(32 * s, 72 * s), 0x646464);       // away from the transparent pixel, which BILINEAR mixes in near it at 2x
        expect_equal(px(30 * s, 70 * s), e.ui.theme.background);
        expect_equal(px(60 * s + 3 * s, 70 * s), 0xDCDCDC);
        expect_equal(px(60 * s + 3 * s - 1, 70 * s + 3 * s - 1), e.ui.theme.background);
        // A drag up 100 pixels moves drive from 0.3 to 0.8: frame round(0.8 * 3) = 2, grey 160.
        press(e, 34, 74);
        move(e, 34, -26);
        release(e, 34, -26);
        expect(below(abs(host.values[0] - 0.8), 1.0e-6), tprint("%", host.values[0]));
        expect_equal(px(32 * s, 72 * s), 0xA0A0A0);
    }
} @test
