// A PNG writer with no compression (stored deflate blocks), for looking at a canvas in any image viewer: the tests
// write one beside a golden image that doesn't match.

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
