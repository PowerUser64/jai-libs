// Lower-case hex SHA-256. The standard library's implementation is private, hence this one.
sha256_hex :: (data: [] u8) -> string {
    K :: u32.[
        0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
        0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
        0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
        0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2];
    rr :: (x: u32, n: u32) -> u32 #no_abc { return (x >> n) | (x << (32 - n)); }
    block :: (h: *[8] u32, p: *u8) #no_abc {
        w: [64] u32 = ---;
        for i: 0..15 w[i] = ((cast(u32)p[i*4]) << 24) | ((cast(u32)p[i*4+1]) << 16) | ((cast(u32)p[i*4+2]) << 8) | cast(u32)p[i*4+3];
        for i: 16..63 {
            a := w[i-15]; b := w[i-2];
            w[i] = w[i-16] + (rr(a,7)^rr(a,18)^(a>>3)) + w[i-7] + (rr(b,17)^rr(b,19)^(b>>10));
        }
        a, b, c, d, e, f, g, hh := h.*[0], h.*[1], h.*[2], h.*[3], h.*[4], h.*[5], h.*[6], h.*[7];
        for i: 0..63 {
            t1 := hh + (rr(e,6)^rr(e,11)^rr(e,25)) + ((e&f)^((~e)&g)) + K[i] + w[i];
            t2 := (rr(a,2)^rr(a,13)^rr(a,22)) + ((a&b)^(a&c)^(b&c));
            hh = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
        }
        h.*[0] += a; h.*[1] += b; h.*[2] += c; h.*[3] += d; h.*[4] += e; h.*[5] += f; h.*[6] += g; h.*[7] += hh;
    }
    h := u32.[0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19];
    n := data.count;
    i := 0;
    while n - i >= 64 { block(*h, data.data + i); i += 64; }
    tail: [128] u8;
    rest := n - i;
    memcpy(tail.data, data.data + i, rest);
    tail[rest] = 0x80;
    total := ifx rest < 56 then 64 else 128;
    bits := cast(u64) n * 8;
    for k: 0..7 tail[total-1-k] = cast,no_check(u8) (bits >> cast(u64)(k*8));
    block(*h, tail.data);
    if total == 128 block(*h, tail.data + 64);
    out: String_Builder;
    for h print_to_builder(*out, "%", formatInt(it, base = 16, minimum_digits = 8));
    return to_lower_copy(builder_to_string(*out));
}
