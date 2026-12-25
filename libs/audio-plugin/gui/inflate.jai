// Inflate (RFC 1951) inside a zlib stream (RFC 1950), for PNG's image data. Written from the RFCs, with canonical Huffman
// codes decoded a code length at a time, as Mark Adler's puff.c does: slower than zlib's tables, and small enough to
// check. Every read is bounds-checked and the output can't grow past `limit`, so a broken or hostile file gives an
// error, not a crash or a huge allocation.

#scope_module

// The data of the zlib stream `bytes`, from `context.allocator`, or an error. At most `limit` bytes come out; a stream
// that holds more is an error. The Adler-32 at the end is checked.
zlib_inflate :: (bytes: [] u8, limit: int) -> [] u8, error: string {
    if bytes.count < 6 return .[], "a zlib stream shorter than its header and check";
    cmf := bytes[0];
    flg := bytes[1];
    if (cmf & 0x0F) != 8 || (cmf >> 4) > 7 return .[], "a zlib stream that isn't deflate";
    if (((cast(u32) cmf) << 8) | flg) % 31 != 0 return .[], "a zlib header whose check fails";
    if flg & 0x20 return .[], "a zlib stream with a preset dictionary";
    s: Inflate_State;
    s.in = bytes;
    s.at = 2;
    s.limit = limit;
    error := inflate_blocks(*s);
    if error { array_free(s.out); return .[], error; }
    // The Adler-32 of the data, big-endian, from the next whole byte.
    at := s.at;
    if at + 4 > bytes.count { array_free(s.out); return .[], "a zlib stream without its check"; }
    want := ((cast(u32) bytes[at]) << 24) | ((cast(u32) bytes[at + 1]) << 16) | ((cast(u32) bytes[at + 2]) << 8) | bytes[at + 3];
    if adler32(s.out) != want { array_free(s.out); return .[], "a zlib stream whose check doesn't match its data"; }
    return s.out, "";
}

adler32 :: (data: [] u8) -> u32 {
    a, b: u32 = 1, 0;
    i := 0;
    while i < data.count {
        // 5552 bytes at most between reductions keep b below 2^32 (zlib's NMAX).
        n := min(data.count - i, 5552);
        for i..i + n - 1 { a += data[it]; b += a; }
        a %= 65521;
        b %= 65521;
        i += n;
    }
    return (b << 16) | a;
}

#scope_file

Inflate_State :: struct {
    in: [] u8;
    at: int;            // the next byte of `in`
    bits: u32;          // bits read from `in` and not used yet, the next in the lowest
    bit_count: int;
    out: [..] u8;
    limit: int;
}

Huffman :: struct {
    counts: [16] u16;   // codes of each length
    symbols: [288] u16; // by code, in canonical order
}

// False at the end of the input.
need :: (s: *Inflate_State, n: int) -> bool {
    while s.bit_count < n {
        if s.at >= s.in.count return false;
        s.bits |= (cast(u32) s.in[s.at]) << cast(u32) s.bit_count;
        s.at += 1;
        s.bit_count += 8;
    }
    return true;
}

// `n` bits (at most 16), the first the lowest, or -1 at the end of the input.
get_bits :: (s: *Inflate_State, n: int) -> int {
    if n == 0 return 0;
    if !need(s, n) return -1;
    v := cast(int) (s.bits & (((cast(u32) 1) << cast(u32) n) - 1));
    s.bits >>= cast(u32) n;
    s.bit_count -= n;
    return v;
}

put :: (s: *Inflate_State, b: u8) -> bool {
    if s.out.count >= s.limit return false;
    array_add(*s.out, b);
    return true;
}

// Builds a code from the lengths of each symbol's code (0: not used). An error for a set of lengths that asks for more
// codes than there are; an incomplete code is allowed, as RFC 1951 allows one distance code, and a symbol never given
// a code fails when it's read.
build :: (h: *Huffman, lengths: [] u8) -> error: string {
    for * h.counts it.* = 0;
    for lengths h.counts[it] += 1;
    h.counts[0] = 0;
    left := 1;
    for 1..15 {
        left <<= 1;
        left -= h.counts[it];
        if left < 0 return "a Huffman code with too many codes of a length";
    }
    offsets: [16] u16;
    for 1..14 offsets[it + 1] = offsets[it] + h.counts[it];
    for lengths if it {
        h.symbols[offsets[it]] = cast(u16) it_index;
        offsets[it] += 1;
    }
    return "";
}

// The next symbol in code `h`, or -1 for the end of the input or a code that isn't there.
decode :: (s: *Inflate_State, h: *Huffman) -> int {
    code, first, index := 0;
    for len: 1..15 {
        b := get_bits(s, 1);
        if b < 0 return -1;
        code |= b;
        count := cast(int) h.counts[len];
        if code - count < first return h.symbols[index + (code - first)];
        index += count;
        first += count;
        first <<= 1;
        code <<= 1;
    }
    return -1;
}

LENGTH_BASE :: u16.[3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258];
LENGTH_EXTRA :: u8.[0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0];
DIST_BASE :: u16.[1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577];
DIST_EXTRA :: u8.[0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13];

inflate_blocks :: (s: *Inflate_State) -> error: string {
    while true {
        last := get_bits(s, 1);
        kind := get_bits(s, 2);
        if last < 0 || kind < 0 return "deflate data that ends early";
        error: string;
        if kind == {
            case 0; error = stored(s);
            case 1; error = fixed(s);
            case 2; error = dynamic(s);
            case;   error = "a deflate block of an unknown kind";
        }
        if error return error;
        if last break;
    }
    // The check starts at the next whole byte: bits left over in the last byte are dropped, and whole bytes that were
    // read ahead go back.
    s.at -= s.bit_count / 8;
    s.bits = 0;
    s.bit_count = 0;
    return "";
}

stored :: (s: *Inflate_State) -> error: string {
    s.at -= s.bit_count / 8;
    s.bits = 0;
    s.bit_count = 0;
    if s.at + 4 > s.in.count return "a stored block that ends early";
    len := cast(int) s.in[s.at] | ((cast(int) s.in[s.at + 1]) << 8);
    nlen := cast(int) s.in[s.at + 2] | ((cast(int) s.in[s.at + 3]) << 8);
    s.at += 4;
    if len != (~nlen & 0xFFFF) return "a stored block whose length fails its check";
    if s.at + len > s.in.count return "a stored block that ends early";
    if s.out.count + len > s.limit return "deflate data larger than the image";
    for 0..len - 1 array_add(*s.out, s.in[s.at + it]);
    s.at += len;
    return "";
}

codes :: (s: *Inflate_State, lit: *Huffman, dist: *Huffman) -> error: string {
    while true {
        sym := decode(s, lit);
        if sym < 0 return "deflate data with a bad code or that ends early";
        if sym < 256 {
            if !put(s, cast(u8) sym) return "deflate data larger than the image";
        } else if sym == 256 {
            return "";
        } else {
            sym -= 257;
            if sym >= 29 return "a deflate length code out of range";
            extra := get_bits(s, LENGTH_EXTRA[sym]);
            if extra < 0 return "deflate data that ends early";
            len := LENGTH_BASE[sym] + extra;
            d := decode(s, dist);
            if d < 0 return "deflate data with a bad code or that ends early";
            if d >= 30 return "a deflate distance code out of range";
            dextra := get_bits(s, DIST_EXTRA[d]);
            if dextra < 0 return "deflate data that ends early";
            back := DIST_BASE[d] + dextra;
            if back > s.out.count return "a deflate distance back past the start";
            if s.out.count + len > s.limit return "deflate data larger than the image";
            from := s.out.count - back;
            for 0..len - 1 array_add(*s.out, s.out[from + it]);     // may overlap what it adds, as it should
        }
    }
    return "";
}

// The fixed codes, built for each block that uses them: cheap, and no state shared between threads.
fixed :: (s: *Inflate_State) -> error: string {
    lengths: [288] u8;
    for 0..143   lengths[it] = 8;
    for 144..255 lengths[it] = 9;
    for 256..279 lengths[it] = 7;
    for 280..287 lengths[it] = 8;
    lit, dist: Huffman;
    build(*lit, lengths);
    d: [30] u8;
    for * d it.* = 5;
    build(*dist, d);
    return codes(s, *lit, *dist);
}

ORDER :: u8.[16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];

dynamic :: (s: *Inflate_State) -> error: string {
    nlen := get_bits(s, 5);
    ndist := get_bits(s, 5);
    ncode := get_bits(s, 4);
    if nlen < 0 || ndist < 0 || ncode < 0 return "deflate data that ends early";
    nlen += 257;
    ndist += 1;
    ncode += 4;
    if nlen > 286 || ndist > 30 return "a dynamic deflate block with too many codes";
    lengths: [320] u8;
    for 0..ncode - 1 {
        b := get_bits(s, 3);
        if b < 0 return "deflate data that ends early";
        lengths[ORDER[it]] = cast(u8) b;
    }
    lencode: Huffman;
    error := build(*lencode, array_view(lengths, 0, 19));
    if error return error;
    for * lengths it.* = 0;
    i := 0;
    while i < nlen + ndist {
        sym := decode(s, *lencode);
        if sym < 0 return "deflate data with a bad code or that ends early";
        if sym < 16 { lengths[i] = cast(u8) sym; i += 1; continue; }
        len: u8;
        repeat: int;
        if sym == 16 {
            if i == 0 return "a deflate length that repeats nothing";
            len = lengths[i - 1];
            repeat = get_bits(s, 2);
            if repeat >= 0 repeat += 3;
        } else if sym == 17 {
            repeat = get_bits(s, 3);
            if repeat >= 0 repeat += 3;
        } else {
            repeat = get_bits(s, 7);
            if repeat >= 0 repeat += 11;
        }
        if repeat < 0 return "deflate data that ends early";
        if i + repeat > nlen + ndist return "deflate code lengths that run past the end";
        for 1..repeat { lengths[i] = len; i += 1; }
    }
    if lengths[256] == 0 return "a deflate block with no end code";
    lit, dist: Huffman;
    error = build(*lit, array_view(lengths, 0, nlen));
    if error return error;
    error = build(*dist, array_view(lengths, nlen, ndist));
    if error return error;
    return codes(s, *lit, *dist);
}
