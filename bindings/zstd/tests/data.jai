// Helpers shared by the tests: test data, made here rather than committed.
#import "Basic";

// Bytes from lower-case hex, in temporary storage.
hex :: (text: string) -> [] u8 {
    assert(text.count % 2 == 0, "odd-length hex");
    digit :: (c: u8) -> u8 {
        if c >= #char "0" && c <= #char "9" return c - #char "0";
        if c >= #char "a" && c <= #char "f" return c - #char "a" + 10;
        assert(false, "not a lower-case hex digit: %", c);
        return 0;
    }
    bytes := NewArray(text.count / 2, u8,, temp);
    for *bytes it.* = (digit(text[it_index * 2]) << 4) | digit(text[it_index * 2 + 1]);
    return bytes;
}

// Text that compresses about as well as a log file: `count` lines with varying numbers. From `context.allocator`.
log_lines :: (count: int, seed: u32 = 1) -> string {
    state := seed;
    builder: String_Builder;
    VERBS :: string.["GET", "POST", "PUT", "DELETE"];
    for 1..count {
        state = state * 1664525 + 1013904223;
        print_to_builder(*builder, "2026-12-05T%:%:% % /api/items/% % %ms\n", (state >> 8) % 24, (state >> 12) % 60, (state >> 16) % 60,
                         VERBS[(state >> 20) % 4], (state >> 4) % 10000, ifx (state >> 24) % 10 then 200 else 404, (state >> 6) % 500);
    }
    return builder_to_string(*builder);
}

// `count` bytes that don't compress at all. From `context.allocator`.
noise :: (count: int, seed: u64 = 7) -> [] u8 {
    state := seed;
    bytes := NewArray(count, u8);
    for *bytes {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17; // xorshift64
        it.* = cast,no_check(u8) state;
    }
    return bytes;
}

// A small JSON record, as a service might store millions of: the dictionary tests' samples. In temporary storage.
json_record :: (i: int) -> string {
    NAMES :: string.["alice", "bob", "carol", "dave", "erin", "frank", "grace", "heidi"];
    CITIES :: string.["Lisbon", "Oslo", "Nairobi", "Lima", "Osaka", "Quebec"];
    return tprint("{\"id\":%,\"user\":\"%\",\"email\":\"%@example.com\",\"city\":\"%\",\"active\":%,\"roles\":[\"reader\"%],\"score\":%}",
                  i, NAMES[i % NAMES.count], NAMES[(i * 3) % NAMES.count], CITIES[(i * 5) % CITIES.count],
                  ifx i % 3 then "true" else "false", ifx i % 4 == 0 then ",\"writer\"" else "", (i * 37) % 1000);
}

as_bytes :: (text: string) -> [] u8 {
    return cast([] u8) text;
}
