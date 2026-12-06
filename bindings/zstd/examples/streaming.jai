// Streams generated log lines through a compressor into a .zst file, a piece at a time as a program producing them would,
// then streams the file back through a decompressor, checking each line. Writes examples/streaming.log.zst, which
// `zstd -d` also reads.
#import "Basic";
#import "File";
#import "zstd";

OUTPUT :: "examples/streaming.log.zst";
LINES :: 100000;

line :: (i: int) -> string {
    return tprint("% INFO worker-% finished job % in %ms\n", 1_700_000_000 + i, i % 8, i * 7919 % 100003, i % 250);
}

main :: () {
    c, error := open_compressor(.{ level = 6, checksum = true });
    defer close(*c);
    if error.kind {
        print("%\n", error_text(error));
        exit(1);
    }

    file, ok := file_open(OUTPUT, for_writing = true);
    if !ok {
        print("can't write %\n", OUTPUT);
        exit(1);
    }

    // Compressed bytes collect in `pending` and go to the file whenever there's a good amount.
    pending: [..] u8;
    defer array_free(pending);
    raw := 0;
    for i: 0..LINES - 1 {
        text := line(i);
        raw += text.count;
        error = feed(*c, text, *pending);
        if error.kind {
            print("%\n", error_text(error));
            exit(1);
        }
        if pending.count >= 64 * 1024 {
            file_write(*file, pending.data, pending.count);
            pending.count = 0;
        }
        reset_temporary_storage();
    }
    error = finish(*c, *pending);
    if error.kind {
        print("%\n", error_text(error));
        exit(1);
    }
    file_write(*file, pending.data, pending.count);
    file_close(*file);

    packed, read_ok := read_entire_file(OUTPUT);
    if !read_ok {
        print("can't read %\n", OUTPUT);
        exit(1);
    }
    defer free(packed);
    print("% lines, % bytes -> % bytes in %\n", LINES, raw, packed.count, OUTPUT);

    // Back again, 4 KiB of the file at a time, checking lines as they complete.
    d := open_decompressor();
    defer close(*d);
    out: [..] u8;
    defer array_free(out);
    checked := 0;
    at := 0;
    while at < packed.count {
        n := min(4096, packed.count - at);
        error = feed(*d, array_view(cast([] u8) packed, at, n), *out);
        if error.kind {
            print("%\n", error_text(error));
            exit(1);
        }
        at += n;
        // Compare whole lines, then drop them from the front of `out`.
        used := 0;
        while true {
            expected := line(checked);
            if out.count - used < expected.count break;
            got: string = ---;
            got.data = out.data + used;
            got.count = expected.count;
            if got != expected {
                print("line % differs: %", checked, got);
                exit(1);
            }
            used += expected.count;
            checked += 1;
            reset_temporary_storage();
        }
        memcpy(out.data, out.data + used, out.count - used);
        out.count -= used;
    }
    error = finish(*d);
    if error.kind {
        print("%\n", error_text(error));
        exit(1);
    }
    if checked != LINES || out.count {
        print("got % lines and % bytes extra\n", checked, out.count);
        exit(1);
    }
    print("decompressed and checked all % lines\n", checked);
}
