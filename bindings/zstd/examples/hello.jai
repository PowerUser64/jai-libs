// Compresses some generated text at a few levels, then decompresses it and checks that it came back the same.
#import "Basic";
#import "zstd";

main :: () {
    print("zstd %\n", zstd_version());

    // A few hundred log lines, which compress well.
    builder: String_Builder;
    for 1..400 print_to_builder(*builder, "2026-12-05 12:%:% GET /items/% 200 %ms\n", it / 60, it % 60, it * 7 % 101, it % 13);
    text := builder_to_string(*builder);
    defer free(text);

    for level: int.[1, 3, 9, 19] {
        packed, error := compress(text, level);
        if error.kind {
            print("%\n", error_text(error));
            exit(1);
        }
        defer array_free(packed);

        unpacked:, error = decompress(packed);
        if error.kind {
            print("%\n", error_text(error));
            exit(1);
        }
        defer array_free(unpacked);

        if cast(string) unpacked != text {
            print("level %: the round trip changed the text\n", level);
            exit(1);
        }
        print("level %: % bytes -> % bytes (%.%x)\n", level, text.count, packed.count,
              text.count / packed.count, (text.count * 10 / packed.count) % 10);
    }
}
