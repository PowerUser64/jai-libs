// The wrapper's own promises: its names, the raw API behind it, and its arguments.
#import "Basic";
#import "Extensions/Testing";
#import "blake3";
// Private to the module, so a plain import leaves this name free.
C :: #import "blake3/c";

// All of these would fail to compile, or be ambiguous, if a plain import exported them.
version :: () -> string {
    return "the program's own";
}

Digest :: struct {
    mine: int;
}

Key :: struct {
    mine: int;
}

KEY_LEN :: "the program's own";
OUT_LEN :: "the program's own";

plain_import_leaves_generic_names_free :: (t: *Test) {
    expect_equal(version(), "the program's own");
    d: Digest;
    k: Key;
    expect_equal(d.mine + k.mine, 0);
    expect_equal(KEY_LEN, OUT_LEN);
} @test

reports_version :: (t: *Test) {
    expect_equal(blake3_version(), "1.8.9");
    expect_equal(blake3_version(), C.VERSION_STRING);
} @test

sizes_match_the_header :: (t: *Test) {
    expect_equal(BLAKE3_KEY_LEN, C.KEY_LEN);
    expect_equal(BLAKE3_OUT_LEN, C.OUT_LEN);
    expect_equal(size_of(Blake3_Digest), 32);
    expect_equal(size_of(Blake3_Key), 32);
} @test

raw_api_takes_the_wrappers_state :: (t: *Test) {
    h: Hasher;
    update(*h, "hello");
    C.hasher_update(*h.state, "!".data, 1);
    expect(equal(finalize(*h), hash("hello!")));

    raw: Hasher;
    C.hasher_init(*raw.state);
    C.hasher_update(*raw.state, "hello".data, 5);
    out: Blake3_Digest;
    C.hasher_finalize(*raw.state, out.data, BLAKE3_OUT_LEN);
    expect(equal(out, hash("hello")));
} @test

seek_takes_a_plain_int :: (t: *Test) {
    h: Hasher;
    whole: [64] u8;
    finalize(*h, whole);
    offset := 32;
    tail: [32] u8;
    finalize(*h, tail, seek = offset);
    for tail expect_equal(it, whole[offset + it_index]);
} @test

empty_input_and_empty_output_are_fine :: (t: *Test) {
    nothing: [] u8;
    expect(equal(hash(nothing), hash("")));
    h: Hasher;
    update(*h, nothing);
    finalize(*h, nothing);
    expect(equal(finalize(*h), hash("")));
    expect_equal(to_hex(nothing), "");
} @test

reset_keeps_the_key :: (t: *Test) {
    key: Blake3_Key;
    key[0] = 7;
    h: Hasher;
    init_keyed(*h, key);
    update(*h, "junk");
    reset(*h);
    update(*h, "abc");
    expect(equal(finalize(*h), hash_keyed(key, "abc")));
} @test

reset_keeps_the_context :: (t: *Test) {
    h: Hasher;
    init_derive_key(*h, "a context");
    update(*h, "junk");
    reset(*h);
    update(*h, "abc");
    expect(equal(finalize(*h), derive_key("a context", "abc")));
} @test

to_hex_is_temporary_and_allocates_nothing_else :: (t: *Test) {
    calls := 0;
    counting :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
        (cast(*int) data).* += 1;
        return context.default_allocator.proc(mode, size, old_size, old_memory, context.default_allocator.data);
    }
    a: Allocator;
    a.proc = counting;
    a.data = *calls;
    push_allocator(a);
    digest := hash("hello");
    text := to_hex(digest);
    expect_equal(text.count, 64);
    expect_equal(calls, 0);
} @test
