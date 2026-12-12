// The wrapper's own promises: round trips, options, streaming, limits, errors, cleanup and memory.
#import "Basic";
#import "String";
#import "Math";
#import "Extensions/Testing";
#import "zstd";
C :: #import "zstd/c";

version_and_levels :: (t: *Test) {
    expect_equal(zstd_version(), "1.6.0");
    expect_equal(zstd_version(), tprint("%.%.%", C.ZSTD_VERSION_MAJOR, C.ZSTD_VERSION_MINOR, C.ZSTD_VERSION_RELEASE));
    expect_equal(zstd_max_level(), 22);
    expect_equal(zstd_min_level(), -(1 << 17)); // ZSTD_TARGETLENGTH_MAX, as zstd.h documents
    expect_equal(ZSTD_DEFAULT_LEVEL, C.ZSTD_CLEVEL_DEFAULT);
    // ZSTD_COMPRESSBOUND in zstd.h: size + size/256 + (128 KiB - size) / 2048 below 128 KiB.
    expect_equal(compress_bound(0), 64);
    expect_equal(compress_bound(1000), 1000 + 3 + (131072 - 1000) / 2048);
    expect_equal(compress_bound(1 << 20), (1 << 20) + (1 << 12));
} @test

round_trips_at_every_kind_of_level :: (t: *Test) {
    text := log_lines(2000);
    defer free(text);
    random := noise(50000);
    defer array_free(random);

    previous := -1;
    for level: int.[-50, -1, 1, 3, 9, 19, 22] {
        packed, error := compress(text, level);
        defer array_free(packed);
        expect_equal(error.kind, Zstd_Error_Kind.NONE, tprint("level %", level));
        unpacked, unpack_error := decompress(packed);
        defer array_free(unpacked);
        expect_equal(unpack_error.kind, Zstd_Error_Kind.NONE);
        expect(cast(string) unpacked == text, tprint("level % changed the text", level));
        // Negative levels skip most of the work, and so most of the gain.
        expect(packed.count < ifx level > 0 then text.count / 3 else text.count, tprint("level %: % bytes from %", level, packed.count, text.count));
        if level >= 1 && level <= 19 {
            // Not strictly promised, but true of text like this: higher levels don't do worse by much.
            expect(previous < 0 || packed.count <= previous + previous / 20, tprint("level % gave %, more than %", level, packed.count, previous));
            previous = packed.count;
        }
        header := frame_header(packed);
        expect_equal(header.content_size, text.count);
    }

    // Random bytes don't compress; zstd stores them, and stays within the bound.
    packed, error := compress(random, 19);
    defer array_free(packed);
    expect_equal(error.kind, Zstd_Error_Kind.NONE);
    expect(packed.count >= random.count && packed.count <= compress_bound(random.count));
    unpacked := decompress(packed);
    defer array_free(unpacked);
    expect_equal(unpacked, random);

    // Nothing in, an empty frame out, and back.
    empty, empty_error := compress("");
    defer array_free(empty);
    expect_equal(empty_error.kind, Zstd_Error_Kind.NONE);
    expect(empty.count > 0 && is_zstd_frame(empty));
    expect_equal(frame_header(empty).content_size, 0);
    back, back_error := decompress(empty);
    expect_equal(back_error.kind, Zstd_Error_Kind.NONE);
    expect_equal(back.count, 0);
} @test

options_reach_the_frame :: (t: *Test) {
    text := log_lines(300);
    defer free(text);

    plain, error := compress(text, .{ content_size = false });
    defer array_free(plain);
    expect_equal(error.kind, Zstd_Error_Kind.NONE);
    expect_equal(frame_header(plain).content_size, -1);
    expect(!frame_header(plain).has_checksum);

    checked := compress(text, .{ checksum = true, level = 5 });
    defer array_free(checked);
    expect(frame_header(checked).has_checksum);
    expect_equal(checked.count, compress(text, .{ level = 5 },, temp).count + 4);

    windowed := compress(text, .{ window_log = 10, strategy = .BTULTRA2, long_distance_matching = true, level = 19, target_block_size = 2048 });
    defer array_free(windowed);
    expect_equal(frame_header(windowed).window_size, min(1024, text.count));
    back := decompress(windowed);
    defer array_free(back);
    expect(cast(string) back == text);

    tuned := compress(text, .{ hash_log = 12, chain_log = 12, search_log = 3, min_match = 5, target_length = 16, strategy = .LAZY2 });
    defer array_free(tuned);
    back_tuned := decompress(tuned);
    defer array_free(back_tuned);
    expect(cast(string) back_tuned == text);
} @test

bad_options_are_errors :: (t: *Test) {
    for options: Zstd_Options.[.{ window_log = 5 }, .{ window_log = 40 }, .{ hash_log = 99 }, .{ min_match = 1 }, .{ strategy = cast(Zstd_Strategy) 42 }] {
        c, error := open_compressor(options);
        defer close(*c);
        expect_equal(error.kind, Zstd_Error_Kind.INVALID_PARAMETER, tprint("options %", it_index));
        expect(c.handle == null);
        expect(contains(error.message, "Parameter"), error.message);
        packed, packed_error := compress("x", options);
        expect_equal(packed_error.kind, Zstd_Error_Kind.INVALID_PARAMETER);
        expect_equal(packed.count, 0);
    }
    _, huge := open_compressor(.{ window_log = 1 << 40 });
    expect_equal(huge.kind, Zstd_Error_Kind.INVALID_PARAMETER);

    _, damaged_dictionary := open_compressor(.{ dictionary = .[0x37, 0xa4, 0x30, 0xec, 1, 2, 3, 4, 5, 6, 7, 8] });
    expect_equal(damaged_dictionary.kind, Zstd_Error_Kind.DICTIONARY_CORRUPTED);

    _, bad_window := open_decompressor(window_log_max = 64);
    expect_equal(bad_window.kind, Zstd_Error_Kind.INVALID_PARAMETER);
    _, bad_max := open_decompressor(max_size = -1);
    expect_equal(bad_max.kind, Zstd_Error_Kind.INVALID_PARAMETER);
} @test

reused_compressor_matches_one_shot :: (t: *Test) {
    c, error := open_compressor(.{ level = 9, checksum = true });
    defer close(*c);
    expect_equal(error.kind, Zstd_Error_Kind.NONE);
    for seed: 1..4 {
        text := log_lines(100 * seed, cast(u32) seed);
        defer free(text);
        reused := compress(*c, text);
        defer array_free(reused);
        fresh := compress(text, .{ level = 9, checksum = true });
        defer array_free(fresh);
        expect_equal(reused, fresh);
    }
} @test

streams_compression_in_pieces :: (t: *Test) {
    text := log_lines(5000);
    defer free(text);

    c, error := open_compressor(.{ level = 4, checksum = true });
    defer close(*c);
    expect_equal(pledge_content_size(*c, text.count).kind, Zstd_Error_Kind.NONE);
    out: [..] u8;
    defer array_free(out);
    at := 0;
    piece := 1;
    while at < text.count {
        n := min(piece, text.count - at);
        expect_equal(feed(*c, slice(text, at, n), *out).kind, Zstd_Error_Kind.NONE);
        at += n;
        piece = piece * 3 + 1;
        if piece > 3000 {
            expect_equal(flush(*c, *out).kind, Zstd_Error_Kind.NONE);
            piece = 1;
        }
    }
    expect_equal(finish(*c, *out).kind, Zstd_Error_Kind.NONE);

    header := frame_header(out);
    expect_equal(header.content_size, text.count);
    expect(header.has_checksum);
    expect_equal(frame_compressed_size(out), out.count);
    back := decompress(out);
    defer array_free(back);
    expect(cast(string) back == text);

    // A second frame from the same compressor, appended to the first.
    expect_equal(feed(*c, "and another", *out).kind, Zstd_Error_Kind.NONE);
    expect_equal(finish(*c, *out).kind, Zstd_Error_Kind.NONE);
    both := decompress(out);
    defer array_free(both);
    expect(cast(string) both == join(text, "and another",, temp));
} @test

flush_makes_everything_so_far_decodable :: (t: *Test) {
    c := open_compressor();
    defer close(*c);
    d := open_decompressor();
    defer close(*d);
    sent: [..] u8;
    defer array_free(sent);
    received: [..] u8;
    defer array_free(received);

    for message: string.["first message; ", "second message; ", "third"] {
        before := sent.count;
        expect_equal(feed(*c, message, *sent).kind, Zstd_Error_Kind.NONE);
        expect_equal(flush(*c, *sent).kind, Zstd_Error_Kind.NONE);
        expect_equal(feed(*d, array_view(sent, before, sent.count - before), *received).kind, Zstd_Error_Kind.NONE);
        expect(ends_with(cast(string) received, message), tprint("after flushing %, got \"%\"", message, cast(string) received));
    }
    // The frame isn't over, so the decompressor knows it was cut short.
    expect_equal(finish(*d).kind, Zstd_Error_Kind.TRUNCATED);
} @test

pledged_size_must_match :: (t: *Test) {
    c := open_compressor();
    defer close(*c);
    out: [..] u8;
    defer array_free(out);
    expect_equal(pledge_content_size(*c, 10).kind, Zstd_Error_Kind.NONE);
    error := feed(*c, "only seven", *out); // ten, in fact; then more
    if !error.kind error = feed(*c, "!", *out);
    if !error.kind error = finish(*c, *out);
    expect_equal(error.kind, Zstd_Error_Kind.SOURCE_SIZE_WRONG);
    expect_equal(pledge_content_size(*c, -1).kind, Zstd_Error_Kind.INVALID_PARAMETER);

    // The compressor starts afresh after the error.
    out.count = 0;
    expect_equal(feed(*c, "fine", *out).kind, Zstd_Error_Kind.NONE);
    expect_equal(finish(*c, *out).kind, Zstd_Error_Kind.NONE);
    back := decompress(out);
    defer array_free(back);
    expect_equal(cast(string) back, "fine");
} @test

compress_refuses_to_drop_a_stream :: (t: *Test) {
    c := open_compressor();
    defer close(*c);
    out: [..] u8;
    defer array_free(out);
    expect_equal(feed(*c, "in progress", *out).kind, Zstd_Error_Kind.NONE);
    packed, error := compress(*c, "something else");
    expect_equal(error.kind, Zstd_Error_Kind.OTHER);
    expect_equal(packed.count, 0);
    expect_equal(pledge_content_size(*c, 5).kind, Zstd_Error_Kind.OTHER);
    expect_equal(finish(*c, *out).kind, Zstd_Error_Kind.NONE);
    whole := compress(*c, "something else");
    defer array_free(whole);
    expect(whole.count > 0);
} @test

streams_decompression_in_pieces :: (t: *Test) {
    text := log_lines(4000);
    defer free(text);
    packed := compress(text, .{ checksum = true });
    defer array_free(packed);

    d, error := open_decompressor();
    defer close(*d);
    for piece: int.[1, 7, 1000, 100000] {
        out: [..] u8;
        defer array_free(out);
        at := 0;
        while at < packed.count {
            n := min(piece, packed.count - at);
            expect_equal(feed(*d, array_view(packed, at, n), *out).kind, Zstd_Error_Kind.NONE);
            at += n;
        }
        expect_equal(finish(*d).kind, Zstd_Error_Kind.NONE);
        expect(cast(string) out == text, tprint("in pieces of %", piece));
    }

    // Cut short, finish says so, and the next stream starts clean.
    out: [..] u8;
    defer array_free(out);
    expect_equal(feed(*d, array_view(packed, 0, packed.count - 1), *out).kind, Zstd_Error_Kind.NONE);
    expect_equal(finish(*d).kind, Zstd_Error_Kind.TRUNCATED);
    expect_equal(finish(*d).kind, Zstd_Error_Kind.TRUNCATED); // nothing fed since
    out.count = 0;
    expect_equal(feed(*d, packed, *out).kind, Zstd_Error_Kind.NONE);
    expect_equal(finish(*d).kind, Zstd_Error_Kind.NONE);
    expect(cast(string) out == text);
} @test

limits_protect_memory :: (t: *Test) {
    zeros := NewArray(1 << 20, u8);
    defer array_free(zeros);
    bomb := compress(zeros, 19);
    defer array_free(bomb);
    expect(bomb.count < 1000);

    out, error := decompress(bomb, max_size = 100000);
    expect_equal(error.kind, Zstd_Error_Kind.TOO_LARGE);
    expect_equal(out.count, 0);
    exact, exact_error := decompress(bomb, max_size = 1 << 20);
    defer array_free(exact);
    expect_equal(exact_error.kind, Zstd_Error_Kind.NONE);
    expect_equal(exact.count, 1 << 20);

    // A frame wanting a 256 MiB window, refused by default, accepted when allowed.
    // Streamed, as a one-shot compressor would shrink the window to fit the input.
    c := open_compressor(.{ window_log = 28 });
    defer close(*c);
    big_window: [..] u8;
    defer array_free(big_window);
    expect_equal(feed(*c, "tiny", *big_window).kind, Zstd_Error_Kind.NONE);
    expect_equal(finish(*c, *big_window).kind, Zstd_Error_Kind.NONE);
    expect_equal(frame_header(big_window).window_size, 1 << 28);
    d := open_decompressor();
    defer close(*d);
    sink: [..] u8;
    defer array_free(sink);
    refused := feed(*d, big_window, *sink);
    expect_equal(refused.kind, Zstd_Error_Kind.WINDOW_TOO_LARGE);
    allowing := open_decompressor(window_log_max = 28);
    defer close(*allowing);
    allowed, allowed_error := decompress(*allowing, big_window);
    defer array_free(allowed);
    expect_equal(allowed_error.kind, Zstd_Error_Kind.NONE);
    expect_equal(cast(string) allowed, "tiny");
} @test

zero_values_fail_clearly_and_close_twice :: (t: *Test) {
    c: Zstd_Compressor;
    out: [..] u8;
    packed, error := compress(*c, "x");
    expect_equal(error.kind, Zstd_Error_Kind.NOT_OPEN);
    expect_equal(packed.count, 0);
    expect_equal(feed(*c, "x", *out).kind, Zstd_Error_Kind.NOT_OPEN);
    expect_equal(flush(*c, *out).kind, Zstd_Error_Kind.NOT_OPEN);
    expect_equal(finish(*c, *out).kind, Zstd_Error_Kind.NOT_OPEN);
    expect_equal(pledge_content_size(*c, 1).kind, Zstd_Error_Kind.NOT_OPEN);
    expect_equal(out.count, 0);
    close(*c);
    close(*c);

    d: Zstd_Decompressor;
    _, d_error := decompress(*d, hex(HELLO_HEX));
    expect_equal(d_error.kind, Zstd_Error_Kind.NOT_OPEN);
    expect_equal(feed(*d, hex(HELLO_HEX), *out).kind, Zstd_Error_Kind.NOT_OPEN);
    expect_equal(finish(*d).kind, Zstd_Error_Kind.NOT_OPEN);
    close(*d);
    close(*d);

    opened := open_compressor();
    close(*opened);
    expect(opened.handle == null);
    close(*opened);
    _, closed_error := compress(*opened, "x");
    expect_equal(closed_error.kind, Zstd_Error_Kind.NOT_OPEN);
    expect(begins_with(error_text(closed_error), "NOT_OPEN: zstd.compress: "));

    opened_d := open_decompressor();
    close(*opened_d);
    close(*opened_d);
    expect_equal(finish(*opened_d).kind, Zstd_Error_Kind.NOT_OPEN);

    // The zero header and error are well-defined too.
    expect_equal(Zstd_Frame_Header.{}.content_size, -1);
    expect_equal(error_text(.{}), "no error");
} @test

results_use_the_context_allocator :: (t: *Test) {
    text := log_lines(50);
    defer free(text);

    counter: Counting;
    counter.parent = context.allocator;
    packed, back: [] u8;
    {
        push_allocator(.{ proc = counting_proc, data = *counter });
        packed = compress(text);
        back = decompress(packed);
    }
    expect(cast(string) back == text);
    expect(counter.live >= 2, tprint("% live allocations", counter.live));

    // Freed under the same allocator, nothing is left.
    {
        push_allocator(.{ proc = counting_proc, data = *counter });
        array_free(packed);
        array_free(back);
    }
    expect_equal(counter.live, 0);

    // And `,, temp` works, needing no free.
    mark := get_temporary_storage_mark();
    defer set_temporary_storage_mark(mark);
    in_temp := decompress(compress(text,, temp),, temp);
    expect(cast(string) in_temp == text);
} @test

Counting :: struct {
    parent: Allocator;
    live: int;
}

counting_proc :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, allocator_data: *void) -> *void {
    counter := cast(*Counting) allocator_data;
    if mode == .ALLOCATE || (mode == .RESIZE && !old_memory) counter.live += 1;
    if mode == .FREE counter.live -= 1;
    return counter.parent.proc(mode, size, old_size, old_memory, counter.parent.data);
}

raw_api_takes_the_wrappers_handle :: (t: *Test) {
    c := open_compressor(.{ level = 12 });
    defer close(*c);
    level: s32;
    result := C.ZSTD_CCtx_getParameter(c.handle, .compressionLevel, *level);
    expect_equal(C.ZSTD_isError(result), 0);
    expect_equal(level, 12);
} @test

errors_print_readably :: (t: *Test) {
    _, error := decompress(hex(GOLDEN_ERRORS[0]));
    expect_equal(error_text(error), "CORRUPTED: Data corruption detected");
    expect_equal(error.code, cast(s32) C.ZSTD_ErrorCode.corruption_detected);
    printed := tprint("%", error);
    expect(contains(printed, "CORRUPTED"), printed);
} @test

// The experimental parameters are other names for enum members in C. Until 1.6.0-1 they were typed s32 here, so that this needed a cast.
raw_experimental_parameters_need_no_cast :: (t: *Test) {
    cctx := C.ZSTD_createCCtx();
    defer C.ZSTD_freeCCtx(cctx);
    expect(C.ZSTD_isError(C.ZSTD_CCtx_setParameter(cctx, C.ZSTD_c_format, 1)) == 0);
    value: s32;
    expect(C.ZSTD_isError(C.ZSTD_CCtx_getParameter(cctx, C.ZSTD_c_format, *value)) == 0);
    expect_equal(value, 1);
} @test

// `continue` is a reserved word, so the raw module calls it `_continue`. C's name is there too.
#assert C.ZSTD_EndDirective._continue == .ZSTD_e_continue && cast(u32) C.ZSTD_EndDirective._continue == 0;
