// PNG: a reader for a plugin's artwork, and a writer with no compression (stored deflate blocks), for looking at a canvas in any image
// viewer: the tests write one beside a golden image that doesn't match.
//
// The reader follows the PNG specification (W3C, third edition): every colour type and bit depth, Adam7 interlacing, palettes and tRNS
// transparency. It checks each chunk's CRC and the zlib stream's Adler-32. Colour is taken as it is: gAMA, cHRM, sRGB, iCCP and the rest
// of the ancillary chunks are skipped, so art should be saved as sRGB, as nearly all is. 16-bit samples are rounded to 8 bits.

// A PNG file as an image, from `context.allocator`, or an error for anything that isn't a whole, valid PNG of at most
// MAX_IMAGE_PIXELS. However broken the file, this reads nothing outside it and holds no more memory than the image
// that its header names would need.
decode_png :: (bytes: [] u8) -> Image, error: string {
    SIGNATURE :: u8.[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    if bytes.count < 8 return .{}, "not a PNG file";
    for SIGNATURE if bytes[it_index] != it return .{}, "not a PNG file";
    width, height, depth, colour, interlace: int;
    palette: [256] u32;     // premultiplied, opaque unless tRNS says otherwise
    palette_count := 0;
    key: [3] int = .[-1, -1, -1];   // tRNS for grey (key[0]) and RGB: the colour that is transparent
    has_key := false;
    data: [..] u8;          // IDAT's, joined
    defer array_free(data);
    seen_ihdr, seen_iend := false;
    at := 8;
    while at < bytes.count {
        if at + 12 > bytes.count return .{}, "a PNG chunk that ends early";
        len := cast(int) get_be32(bytes, at);
        if len > bytes.count - at - 12 return .{}, "a PNG chunk longer than the file";
        type := cast(string) array_view(bytes, at + 4, 4);
        body := array_view(bytes, at + 8, len);
        if crc32(array_view(bytes, at + 4, len + 4)) != get_be32(bytes, at + 8 + len) return .{}, tprint("a PNG chunk whose CRC fails (%)", printable(type));
        at += 12 + len;
        if !seen_ihdr && type != "IHDR" return .{}, "a PNG file that doesn't start with IHDR";
        if type == {
            case "IHDR";
                if seen_ihdr return .{}, "a PNG file with two IHDR";
                seen_ihdr = true;
                if len != 13 return .{}, "a PNG IHDR of the wrong length";
                width = cast(int) get_be32(body, 0);
                height = cast(int) get_be32(body, 4);
                depth = body[8];
                colour = body[9];
                interlace = body[12];
                if width == 0 || height == 0 || width > 0x7FFFFFFF || height > 0x7FFFFFFF return .{}, "a PNG of no size";
                if width * height > MAX_IMAGE_PIXELS return .{}, tprint("a PNG of % x %, larger than this library reads", width, height);
                ok := false;
                if colour == {
                    case 0; ok = depth == 1 || depth == 2 || depth == 4 || depth == 8 || depth == 16;
                    case 3; ok = depth == 1 || depth == 2 || depth == 4 || depth == 8;
                    case 2; #through;
                    case 4; #through;
                    case 6; ok = depth == 8 || depth == 16;
                }
                if !ok return .{}, tprint("a PNG of colour type % and bit depth %, which PNG doesn't have", colour, depth);
                if body[10] != 0 || body[11] != 0 || interlace > 1 return .{}, "a PNG with a compression, filter or interlace method that PNG doesn't have";
            case "PLTE";
                if len % 3 != 0 || len == 0 || len > 768 return .{}, "a PNG palette of a wrong length";
                if data.count return .{}, "a PNG palette after the image data";
                palette_count = len / 3;
                for 0..palette_count - 1 palette[it] = 0xFF000000 | ((cast(u32) body[3 * it]) << 16) | ((cast(u32) body[3 * it + 1]) << 8) | body[3 * it + 2];
            case "tRNS";
                if colour == 3 {
                    if len > palette_count return .{}, "a PNG tRNS longer than its palette";
                    for 0..len - 1 palette[it] = premultiply((palette[it] & 0xFFFFFF) | ((cast(u32) body[it]) << 24));
                } else if colour == 0 {
                    if len != 2 return .{}, "a PNG tRNS of a wrong length";
                    key[0] = cast(int) get_be16(body, 0);
                    has_key = true;
                } else if colour == 2 {
                    if len != 6 return .{}, "a PNG tRNS of a wrong length";
                    for 0..2 key[it] = cast(int) get_be16(body, 2 * it);
                    has_key = true;
                } else {
                    return .{}, "a PNG tRNS for an image that has alpha";
                }
            case "IDAT";
                array_add(*data, ..body);
            case "IEND";
                seen_iend = true;
                break;
            case;
                // An unknown chunk that is critical (its first letter a capital) can't be skipped.
                if type[0] >= #char "A" && type[0] <= #char "Z" return .{}, tprint("a PNG with a chunk this reader doesn't know: %", printable(type));
        }
    }
    if !seen_iend return .{}, "a PNG file without IEND";
    if colour == 3 && !palette_count return .{}, "a PNG with a palette image and no palette";
    if !data.count return .{}, "a PNG file with no image data";

    channels := ifx colour == 0 || colour == 3 then 1 else ifx colour == 2 then 3 else ifx colour == 4 then 2 else 4;
    bits := channels * depth;
    // The size of the filtered data, each pass's rows with their filter byte.
    passes: [] Png_Pass = NO_INTERLACE;
    if interlace passes = ADAM7;
    expected := 0;
    for passes {
        pw, ph := pass_size(it, width, height);
        if pw && ph expected += ph * (1 + (pw * bits + 7) / 8);
    }
    raw, error := zlib_inflate(data, expected);
    defer array_free(raw);
    if error return .{}, error;
    if raw.count != expected return .{}, "PNG image data shorter than the image";

    result: Image;
    result.width = width;
    result.height = height;
    result.pixels = NewArray(width * height, u32, false);      // each pixel is written below
    bpp := max(1, bits / 8);        // bytes to the same sample of the pixel before, for the filters
    at = 0;
    for pass: passes {
        pw, ph := pass_size(pass, width, height);
        if !pw || !ph continue;
        stride := (pw * bits + 7) / 8;
        previous: [] u8;
        for y: 0..ph - 1 {
            filter := raw[at];
            row := array_view(raw, at + 1, stride);
            at += 1 + stride;
            if !unfilter(filter, row, previous, bpp) { free_image(*result); return .{}, "a PNG row with a filter that PNG doesn't have"; }
            previous = row;
            for x: 0..pw - 1 {
                px: u32;
                if depth < 8 {
                    v := cast(int) ((row[(x * depth) / 8] >> (8 - depth - (x * depth) % 8)) & ((1 << depth) - 1));
                    if colour == 3 {
                        if v >= palette_count { free_image(*result); return .{}, "a PNG pixel outside its palette"; }
                        px = palette[v];
                    } else {
                        g := cast(u32) (v * 255 / ((1 << depth) - 1));
                        px = 0xFF000000 | (g << 16) | (g << 8) | g;
                        if has_key && v == key[0] px = 0;
                    }
                } else {
                    i := x * channels;
                    if colour == {
                        case 0;
                            v := png_sample(row, i, depth);
                            g := to_eight(v, depth);
                            px = 0xFF000000 | (g << 16) | (g << 8) | g;
                            if has_key && v == key[0] px = 0;
                        case 3;
                            v := row[x];
                            if v >= palette_count { free_image(*result); return .{}, "a PNG pixel outside its palette"; }
                            px = palette[v];
                        case 2;
                            r, g, b := png_sample(row, i, depth), png_sample(row, i + 1, depth), png_sample(row, i + 2, depth);
                            px = 0xFF000000 | (to_eight(r, depth) << 16) | (to_eight(g, depth) << 8) | to_eight(b, depth);
                            if has_key && r == key[0] && g == key[1] && b == key[2] px = 0;
                        case 4;
                            g := to_eight(png_sample(row, i, depth), depth);
                            px = premultiply((to_eight(png_sample(row, i + 1, depth), depth) << 24) | (g << 16) | (g << 8) | g);
                        case 6;
                            px = premultiply((to_eight(png_sample(row, i + 3, depth), depth) << 24) | (to_eight(png_sample(row, i, depth), depth) << 16) | (to_eight(png_sample(row, i + 1, depth), depth) << 8) | to_eight(png_sample(row, i + 2, depth), depth));
                    }
                }
                result.pixels[(pass.y0 + y * pass.dy) * width + pass.x0 + x * pass.dx] = px;
            }
        }
    }
    return result, "";
}

encode_png :: (c: Canvas) -> [] u8 {
    out: [..] u8;
    for u8.[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] array_add(*out, it);
    ihdr: [..] u8;
    put_be(*ihdr, cast(u32) c.width);
    put_be(*ihdr, cast(u32) c.height);
    array_add(*ihdr, 8, 2, 0, 0, 0);       // 8-bit RGB
    chunk(*out, "IHDR", ihdr);
    raw: [..] u8;
    for y: 0..c.height - 1 {
        array_add(*raw, 0);
        for x: 0..c.width - 1 {
            p := c.pixels[y * c.width + x];
            array_add(*raw, cast(u8) ((p >> 16) & 0xFF), cast(u8) ((p >> 8) & 0xFF), cast(u8) (p & 0xFF));
        }
    }
    z: [..] u8;
    array_add(*z, 0x78, 0x01);
    at := 0;
    while true {
        n := min(raw.count - at, 65535);
        array_add(*z, cast(u8) (ifx at + n == raw.count then 1 else 0));
        array_add(*z, cast(u8) (n & 0xFF), cast(u8) (n >> 8), cast(u8) (~n & 0xFF), cast(u8) ((~n >> 8) & 0xFF));
        for at..at + n - 1 array_add(*z, raw[it]);
        at += n;
        if at >= raw.count break;
    }
    a, b: u32 = 1, 0;
    for raw { a = (a + it) % 65521; b = (b + a) % 65521; }
    put_be(*z, (b << 16) | a);
    chunk(*out, "IDAT", z);
    chunk(*out, "IEND", .[]);
    array_free(ihdr); array_free(raw); array_free(z);
    return out;
}

#scope_file

Png_Pass :: struct { x0: int; y0: int; dx: int; dy: int; }
NO_INTERLACE :: Png_Pass.[.{0, 0, 1, 1}];
ADAM7 :: Png_Pass.[.{0, 0, 8, 8}, .{4, 0, 8, 8}, .{0, 4, 4, 8}, .{2, 0, 4, 4}, .{0, 2, 2, 4}, .{1, 0, 2, 2}, .{0, 1, 1, 2}];

pass_size :: (p: Png_Pass, width: int, height: int) -> int, int {
    w := ifx width > p.x0 then (width - p.x0 + p.dx - 1) / p.dx else 0;
    h := ifx height > p.y0 then (height - p.y0 + p.dy - 1) / p.dy else 0;
    return w, h;
}

// Undoes a row's filter in place. `previous` is the row above, empty for a pass's first.
unfilter :: (filter: u8, row: [] u8, previous: [] u8, bpp: int) -> bool {
    if filter > 4 return false;
    for i: 0..row.count - 1 {
        a := ifx i >= bpp then cast(int) row[i - bpp] else 0;                           // left
        b := ifx previous.count then cast(int) previous[i] else 0;                      // up
        c := ifx previous.count && i >= bpp then cast(int) previous[i - bpp] else 0;    // up and left
        predictor := 0;
        if filter == {
            case 1; predictor = a;
            case 2; predictor = b;
            case 3; predictor = (a + b) / 2;
            case 4;
                p := a + b - c;
                pa, pb, pc := abs(p - a), abs(p - b), abs(p - c);
                predictor = ifx pa <= pb && pa <= pc then a else ifx pb <= pc then b else c;
        }
        row[i] = cast,trunc(u8) (row[i] + predictor);
    }
    return true;
}

// Sample `i` of a row, 8 or 16 bits.
png_sample :: (row: [] u8, i: int, depth: int) -> int {
    if depth == 8 return row[i];
    return ((cast(int) row[2 * i]) << 8) | row[2 * i + 1];
}

// A sample in 8 bits, rounded from 16.
to_eight :: (v: int, depth: int) -> u32 {
    if depth == 8 return cast(u32) v;
    return cast(u32) ((v * 255 + 32767) / 65535);
}

get_be32 :: (b: [] u8, at: int) -> u32 { return ((cast(u32) b[at]) << 24) | ((cast(u32) b[at + 1]) << 16) | ((cast(u32) b[at + 2]) << 8) | b[at + 3]; }
get_be16 :: (b: [] u8, at: int) -> u16 { return cast(u16) (((cast(u32) b[at]) << 8) | b[at + 1]); }

// A chunk type for a message: its letters, or its bytes in hex if they aren't letters.
printable :: (type: string) -> string {
    for type if !((it >= #char "A" && it <= #char "Z") || (it >= #char "a" && it <= #char "z")) return tprint("0x%", formatInt(get_be32(cast([] u8) type, 0), base = 16));
    return type;
}

make_crc_table :: () -> [256] u32 {
    t: [256] u32;
    for n: 0..255 {
        c := cast(u32) n;
        for 0..7 c = ifx c & 1 then 0xEDB88320 ^ (c >> 1) else c >> 1;
        t[n] = c;
    }
    return t;
}

crc_table := #run make_crc_table();

crc32 :: (data: [] u8) -> u32 {
    c: u32 = 0xFFFFFFFF;
    for data c = crc_table[(c ^ it) & 0xFF] ^ (c >> 8);
    return c ^ 0xFFFFFFFF;
}

put_be :: (out: *[..] u8, v: u32) { for 0..3 array_add(out, cast(u8) ((v >> (24 - 8 * it)) & 0xFF)); }

chunk :: (out: *[..] u8, type: string, data: [] u8) {
    put_be(out, cast(u32) data.count);
    start := out.count;
    for 0..3 array_add(out, type[it]);
    array_add(out, ..data);
    crc: u32 = 0xFFFFFFFF;
    for start..out.count - 1 {
        crc ^= out.*[it];
        for 0..7 crc = ifx crc & 1 then (crc >> 1) ^ 0xEDB88320 else crc >> 1;
    }
    put_be(out, crc ^ 0xFFFFFFFF);
}
