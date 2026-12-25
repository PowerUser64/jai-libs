// QOI, the "Quite OK Image" format (https://qoiformat.org/qoi-specification.pdf), for the tests' golden images: a
// small lossless format that any image viewer with a QOI plugin, or ImageMagick 7.1 and later, opens. RGB only.

// The canvas as a QOI file, 3 channels, from `context.allocator`.
encode_qoi :: (c: Canvas) -> [] u8 {
    out: [..] u8;
    put_u32_be :: (out: *[..] u8, v: u32) { for 0..3 array_add(out, cast(u8) ((v >> (24 - 8 * it)) & 0xFF)); }
    for "qoif" array_add(*out, it);
    put_u32_be(*out, cast(u32) c.width);
    put_u32_be(*out, cast(u32) c.height);
    array_add(*out, 3, 0);
    index: [64] u32;
    previous: u32 = 0xFF000000;   // r, g, b = 0, a = 255
    run := 0;
    for p: c.pixels {
        px := p | 0xFF000000;
        if px == previous {
            run += 1;
            if run == 62 { array_add(*out, cast(u8) (0xC0 | (run - 1))); run = 0; }
            continue;
        }
        if run { array_add(*out, cast(u8) (0xC0 | (run - 1))); run = 0; }
        h := qoi_hash(px);
        if index[h] == px {
            array_add(*out, cast(u8) h);
        } else {
            index[h] = px;
            dr := cast(s32) ((px >> 16) & 0xFF) - cast(s32) ((previous >> 16) & 0xFF);
            dg := cast(s32) ((px >> 8) & 0xFF) - cast(s32) ((previous >> 8) & 0xFF);
            db := cast(s32) (px & 0xFF) - cast(s32) (previous & 0xFF);
            dr = wrap(dr); dg = wrap(dg); db = wrap(db);
            dr_dg := dr - dg;
            db_dg := db - dg;
            if dr >= -2 && dr <= 1 && dg >= -2 && dg <= 1 && db >= -2 && db <= 1 {
                array_add(*out, cast(u8) (0x40 | ((dr + 2) << 4) | ((dg + 2) << 2) | (db + 2)));
            } else if dg >= -32 && dg <= 31 && dr_dg >= -8 && dr_dg <= 7 && db_dg >= -8 && db_dg <= 7 {
                array_add(*out, cast(u8) (0x80 | (dg + 32)), cast(u8) (((dr_dg + 8) << 4) | (db_dg + 8)));
            } else {
                array_add(*out, 0xFE, cast(u8) ((px >> 16) & 0xFF), cast(u8) ((px >> 8) & 0xFF), cast(u8) (px & 0xFF));
            }
        }
        previous = px;
    }
    if run array_add(*out, cast(u8) (0xC0 | (run - 1)));
    array_add(*out, 0, 0, 0, 0, 0, 0, 0, 1);
    return out;
}

// A QOI file as a canvas, from `context.allocator`; an error for anything else. Alpha is dropped.
decode_qoi :: (bytes: [] u8) -> Canvas, error: string {
    pixels, w, h, error := decode_qoi_pixels(bytes);
    if error return .{}, error;
    c: Canvas;
    c.width = w;
    c.height = h;
    c.pixels = pixels;
    for * c.pixels it.* &= 0xFFFFFF;
    return c, "";
}

// A QOI file as an image, with its alpha, from `context.allocator`; an error for anything else. See [load_image].
decode_qoi_image :: (bytes: [] u8) -> Image, error: string {
    pixels, w, h, error := decode_qoi_pixels(bytes);
    if error return .{}, error;
    result: Image;
    result.width = w;
    result.height = h;
    result.pixels = pixels;
    for * result.pixels it.* = premultiply(it.*);
    return result, "";
}

#scope_file

// The pixels as 0xAARRGGBB, not premultiplied.
decode_qoi_pixels :: (bytes: [] u8) -> [] u32, width: int, height: int, error: string {
    if bytes.count < 22 || bytes[0] != #char "q" || bytes[1] != #char "o" || bytes[2] != #char "i" || bytes[3] != #char "f" return .[], 0, 0, "not a QOI file";
    get_u32_be :: (b: [] u8, at: int) -> u32 { v: u32; for 0..3 v = (v << 8) | b[at + it]; return v; }
    w := cast(int) get_u32_be(bytes, 4);
    h := cast(int) get_u32_be(bytes, 8);
    // Each side first: two of up to 2^32 would overflow the product.
    if w <= 0 || h <= 0 || w > MAX_IMAGE_PIXELS || h > MAX_IMAGE_PIXELS || w * h > MAX_IMAGE_PIXELS return .[], 0, 0, "a QOI file of a strange size";
    // At most 62 pixels a byte: a file too short for its size is refused before anything is allocated for it.
    if (w * h + 61) / 62 > bytes.count - 22 return .[], 0, 0, "a QOI file that ends early";
    c: Canvas;
    c.pixels = NewArray(w * h, u32);
    index: [64] u32;
    px: u32 = 0xFF000000;
    at := 14;
    n := 0;
    while n < w * h {
        if at >= bytes.count - 8 { array_free(c.pixels); return .[], 0, 0, "a QOI file that ends early"; }
        b := bytes[at];
        at += 1;
        run := 1;
        if b == 0xFE {
            px = (px & 0xFF000000) | ((cast(u32) bytes[at]) << 16) | ((cast(u32) bytes[at + 1]) << 8) | bytes[at + 2];     // QOI_OP_RGB keeps the alpha
            at += 3;
        } else if b == 0xFF {
            px = ((cast(u32) bytes[at + 3]) << 24) | ((cast(u32) bytes[at]) << 16) | ((cast(u32) bytes[at + 1]) << 8) | bytes[at + 2];
            at += 4;
        } else if (b & 0xC0) == 0x00 {
            px = index[b];
        } else if (b & 0xC0) == 0x40 {
            px = add_rgb(px, cast(s32) ((b >> 4) & 3) - 2, cast(s32) ((b >> 2) & 3) - 2, cast(s32) (b & 3) - 2);
        } else if (b & 0xC0) == 0x80 {
            dg := cast(s32) (b & 0x3F) - 32;
            b2 := bytes[at];
            at += 1;
            px = add_rgb(px, dg + cast(s32) ((b2 >> 4) & 0xF) - 8, dg, dg + cast(s32) (b2 & 0xF) - 8);
        } else {
            run = cast(int) (b & 0x3F) + 1;
        }
        index[qoi_hash(px)] = px;
        for 1..run {
            if n < w * h c.pixels[n] = px;
            n += 1;
        }
    }
    return c.pixels, w, h, "";
}

qoi_hash :: (px: u32) -> u32 {
    r := (px >> 16) & 0xFF;
    g := (px >> 8) & 0xFF;
    b := px & 0xFF;
    a := (px >> 24) & 0xFF;
    return (r * 3 + g * 5 + b * 7 + a * 11) % 64;
}

wrap :: (d: s32) -> s32 {
    if d > 127 return d - 256;
    if d < -128 return d + 256;
    return d;
}

add_rgb :: (px: u32, dr: s32, dg: s32, db: s32) -> u32 {
    r := cast(u32) ((cast(s32) ((px >> 16) & 0xFF) + dr) & 0xFF);
    g := cast(u32) ((cast(s32) ((px >> 8) & 0xFF) + dg) & 0xFF);
    b := cast(u32) ((cast(s32) (px & 0xFF) + db) & 0xFF);
    return (px & 0xFF000000) | (r << 16) | (g << 8) | b;
}
