// A Hasher nobody initialized must give the right answer, never a wrong digest.
#import "Basic";
#import "Extensions/Testing";
#import "blake3";

// The official digest of "hello", as `b3sum` gives it.
HELLO :: "ea8f163db38682925e4491c5e58d4bb3506ef8c14eb78a86e908c5624a67200f";
// The official digest of no input.
EMPTY :: "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262";

zero_hasher_hashes_correctly :: (t: *Test) {
    h: Hasher;
    update(*h, "hello");
    expect_equal(to_hex(finalize(*h)), HELLO);
} @test

zero_hasher_takes_bytes_too :: (t: *Test) {
    text := "hello";
    bytes: [] u8;
    bytes.data = text.data;
    bytes.count = text.count;
    h: Hasher;
    update(*h, bytes);
    expect_equal(to_hex(finalize(*h)), HELLO);
} @test

zero_hasher_with_no_input_is_the_empty_digest :: (t: *Test) {
    h: Hasher;
    expect_equal(to_hex(finalize(*h)), EMPTY);
} @test

zero_hasher_gives_extended_output :: (t: *Test) {
    h: Hasher;
    out: [32] u8;
    finalize(*h, out);
    view: [] u8 = out;
    expect_equal(to_hex(view), EMPTY);
} @test

zero_hasher_can_be_reset :: (t: *Test) {
    h: Hasher;
    reset(*h);
    update(*h, "hello");
    expect_equal(to_hex(finalize(*h)), HELLO);
} @test

// `= ---` leaves whatever was in memory. Filling it stands in for that, and for a struct from an uncleared allocation.
garbage_hasher_hashes_correctly :: (t: *Test) {
    for byte: u8.[0x01, 0xAB, 0xFF] {
        h: Hasher = ---;
        memset(*h, byte, size_of(Hasher));
        update(*h, "hello");
        expect_equal(to_hex(finalize(*h)), HELLO);
    }
} @test

zeroing_a_used_hasher_starts_over :: (t: *Test) {
    h: Hasher;
    update(*h, "junk");
    h = .{};
    update(*h, "hello");
    expect_equal(to_hex(finalize(*h)), HELLO);
} @test

// Laziness must not get in the way of a mode already chosen.
lazy_start_leaves_keyed_and_derived_alone :: (t: *Test) {
    key: Blake3_Key; // an all-zero key is still a key, and looks most like a zero state
    keyed: Hasher;
    init_keyed(*keyed, key);
    update(*keyed, "hello");
    expect(equal(finalize(*keyed), hash_keyed(key, "hello")));
    expect(!equal(finalize(*keyed), hash("hello")));

    derived: Hasher;
    init_derive_key(*derived, "a context");
    update(*derived, "hello");
    expect(equal(finalize(*derived), derive_key("a context", "hello")));
} @test

first_update_keeps_going_after_finalize :: (t: *Test) {
    h: Hasher;
    update(*h, "hel");
    expect_equal(to_hex(finalize(*h)), to_hex(hash("hel")));
    update(*h, "lo");
    expect_equal(to_hex(finalize(*h)), HELLO);
} @test

copy_forks_a_zero_hasher :: (t: *Test) {
    a: Hasher;
    b := a;
    update(*a, "hello");
    update(*b, "other");
    expect_equal(to_hex(finalize(*a)), HELLO);
    expect_equal(to_hex(finalize(*b)), to_hex(hash("other")));
} @test

init_restarts_a_used_hasher :: (t: *Test) {
    h: Hasher;
    update(*h, "junk");
    init(*h);
    update(*h, "hello");
    expect_equal(to_hex(finalize(*h)), HELLO);
} @test
