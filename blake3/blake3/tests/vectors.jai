// Official test vectors from the BLAKE3 repository (test_vectors/test_vectors.json).
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "blake3";

TEST_KEY     :: "whats the Elvish word for friend";
TEST_CONTEXT :: "BLAKE3 2019-12-27 16:29:52 test vectors context";
XOF_EMPTY    :: "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262e00f03e7b69af26b7faaf09fcd333050338ddfe085b8cc869ca98b206c08243a26f5487789e8f660afe6c99ef9e0c52b92e7393024a80459cf91f476f9ffdbda7001c22e159b402631f277ca96f2defdf1078282314e763699a31c5363165421cce14d";

Vector :: struct { input_len: int; hash_hex: string; keyed_hex: string; derive_hex: string; }

VECTORS :: Vector.[
    .{0, "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262", "92b2b75604ed3c761f9d6f62392c8a9227ad0ea3f09573e783f1498a4ed60d26", "2cc39783c223154fea8dfb7c1b1660f2ac2dcbd1c1de8277b0b0dd39b7e50d7d"},
    .{1, "2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213", "6d7878dfff2f485635d39013278ae14f1454b8c0a3a2d34bc1ab38228a80c95b", "b3e2e340a117a499c6cf2398a19ee0d29cca2bb7404c73063382693bf66cb06c"},
    .{1023, "10108970eeda3eb932baac1428c7a2163b0e924c9a9e25b35bba72b28f70bd11", "c951ecdf03288d0fcc96ee3413563d8a6d3589547f2c2fb36d9786470f1b9d6e", "74a16c1c3d44368a86e1ca6df64be6a2f64cce8f09220787450722d85725dea5"},
    .{1024, "42214739f095a406f3fc83deb889744ac00df831c10daa55189b5d121c855af7", "75c46f6f3d9eb4f55ecaaee480db732e6c2105546f1e675003687c31719c7ba4", "7356cd7720d5b66b6d0697eb3177d9f8d73a4a5c5e968896eb6a689684302706"},
    .{31744, "62b6960e1a44bcc1eb1a611a8d6235b6b4b78f32e7abc4fb4c6cdcce94895c47", "efa53b389ab67c593dba624d898d0f7353ab99e4ac9d42302ee64cbf9939a419", "39772aef80e0ebe60596361e45b061e8f417429d529171b6764468c22928e28e"},
];

// The vectors' input is the byte pattern 0, 1, ... 250 repeated.
make_input :: (count: int) -> [] u8 {
    input: [] u8;
    input.count = count;
    input.data = talloc(count + 1);
    for * input it.* = cast(u8) (it_index % 251);
    return input;
}

key_bytes :: () -> Key {
    k: Key;
    for * k it.* = TEST_KEY[it_index];
    return k;
}

hash_vectors :: (t: *Test) {
    for VECTORS expect_equal(to_hex(hash(make_input(it.input_len))), it.hash_hex);
} @test

keyed_vectors :: (t: *Test) {
    for VECTORS expect_equal(to_hex(hash_keyed(key_bytes(), make_input(it.input_len))), it.keyed_hex);
} @test

derive_vectors :: (t: *Test) {
    for VECTORS expect_equal(to_hex(derive_key(TEST_CONTEXT, make_input(it.input_len))), it.derive_hex);
} @test

streaming_matches_one_shot :: (t: *Test) {
    input := make_input(31744);
    h: Hasher;
    init(*h);
    view := input;
    while view.count {
        n := min(view.count, 977);
        part: [] u8;
        part.data = view.data;
        part.count = n;
        update(*h, part);
        view.data += n;
        view.count -= n;
    }
    expect(equal(finalize(*h), hash(input)));
} @test

extended_output_and_seek :: (t: *Test) {
    h: Hasher;
    init(*h);
    out: [131] u8;
    finalize(*h, out);
    view: [] u8 = out;
    expect_equal(to_hex(view), XOF_EMPTY);

    tail: [31] u8;
    finalize(*h, tail, seek = 100);
    tail_view: [] u8 = tail;
    expect_equal(to_hex(tail_view), slice(XOF_EMPTY, 200, 62));
} @test

reset_forgets_input :: (t: *Test) {
    h: Hasher;
    init(*h);
    update(*h, "junk");
    reset(*h);
    update(*h, "abc");
    expect(equal(finalize(*h), hash("abc")));
} @test

equal_detects_one_bit :: (t: *Test) {
    a := hash("abc");
    b := a;
    b[31] ^= 1;
    expect(equal(a, a));
    expect(!equal(a, b));
} @test

reports_version :: (t: *Test) {
    expect_equal(version(), "1.8.9");
} @test
