// UTF-16 and 8-bit string helpers, checked against hand-encoded units.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "vst3";

writes_utf16_with_a_terminator :: (t: *Test) {
    name: Vst3.String128;
    for *name it.* = 0xAAAA;
    expect(write_utf16(name, "Gain"));
    expect_equal(name[0], #char "G");
    expect_equal(name[3], #char "n");
    expect_equal(name[4], 0);
    expect_equal(name[127], 0); // the rest is zeroed
    expect_equal(read_utf16(name,, temp), "Gain");
} @test

encodes_beyond_ascii :: (t: *Test) {
    name: Vst3.String128;
    expect(write_utf16(name, "é€𝄞")); // U+00E9, U+20AC, U+1D11E
    expect_equal(name[0], 0x00E9);
    expect_equal(name[1], 0x20AC);
    expect_equal(name[2], 0xD834);
    expect_equal(name[3], 0xDD1E);
    expect_equal(name[4], 0);
    expect_equal(read_utf16(name,, temp), "é€𝄞");
} @test

truncates_at_a_character :: (t: *Test) {
    name: Vst3.String128;
    long: [200] u8;
    for *long it.* = #char "a";
    expect(!write_utf16(name, cast(string) long));
    expect_equal(name[126], #char "a");
    expect_equal(name[127], 0);

    // 126 letters and a surrogate pair: the pair doesn't fit in the one unit left before the terminator.
    text := tprint("%𝄞", slice(cast(string) long, 0, 126));
    expect(!write_utf16(name, text));
    expect_equal(name[125], #char "a");
    expect_equal(name[126], 0);
    expect_equal(read_utf16(name,, temp).count, 126);

    exact := slice(cast(string) long, 0, 127);
    expect(write_utf16(name, exact));
    expect_equal(name[127], 0);

    empty: [0] u16;
    expect(write_utf16(empty, ""));
    expect(!write_utf16(empty, "a"));
} @test

replaces_invalid_input :: (t: *Test) {
    units: [8] u16;
    bad := "a\xFFb\xE2\x82"; // a stray byte, then a three-byte character cut short
    expect(write_utf16(units, bad));
    expect_equal(units[0], #char "a");
    expect_equal(units[1], 0xFFFD);
    expect_equal(units[2], #char "b");
    expect_equal(units[3], 0xFFFD);

    lone := u16.[#char "x", 0xD800, #char "y", 0xDC00, 0];
    expect_equal(read_utf16(lone,, temp), "x\xEF\xBF\xBDy\xEF\xBF\xBD");
} @test

converts_for_tchar_pointers :: (t: *Test) {
    units := to_utf16("Pan 𝄞",, temp);
    expect_equal(units.count, 6);
    expect_equal(units.data[6], 0); // terminated past the count
    expect_equal(read_utf16(units.data,, temp), "Pan 𝄞");
    expect_equal(read_utf16(cast(*u16) null,, temp), "");
} @test

writes_8_bit_names :: (t: *Test) {
    info: Vst3.PClassInfo;
    expect(write_c_string(info.name, "My Gain"));
    expect_equal(read_c_string(info.name), "My Gain");
    expect_equal(info.name[7], 0);

    small: [4] u8;
    expect(write_c_string(small, "aé")); // 3 bytes and the terminator
    expect(!write_c_string(small, "abé")); // é would be split: cut before it
    expect_equal(read_c_string(small), "ab");
    expect(!write_c_string(small, "abcdef"));
    expect_equal(read_c_string(small), "abc");
} @test
