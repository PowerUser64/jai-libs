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

// Levels 18 and 19 give different frames only above 16 KiB (below it zstd's table has the same parameters for both), so
// this input is 16602 bytes. From the zstd program, as above:
//   python3 -I gen.py 560 > records.txt        # the same lines as `records` below
//   zstd -19 --check records.txt -o r19.zst    # 2897 bytes, RECORDS_19_HEX
//   zstd -18 --check records.txt -o r18.zst    # 2903 bytes
//   xxhsum -H64 records.txt                    -> 2c92b7d046d13466
// where gen.py repeats x = (x * 1103515245 + 12345) % 2^31 from x = 1 and prints, for each line i from 0,
// "record %d: value %d tag %s\n" % (i, (x >> 16) % 1000, "abcdefgh"[(x >> 8) % 8] * ((x >> 4) % 5 + 1)).
RECORDS_19_HEX :: "28b52ffd64da3f1d5a001aa14412188037951cc818acffdfdf8281b94372ef8a88f4a94087290c3001180116019d4c540f431b769e310c43a1c21494e3a6e6329041b18d457926500eff629f5f448f2988e6a5d3cf29b42da4851ff65e610c9a3495908264f1aa5452324d25c90d92044d9081a098081a076ddc2011195476411269612148f33f734aeef8c3b7b46f83ff76eb21c2159f2047612289b9dc13423a4173c86d3695614a5d33e28d884266a95a09994299845f12218244e0bf98108b4c17f71c41a2d1336459cc159786e8ed8e8ce2d5237af1320cddce61976906976f4c192a0e45432df196ac679d5167d15fe1a1436a094a98f274643f1608163b0706e5dbccb89229567b1295c8f9ddc8b5882f7ce11818188ce413626daf0ac1ce1452810295a003070ec4fc60da5c95a038389085132448a01ab0cc034a23601100080a101028a060380507060840e0808200428101020628704040ab6786a37bbed95846f3294cf82f0b1eb9446621126ed9c66e28d5268b11c9df207a68621823314122c839da4638639f63522816224cdc128f63e42ddc9ad59f53f41c21fb0afe1b3c53e9e451b3dba75d28bb065753d4f911ba8f9cd7542cfc38d8d2dcb45c65288d8b207194c071e7666348b609d9dbb790b3b22da88d2c6c21bb642cd13ea1cd9a5f6d1b357aaa54ab8326eec33c99b030122621c2821df6b6c067860599854d610c12c2dedf8df942ae685cf2e5535ee53ea113081ff1c732231a35626e0d831d0f47f3a6158d1486d38bae91198a584244968a0c29b2c542323241e60f7a222ca18890c43137e666505d484ca14f08b16e2a46e14279383c5b51bfa6a75946be2258be17c1541ed290a8a4ae56c71821b62a68f5c31a7855a20961d22fe4de9a69d55195a996543aa8330bb5c4045b243442831cca357466a82c944185ce1c42c7fde9990591ab8acffc892a9cefc8bed0c7e12c79cd7061329ec59cf74c68679f71636349b30833229798117244c23c44c4125c118522dde49d84e320d4831313bc444c110e47481bcc1879d0130a3e444cb7e7e3a08b1b139ec2f65973e5c69965c89c08f6253e65a55147b9bb8bb62cd98e6b63aa68ca9dfc36a465218304d93119258390328684f8602067fc3f6365f18891e38e0fc1551b37853a8c327af511c514f1f29084b1665ef142b1a229b90ae2c8079a9b2f24702642d081b334b01403bf4019055a4260f4af747e11c9f1cd7c919e22ffe07da7de8797bf64c62232e4c404f3db9bb1946257c2ae6da945b63f2b2c873f78974fccd431e936f541d48d6eca46b90a45ad24d4f3d28f61cb99c131ddd227a333ee132d5d60ff396622738cc422c8f734bc9cbfcd0dcd330ab388ffc83223f21d7210b1fca02414755993640972981fdc20136c52aa08d61c1c42c32dc19d06b70ae61782237ec518c883ccdbf9e1f517f2c15dfac2c3173e131cb1cc666236e3b9b8f34db9e950410d33efd2f0889812ab4cb4c8ae50c8988429913848e5113311bfc419110d810ee91b953286b2684c149a86a8fa7b18e3e8e46df8bfddaaa67b796ed0e40937505e83e0a6b448435a85eb91b6afd86eab4ab59e0995fb8cf8f052a18483225b74d99f7fb0428aef048a68e5acd6643510738c27c256e33a018497a8c36072e6ef7f06d3b7081a180933691cdf2320402018b45d8c410828220da37a9803e2f2dad4b8bc7e0f6d80b7de284ed71384f36b8e88f689bc94e22bfc7c8f2f1b190894bc82ad30a968c9c28c22eee5cd2287166293e4830569ec7af3da264f270255a5e9635fe1cdd87e4d97eee00296941d34d582d6385736da9d0d07e191c67c519d9b688529472b6659ab1f5fa1a1aa1a435a7a9523d2c5f3b2430c3442ecc285d1ddf3b33258a1e71d5fc9b6c47a88363684ffb95e2d7fbe3e686a6849c05f496ad902c86a754fe64eb1a0ab3d04ab05ef95ee4fc618f5b5804f052190de21778bdc550ae058cafb161d4dc2fe011393d9b8ae29619ac909bc05e74e0f8c9ed44a36e25b2e8a8c576b8dfbf7462b147cabd45648f0c97546f8c7e2588a3ec7d67e4be975a27c3d20ab57507d0f8981007f71140dbd042f419c715e9e1004a09b25074d142fd47da14f7fca6427af2373274cb4f82860e8dc0b4863a09fddfce6dc4f4c8802f53d84d253ecfe8534efd0e7f5e1918916832a0ccda907f8323adf25f1d93ed97762781cb2d0cab87a265433976d34148e43454a68272d3f40380288c3c0a73c3e37428442354c04ba50dc77f5e9e96d5604f70f50f143e7c23ad3404d94603e94183c449f169c0780a15ddafa15421aa9455dc382f547550f65888565cbdbea130bccb795b698c074db466f6c8266629d2c24990c802c0685a299988988680fc4e7cd00e7b6fc4e1c60b98762c77973b525b6d3e7b4b6f69b7e82ef645ef3e1d5c62f80009c123fa4a88d48454a0c8bfc6102bd4b46428fb38c45fe873ab1ed8b9848d2e56faaf2e26fa02e73b22aecf8a436393cb2d5eac18b206e430fc0b034beca9a99b88ca537d0971a7880af26495e0aaa65228521f3710969c8f7921a3a7621c213afa2747f722e21ec9712046047dc78f9f7762cbe57f6ccdaa705608f0d5cdbcf510c54b328af77211f6f746347d31e432a0d544f1ef81161cfe97c9a69012a14827e84baa868215870809f50e4f602886f62070f7b563affdb166b5a499ff64a3f835edaa9aafc85f8222f6d074066c0120fa3896ea543aa0ed834383d472cb84a013f371fa311371fe63ef995255daf7ab8f794728941c4f3a2ebc26fb81d33a1c74a45f2a12c164d0b89fe5b8f8e6f2abfccd1b0a60e5f74a3c48bdde08b9d088b0302d381865ea41217047cb3f658670de9ebb6bf777c1398b0a3d9407543dd0ebfb9847fd0ca71f9afb9a99a732d4ae161257eb48b04ef384320cd52197f62d4c173adfb737b23ab79783dc085b1172eb5d99a7428c755ed968a7985b007ae08f3d7c38574b7568d4174a30f800c2b1289dff7ee21e1ad210dc500fea95795c06107d7d45f036aa472bd9026870238fa7b61b91b96d999808d4d43aca03f878c468e370b61b66cb058694d003f6af4192f1d16bdd98fe25983ee3f51140a9770f4f7bdbbef800e85a01ff5eba33c9a10dec2711aa9044eaa7907f38d371a971509a32c77418c3ac0bbec5e12a0a1905fd6a18176c96542f8472c5300de7904874c2b4fb3c07d716312b140a4e001721f2643d25de860308f38bde29060d3acacfc5e0abb235b6e306a634cde81cd334fb8159f012e01d82b61a96060eb183128d78171ccc2dc54eddc146f8fd794f402a36151d384b32b8a4f2ec1bbde2d7a3bcdcaa9762ede8fcae9057272f911b85094406a69b8010cb372a79b83a4bd4945ab89cd3937e16230e0dce1091d402fc1f624866ac75fe79b24067ce59b185401b8fa9b1627050a882f05402040a527716468cfd0bf10c22f7661a6a72d2e94e2ee31f3797620ef8d3b9e659681697108d0ea500578b5254c2c8ee9e33a807e675426d76ae8f8aed3c8294007f006520d1d823b11aa196e4628a02b988102119897f1f0f0f662d2341c5aa003b8cb8fc224b3b7be60d6f383d0bdd16018733b741efd95753ab198a960aa9cbb4c62c51d0370d21f9a0a843ed2d448034e2f163c0920ef5c6b141b28f2ba37f8f8ad7c608b9d6671beb291ce74038868b0ee78caf437a2ec5d3508d9beeb6ebba5a0ced0391c9eb74f1ac7dee77b73df1692162464d2718aa650d63679a42fb29515d2d36b772584352f06009d3e836e5c7a18b8522b0704ae45784e83783318b83c519b651234f0cfe1bb10ac067eb44add5b7c4c71ccd110c4bfd0ac47105389001afd7de6c1781ff940b66caf5d72333cc38d5018b48a769682341c3c37df1e002318c791a042bb9d1aa6673b8013f41caf572d1e574c727582717c6c50b7d1a4681904d432c281bcb024d1054dd142a0f7c8a224a4efc1f4826a512c3c646fd5c75202fb2aa41e828adf125c45ded86fdce9f5855f2a8877da01080d9a32010bac0205f85358615d46a3395d016634d146";

records :: () -> string {
    builder: String_Builder;
    builder.allocator = temp;
    x: u64 = 1;
    for i: 0..559 {
        x = (x * 1103515245 + 12345) % 2147483648;
        tag := "abcdefgh"[(x >> 8) % 8];
        print_to_builder(*builder, "record %: value % tag ", i, (x >> 16) % 1000);
        for 1..(x >> 4) % 5 + 1 append(*builder, tag);
        append(*builder, "\n");
    }
    return builder_to_string(*builder,, temp);
}

compresses_at_level_19_as_the_zstd_program_does :: (t: *Test) {
    text := records();
    expect_equal(text.count, 16602);
    nineteen, error := compress(text, .{ level = 19, checksum = true });
    defer array_free(nineteen);
    expect_equal(error.kind, Zstd_Error_Kind.NONE);
    expect_equal(nineteen.count, 2897);
    expect_equal(nineteen, hex(RECORDS_19_HEX));
    expect_equal(trailing_checksum(nineteen), 0x46d13466); // low half of xxhsum's
    // Level 18 differs, as the program's 2903 bytes show: so the level really reaches zstd.
    eighteen := compress(text, .{ level = 18, checksum = true });
    defer array_free(eighteen);
    expect_equal(eighteen.count, 2903);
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
