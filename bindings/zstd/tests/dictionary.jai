// Training dictionaries, and using them on both sides.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "zstd";

SAMPLES :: 2000;

// The JSON records, as separate strings in temporary storage.
records :: (first: int, count: int) -> [] string {
    result := NewArray(count, string,, temp);
    for *result it.* = json_record(first + it_index);
    return result;
}

trained_dictionary_shrinks_small_records :: (t: *Test) {
    mark := get_temporary_storage_mark();
    defer set_temporary_storage_mark(mark);

    dictionary, error := train_dictionary(records(0, SAMPLES), max_size = 16 * 1024);
    defer array_free(dictionary);
    expect_equal(error_text(error), "no error");
    expect(dictionary.count > 256 && dictionary.count <= 16 * 1024, tprint("% bytes", dictionary.count));
    // RFC 8878 section 5: a dictionary starts with the magic number 0xEC30A437, little-endian, then its ID.
    expect_equal(array_view(dictionary, 0, 4), u8.[0x37, 0xa4, 0x30, 0xec]);
    id := dictionary_id(dictionary);
    expect(id != 0);
    expect_equal(id, (cast(u32) dictionary[4]) | ((cast(u32) dictionary[5]) << 8) | ((cast(u32) dictionary[6]) << 16) | ((cast(u32) dictionary[7]) << 24));

    // Records it wasn't trained on.
    with, with_error := open_compressor(.{ level = 3, dictionary = dictionary });
    defer close(*with);
    expect_equal(with_error.kind, Zstd_Error_Kind.NONE);
    without := open_compressor(.{ level = 3 });
    defer close(*without);
    d, d_error := open_decompressor(dictionary);
    defer close(*d);
    expect_equal(d_error.kind, Zstd_Error_Kind.NONE);

    plain_total, with_total, raw_total := 0, 0, 0;
    for records(SAMPLES, 200) {
        small := compress(*with, it,, temp);
        plain := compress(*without, it,, temp);
        raw_total += it.count;
        with_total += small.count;
        plain_total += plain.count;

        header := frame_header(small);
        expect_equal(header.dictionary_id, id);
        back, back_error := decompress(*d, small,, temp);
        expect_equal(back_error.kind, Zstd_Error_Kind.NONE);
        expect(cast(string) back == it);
    }
    log(t, "200 records: % bytes raw, % compressed alone, % with a % byte dictionary", raw_total, plain_total, with_total, dictionary.count);
    // Alone, a record of about 150 bytes barely compresses. With the dictionary it should take well under half.
    expect(plain_total > raw_total * 8 / 10, tprint("% from %", plain_total, raw_total));
    expect(with_total * 2 < plain_total, tprint("with a dictionary %, without %", with_total, plain_total));

    // The one-shot procedures take the dictionary too.
    one := compress(json_record(99999), .{ dictionary = dictionary },, temp);
    back := decompress(one, dictionary = dictionary,, temp);
    expect(cast(string) back == json_record(99999));
} @test

wrong_or_missing_dictionary_fails :: (t: *Test) {
    mark := get_temporary_storage_mark();
    defer set_temporary_storage_mark(mark);

    right := train_dictionary(records(0, SAMPLES), max_size = 8192,, temp);
    lines: [..] string;
    lines.allocator = temp;
    text := log_lines(3000,, temp);
    for split(text, "\n",, temp) if it.count array_add(*lines, it);
    wrong, error := train_dictionary(lines, max_size = 8192,, temp);
    expect_equal(error.kind, Zstd_Error_Kind.NONE);
    expect(dictionary_id(right) != dictionary_id(wrong));

    frame := compress(json_record(5), .{ dictionary = right },, temp);

    _, missing := decompress(frame);
    expect_equal(missing.kind, Zstd_Error_Kind.DICTIONARY_WRONG);
    expect_equal(error_text(missing), "DICTIONARY_WRONG: Dictionary mismatch");
    _, mismatched := decompress(frame, dictionary = wrong);
    expect_equal(mismatched.kind, Zstd_Error_Kind.DICTIONARY_WRONG);
    back, fine := decompress(frame, dictionary = right,, temp);
    expect_equal(fine.kind, Zstd_Error_Kind.NONE);
    expect(cast(string) back == json_record(5));

    // A damaged dictionary is refused when it's loaded, on either side.
    damaged := array_copy(right,, temp);
    for 8..damaged.count - 1 damaged[it] = 0xff;
    _, c_error := open_compressor(.{ dictionary = damaged });
    expect_equal(c_error.kind, Zstd_Error_Kind.DICTIONARY_CORRUPTED);
    _, d_error := open_decompressor(damaged);
    expect_equal(error_text(d_error), "DICTIONARY_CORRUPTED: Dictionary is corrupted");
} @test

training_needs_enough_samples :: (t: *Test) {
    _, few := train_dictionary(string.["{\"a\":1}", "{\"a\":2}"]);
    expect_equal(error_text(few), "DICTIONARY_CREATION_FAILED: Src size is incorrect");

    _, none := train_dictionary(string.[]);
    expect_equal(none.kind, Zstd_Error_Kind.DICTIONARY_CREATION_FAILED);
    _, small := train_dictionary(records(0, 10), max_size = 10);
    expect_equal(small.kind, Zstd_Error_Kind.INVALID_PARAMETER);

    expect_equal(dictionary_id(cast([] u8) "not a dictionary"), 0);
} @test
