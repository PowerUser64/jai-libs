// Frames made outside this binding, and what's known about them independently.
//
// From the reference `zstd` command-line program, v1.6.0 as packaged by Arch Linux (a separate build from the archive
// here), with the checksums from `xxhsum -H64` (xxHash 0.8):
//
//   HELLO:  printf 'Hello, zstd!' > hello.txt && zstd -19 --check hello.txt -o hello.zst
//           xxhsum -H64 hello.txt                                   -> 24ee837f0a67d96d
//   A100K:  head -c 100000 /dev/zero | tr '\0' a > a100k && zstd -3 --check a100k -o a100k.zst
//           xxhsum -H64 a100k                                       -> 57ba7e3afdfe4e2f
//   PIPE:   printf 'streamed through a pipe' | zstd -3 --no-check -c   (from a pipe, so with no content size)
//   DICT:   printf 'The quick brown fox jumps over the lazy dog. ' > rawdict
//           printf 'The quick brown fox jumps over the lazy dog. The lazy dog sleeps.' > msg
//           zstd -D rawdict -19 --check msg -o msg.zst
//   `zstd -lv` gave the window sizes.
//
// From upstream's tests/golden-decompression and tests/golden-decompression-errors in the zstd 1.6.0 release, whose
// expected results are in tests/playTests.sh: rle-first-block.zst is 1 MiB of zeros, empty-block.zst is empty, and the
// three in -errors must fail as corrupt. `xxhsum -H64` of 1 MiB of zeros is 87d2a1b6e1163ef1.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "zstd";

HELLO_HEX :: "28b52ffd240c61000048656c6c6f2c207a737464216dd9670a";
A100K_HEX :: "28b52ffda4a086010055000010616101009b8639c0022f4efefd";
PIPE_HEX :: "28b52ffd0058b9000073747265616d6564207468726f75676820612070697065";
DICT_HEX :: "28b52ffd2441950000485420736c656570732e0200310d109aea0a4d281bee";
RAW_DICTIONARY :: "The quick brown fox jumps over the lazy dog. ";

GOLDEN_RLE_FIRST_BLOCK :: "28b52ffda4000010000200100002001000020010000200100002001000020010000200100003001000f13e16e1";
GOLDEN_EMPTY_BLOCK :: "28b52ffd00001500000000";
GOLDEN_ZERO_SEQ_2B :: "28b52ffd00008500006848656c6c6f20576f726c64210a8000";

GOLDEN_ERRORS :: string.[
    "28b52ffd0000450000080002002f430bae", // off0.bin.zst
    "28b52ffd000055000072800104207e1f02aa00", // truncated_huff_state.zst
    "28b52ffd00009500006848656c6c6f20576f726c64210a80000000", // zeroSeq_extraneous.zst
];

// The frame's last four bytes, little-endian: the low half of XXH64 of the content, as RFC 8878 3.1.1 says.
trailing_checksum :: (frame: [] u8) -> u32 {
    n := frame.count;
    return (cast(u32) frame[n - 4]) | ((cast(u32) frame[n - 3]) << 8) | ((cast(u32) frame[n - 2]) << 16) | ((cast(u32) frame[n - 1]) << 24);
}

decompresses_frames_from_the_zstd_program :: (t: *Test) {
    text, error := decompress(hex(HELLO_HEX));
    defer array_free(text);
    expect_equal(error_text(error), "no error");
    expect_equal(cast(string) text, "Hello, zstd!");

    a, a_error := decompress(hex(A100K_HEX));
    defer array_free(a);
    expect_equal(a_error.kind, Zstd_Error_Kind.NONE);
    expect_equal(a.count, 100000);
    all_a := true;
    for a if it != #char "a" all_a = false;
    expect(all_a, "A100K isn't all 'a'");

    piped, piped_error := decompress(hex(PIPE_HEX));
    defer array_free(piped);
    expect_equal(piped_error.kind, Zstd_Error_Kind.NONE);
    expect_equal(cast(string) piped, "streamed through a pipe");
} @test

reads_headers_of_frames_from_the_zstd_program :: (t: *Test) {
    hello, error := frame_header(hex(HELLO_HEX));
    expect_equal(error.kind, Zstd_Error_Kind.NONE);
    expect_equal(hello.content_size, 12);
    expect_equal(hello.window_size, 12);
    expect(hello.has_checksum);
    expect(!hello.skippable);
    expect_equal(hello.dictionary_id, 0);
    expect_equal(hello.header_size, 6); // magic, descriptor, one byte of content size

    a, a_error := frame_header(hex(A100K_HEX));
    expect_equal(a_error.kind, Zstd_Error_Kind.NONE);
    expect_equal(a.content_size, 100000);
    expect_equal(a.window_size, 100000);
    expect(a.has_checksum);
    expect_equal(a.header_size, 9); // four bytes of content size

    piped, piped_error := frame_header(hex(PIPE_HEX));
    expect_equal(piped_error.kind, Zstd_Error_Kind.NONE);
    expect_equal(piped.content_size, -1);
    expect_equal(piped.window_size, 2097152);
    expect(!piped.has_checksum);

    size, size_error := frame_compressed_size(hex(HELLO_HEX));
    expect_equal(size_error.kind, Zstd_Error_Kind.NONE);
    expect_equal(size, 25);
} @test

checksums_are_xxh64s_low_half :: (t: *Test) {
    // The values from xxhsum, against the frames from the zstd program and from this binding.
    expect_equal(trailing_checksum(hex(HELLO_HEX)), 0x0a67d96d);
    expect_equal(trailing_checksum(hex(A100K_HEX)), 0xfdfe4e2f);
    expect_equal(trailing_checksum(hex(GOLDEN_RLE_FIRST_BLOCK)), 0xe1163ef1);

    ours, error := compress("Hello, zstd!", .{ level = 1, checksum = true });
    defer array_free(ours);
    expect_equal(error.kind, Zstd_Error_Kind.NONE);
    expect_equal(trailing_checksum(ours), 0x0a67d96d);

    a := NewArray(100000, u8);
    defer array_free(a);
    for *a it.* = #char "a";
    ours_a, a_error := compress(a, .{ level = 7, checksum = true });
    defer array_free(ours_a);
    expect_equal(a_error.kind, Zstd_Error_Kind.NONE);
    expect_equal(trailing_checksum(ours_a), 0xfdfe4e2f);
} @test

compresses_byte_for_byte_as_the_zstd_program_does :: (t: *Test) {
    // Same library version, same settings, so the same bytes: a check on how options reach zstd.
    hello, error := compress("Hello, zstd!", .{ level = 19, checksum = true });
    defer array_free(hello);
    expect_equal(error.kind, Zstd_Error_Kind.NONE);
    expect_equal(hello, hex(HELLO_HEX));

    a := NewArray(100000, u8);
    defer array_free(a);
    for *a it.* = #char "a";
    packed, a_error := compress(a, .{ level = 3, checksum = true });
    defer array_free(packed);
    expect_equal(a_error.kind, Zstd_Error_Kind.NONE);
    expect_equal(packed, hex(A100K_HEX));
} @test

decompresses_with_a_raw_dictionary_from_the_zstd_program :: (t: *Test) {
    frame := hex(DICT_HEX);
    header := frame_header(frame);
    expect_equal(header.content_size, 65);
    expect_equal(header.dictionary_id, 0); // raw content has no ID

    text, error := decompress(frame, dictionary = as_bytes(RAW_DICTIONARY));
    defer array_free(text);
    expect_equal(error.kind, Zstd_Error_Kind.NONE);
    expect_equal(cast(string) text, "The quick brown fox jumps over the lazy dog. The lazy dog sleeps.");

    // Without it, the frame points before its own start.
    _, missing := decompress(frame);
    expect_equal(missing.kind, Zstd_Error_Kind.CORRUPTED);

    // With other bytes of the same length, it decodes to something else, which the checksum catches.
    other := "the QUICK brown fox jumps over the lazy dog. ";
    assert(other.count == RAW_DICTIONARY.count);
    _, wrong := decompress(frame, dictionary = as_bytes(other));
    expect_equal(wrong.kind, Zstd_Error_Kind.CHECKSUM_WRONG);
} @test

decompresses_upstreams_golden_frames :: (t: *Test) {
    zeros, error := decompress(hex(GOLDEN_RLE_FIRST_BLOCK));
    defer array_free(zeros);
    expect_equal(error.kind, Zstd_Error_Kind.NONE);
    expect_equal(zeros.count, 1 << 20);
    all_zero := true;
    for zeros if it != 0 all_zero = false;
    expect(all_zero);

    empty, empty_error := decompress(hex(GOLDEN_EMPTY_BLOCK));
    expect(empty.data == null, "an empty result holds no allocation");
    expect_equal(empty_error.kind, Zstd_Error_Kind.NONE);
    expect_equal(empty.count, 0);

    hello, hello_error := decompress(hex(GOLDEN_ZERO_SEQ_2B));
    defer array_free(hello);
    expect_equal(hello_error.kind, Zstd_Error_Kind.NONE);
    expect_equal(cast(string) hello, "Hello World!\n");

    for GOLDEN_ERRORS {
        out, bad := decompress(hex(it));
        expect_equal(bad.kind, Zstd_Error_Kind.CORRUPTED, tprint("golden error frame %", it_index));
        expect_equal(bad.message, "Data corruption detected");
        expect_equal(out.count, 0);
    }
} @test

damaged_frames_fail_with_the_right_kind :: (t: *Test) {
    // The hello frame's content is stored raw, so a changed byte decodes and the checksum must catch it.
    frame := array_copy(hex(HELLO_HEX),, temp);
    frame[12] ^= 0x01;
    _, checksum := decompress(frame);
    expect_equal(checksum.kind, Zstd_Error_Kind.CHECKSUM_WRONG);
    expect_equal(error_text(checksum), "CHECKSUM_WRONG: Restored data doesn't match checksum");

    // A100K's content is one sequence; a block header saying more than there is must fail.
    damaged := array_copy(hex(A100K_HEX),, temp);
    damaged[9] = 0xff;
    _, corrupt := decompress(damaged);
    expect(corrupt.kind == .CORRUPTED || corrupt.kind == .TRUNCATED, tprint("gave %", error_text(corrupt)));

    wrong_magic := array_copy(hex(HELLO_HEX),, temp);
    wrong_magic[0] = 0x29;
    _, not_zstd := decompress(wrong_magic);
    expect_equal(not_zstd.kind, Zstd_Error_Kind.NOT_ZSTD);
    expect(!is_zstd_frame(wrong_magic));
    expect(is_zstd_frame(hex(HELLO_HEX)));

    for cut: int.[1, 4, 5, 6, 10, 21, 24] {
        _, truncated := decompress(array_view(hex(HELLO_HEX), 0, cut));
        expect_equal(truncated.kind, Zstd_Error_Kind.TRUNCATED, tprint("cut to % bytes", cut));
    }
    _, nothing := decompress(.[]);
    expect_equal(nothing.kind, Zstd_Error_Kind.TRUNCATED);

    _, short_header := frame_header(array_view(hex(A100K_HEX), 0, 6));
    expect_equal(short_header.kind, Zstd_Error_Kind.TRUNCATED);
    _, short_frame := frame_compressed_size(array_view(hex(A100K_HEX), 0, 20));
    expect_equal(short_frame.kind, Zstd_Error_Kind.TRUNCATED);
} @test

concatenated_and_skippable_frames :: (t: *Test) {
    // A skippable frame, as RFC 8878 3.1.2 lays it out: magic 0x184D2A5? little-endian, a 4-byte size, then the data.
    skippable := hex("532a4d1805000000736b697021"); // variant 3, "skip!"
    header, error := frame_header(skippable);
    expect_equal(error.kind, Zstd_Error_Kind.NONE);
    expect(header.skippable);
    expect_equal(header.content_size, 5);
    expect_equal(header.dictionary_id, 3);
    expect(is_zstd_frame(skippable));
    size := frame_compressed_size(skippable);
    expect_equal(size, 13);

    joined: [..] u8;
    defer array_free(joined);
    array_add(*joined, ..hex(HELLO_HEX));
    array_add(*joined, ..skippable);
    array_add(*joined, ..hex(PIPE_HEX));
    text, text_error := decompress(joined);
    defer array_free(text);
    expect_equal(text_error.kind, Zstd_Error_Kind.NONE);
    expect_equal(cast(string) text, "Hello, zstd!streamed through a pipe");

    // The size of the first frame says where the second starts.
    first := frame_compressed_size(joined);
    expect_equal(first, 25);
    second := frame_header(array_view(joined, first, joined.count - first));
    expect(second.skippable);
} @test
