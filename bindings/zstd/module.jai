// zstd: Zstandard compression. Fast lossless compression at a wide range of speeds and ratios, with dictionaries for
// small data, streaming in both directions, and frames any other zstd implementation can read.
//
// ```jai
// text := "Hello, zstd! Hello, zstd! Hello, zstd! Hello, zstd!";
// packed, error := compress(text, level = 19);
// defer array_free(packed);
// assert(error.kind == .NONE && packed.count < text.count);
//
// unpacked:, error = decompress(packed);
// defer array_free(unpacked);
// assert(cast(string) unpacked == text);
// ```
//
// Memory: zstd allocates its compressors, decompressors and their tables with `malloc`, not `context.allocator`, and
// [close] frees them; everything this module hands you is a slice from `context.allocator` (or appended to your own
// `[..] u8`), so `,, temp` works on any call.
//
// Procedures that can fail return a [Zstd_Error] last; its `kind` is `.NONE` (zero) on success, and [error_text] gives it
// as one line.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "zstd/c";`, which is the module this one
// uses, with zstd's own names: `C.ZSTD_CCtx_setParameter(compressor.handle, ...)`.

#import "Basic";
#import "Math";

#load "raw.jai";

// ---- Errors -----------------------------------------------------------------------------------------------------

// What went wrong, for branching on. Most come from zstd; `TRUNCATED`, `TOO_LARGE` and `NOT_OPEN` are this module's.
Zstd_Error_Kind :: enum u8 {
    NONE;
    NOT_ZSTD; // The data doesn't start with a zstd frame (wrong magic number).
    UNSUPPORTED; // A frame needing a feature or format version this build lacks, legacy formats among them.
    WINDOW_TOO_LARGE; // A frame needing more memory than the decompressor allows: see `window_log_max`.
    CORRUPTED; // The compressed data is damaged.
    CHECKSUM_WRONG; // The content doesn't match the frame's checksum.
    TRUNCATED; // The data ended in the middle of a frame, or there was none.
    DICTIONARY_CORRUPTED; // A dictionary that isn't valid.
    DICTIONARY_WRONG; // A frame made with a different dictionary from the one given, or none.
    DICTIONARY_CREATION_FAILED; // Training couldn't make a dictionary: usually too few or too small samples.
    INVALID_PARAMETER; // An option out of range, unsupported, or in a combination zstd refuses.
    OUT_OF_MEMORY;
    DESTINATION_TOO_SMALL;
    SOURCE_SIZE_WRONG; // The data didn't match a size given in advance, such as [pledge_content_size].
    TOO_LARGE; // Decompressed output passed the `max_size` asked for.
    NOT_OPEN; // A zero or closed compressor or decompressor.
    OTHER;
}

// A failure. Never needs freeing.
Zstd_Error :: struct {
    kind: Zstd_Error_Kind;
    code: s32; // zstd's own ZSTD_ErrorCode number, or 0 for this module's own errors.
    message: string; // zstd's message, which is static, or this module's, in temporary storage.
}

// The error as one line, in temporary storage: "no error", or "CORRUPTED: Data corruption detected".
//
// ```jai
// assert(error_text(Zstd_Error.{}) == "no error");
// _, error := decompress(cast([] u8) "not zstd at all");
// assert(error_text(error) == "NOT_ZSTD: Unknown frame descriptor");
// ```
error_text :: (error: Zstd_Error) -> string {
    if error.kind == .NONE return "no error";
    return tprint("%: %", error.kind, error.message);
} @UseResult

// ---- Library ----------------------------------------------------------------------------------------------------

// The level zstd uses when none is given.
ZSTD_DEFAULT_LEVEL :: 3;

// The version of zstd linked in, such as "1.6.0". Static.
zstd_version :: () -> string {
    return to_string(C.ZSTD_versionString());
} @UseResult

// The fastest level, a large negative number. Negative levels trade ratio for speed.
zstd_min_level :: () -> int {
    return C.ZSTD_minCLevel();
} @UseResult

// The strongest level, 22. Levels above 19 need much more memory to compress and to decompress.
zstd_max_level :: () -> int {
    return C.ZSTD_maxCLevel();
} @UseResult

// The largest compressed size `size` bytes can take, in one frame. Useful for sizing your own buffers.
//
// ```jai
// assert(compress_bound(0) == 64);
// assert(compress_bound(1000) > 1000);
// ```
compress_bound :: (size: int) -> int {
    assert(size >= 0, "zstd.compress_bound: size must not be negative, not %", size);
    bound := C.ZSTD_compressBound(cast(u64) size);
    if C.ZSTD_isError(bound) return -1;
    return cast(int) bound;
} @UseResult

// ---- Options ----------------------------------------------------------------------------------------------------

// How hard the match finder works, from `.FAST` to `.BTULTRA2`. `.DEFAULT` lets the level decide, which is usual.
Zstd_Strategy :: enum s32 {
    DEFAULT :: 0;
    FAST :: 1;
    DFAST :: 2;
    GREEDY :: 3;
    LAZY :: 4;
    LAZY2 :: 5;
    BTLAZY2 :: 6;
    BTOPT :: 7;
    BTULTRA :: 8;
    BTULTRA2 :: 9;
}

// Compression settings. `.{}` gives zstd's defaults at level 3. Numbers left at 0 mean "as the level decides".
// Out-of-range values make [open_compressor] fail with `.INVALID_PARAMETER`, except `level`, which zstd clamps to
// [zstd_min_level] .. [zstd_max_level].
//
// ```jai
// options := Zstd_Options.{ level = 19, checksum = true };
// packed, error := compress("some text", options);
// defer array_free(packed);
// header := frame_header(packed);
// assert(header.has_checksum && header.content_size == 9);
// ```
Zstd_Options :: struct {
    level := ZSTD_DEFAULT_LEVEL; // 1 to 22, or negative for speed. 0 means the default.
    checksum := false; // End each frame with a checksum of its content, which decompression verifies.
    content_size := true; // Record the content size in the frame header, when it's known.
    dictionary_id := true; // Record which dictionary was used, when there is one.

    window_log := 0; // log2 of the window, 10 to 31 (30 on 32-bit). Over 27 needs `window_log_max` to decompress.
    long_distance_matching := false; // Find matches far back in large inputs. Raises window_log to 27 unless set.
    strategy := Zstd_Strategy.DEFAULT;
    hash_log := 0; // Advanced tuning; see zstd.h's ZSTD_c_* for the ranges.
    chain_log := 0;
    search_log := 0;
    min_match := 0;
    target_length := 0;
    target_block_size := 0; // Aim for compressed blocks of about this many bytes, for low latency. 0: off.

    dictionary: [] u8; // A dictionary from [train_dictionary], or any bytes as raw content. Copied.
}

// ---- One-shot ---------------------------------------------------------------------------------------------------

// Compresses `data` into one frame, at `level`. The result comes from `context.allocator`; free it with `array_free`.
//
// ```jai
// packed, error := compress("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", level = 1);
// defer array_free(packed);
// assert(error.kind == .NONE && packed.count < 40);
// ```
compress :: (data: [] u8, level := ZSTD_DEFAULT_LEVEL) -> [] u8, Zstd_Error {
    result, error := compress(data, Zstd_Options.{ level = level });
    return result, error;
} @UseResult

// [compress] for text.
compress :: (text: string, level := ZSTD_DEFAULT_LEVEL) -> [] u8, Zstd_Error {
    result, error := compress(cast([] u8) text, Zstd_Options.{ level = level });
    return result, error;
} @UseResult

// Compresses `data` into one frame with all of [Zstd_Options]. For many calls with the same options, or the same
// dictionary, an [open_compressor] made once is faster.
compress :: (data: [] u8, options: Zstd_Options) -> [] u8, Zstd_Error {
    c, error := open_compressor(options);
    defer close(*c);
    if error.kind return .[], error;
    result, the_error := compress(*c, data);
    return result, the_error;
} @UseResult

// [compress] for text, with options.
compress :: (text: string, options: Zstd_Options) -> [] u8, Zstd_Error {
    result, error := compress(cast([] u8) text, options);
    return result, error;
} @UseResult

// Decompresses all of `data`: one frame, or several one after another, skipping skippable frames. The result comes
// from `context.allocator`; free it with `array_free`.
//
// Give the `dictionary` the data was compressed with, if any. `max_size`, when above 0, makes output beyond that many
// bytes an error (`.TOO_LARGE`) rather than memory: use it on data you don't trust. Fails with `.TRUNCATED` when the data
// stops in the middle of a frame or is empty, and with zstd's reason when it's damaged.
//
// ```jai
// // "Hello, zstd!" as compressed by the zstd command-line program
// frame := u8.[0x28, 0xb5, 0x2f, 0xfd, 0x24, 0x0c, 0x61, 0x00, 0x00, 0x48, 0x65, 0x6c, 0x6c, 0x6f, 0x2c, 0x20,
//              0x7a, 0x73, 0x74, 0x64, 0x21, 0x6d, 0xd9, 0x67, 0x0a];
// text, error := decompress(frame);
// defer array_free(text);
// assert(cast(string) text == "Hello, zstd!");
//
// _, cut := decompress(array_view(frame, 0, 20));
// assert(cut.kind == .TRUNCATED);
// ```
decompress :: (data: [] u8, dictionary: [] u8 = .[], max_size := 0) -> [] u8, Zstd_Error {
    d, error := open_decompressor(dictionary, max_size);
    defer close(*d);
    if error.kind return .[], error;
    result, the_error := decompress(*d, data);
    return result, the_error;
} @UseResult

// ---- Compressor -------------------------------------------------------------------------------------------------

// A reusable compressor: for many one-shot [compress] calls with the same options, or for streaming with [feed],
// [flush] and [finish]. Release it with [close].
//
// Don't share one between threads. Separate ones may run on separate threads.
//
// ```jai
// c, error := open_compressor(.{ level = 5, checksum = true });
// defer close(*c);
// assert(error.kind == .NONE);
//
// stream: [..] u8;
// defer array_free(stream);
// assert(feed(*c, "first part, ", *stream).kind == .NONE);
// assert(feed(*c, "second part", *stream).kind == .NONE);
// assert(finish(*c, *stream).kind == .NONE);
//
// text := decompress(stream);
// defer array_free(text);
// assert(cast(string) text == "first part, second part");
// ```
Zstd_Compressor :: struct {
    handle: *C.ZSTD_CCtx;
    in_frame: bool; // A streamed frame has started and not been finished.
}

// Makes a [Zstd_Compressor] with `options`, loading its dictionary once. Pair it with [close], which is safe even when
// this fails. Fails with `.INVALID_PARAMETER` for an option out of range, and `.DICTIONARY_CORRUPTED` for a
// dictionary with zstd's magic number that's damaged.
open_compressor :: (options := Zstd_Options.{}) -> Zstd_Compressor, Zstd_Error {
    c: Zstd_Compressor;
    c.handle = C.ZSTD_createCCtx();
    if !c.handle return .{}, own_error(.OUT_OF_MEMORY, "zstd.open_compressor: out of memory");
    error := apply_options(c.handle, options);
    if error.kind {
        close(*c);
        return .{}, error;
    }
    return c, .{};
} @Opens

// Frees what a [Zstd_Compressor] holds, and zeroes it. Safe twice, and on a zero or failed value.
close :: (c: *Zstd_Compressor) {
    if c.handle C.ZSTD_freeCCtx(c.handle);
    c.* = .{};
}

// Compresses `data` into one frame with the compressor's options. The result comes from `context.allocator`; free it with
// `array_free`. Fails if a streamed frame is in progress: [finish] it first.
compress :: (c: *Zstd_Compressor, data: [] u8) -> [] u8, Zstd_Error {
    if !c.handle return .[], not_open("zstd.compress");
    if c.in_frame return .[], own_error(.OTHER, "zstd.compress: a streamed frame is in progress; finish it first");
    C.ZSTD_CCtx_reset(c.handle, .session_only);
    bound := C.ZSTD_compressBound(cast(u64) data.count);
    if C.ZSTD_isError(bound) return .[], library_error(bound);

    buffer := uninitialized_bytes(cast(int) bound);
    // One call ending the frame is ZSTD_compress2, which gives the same bytes; that one crashes when called in `#run`
    // by a Jacket built from source after 0.44.0, and this doesn't.
    input := C.ZSTD_inBuffer.{ src = data.data, size = cast(u64) data.count };
    output := C.ZSTD_outBuffer.{ dst = buffer.data, size = bound };
    remaining := C.ZSTD_compressStream2(c.handle, *output, *input, .end);
    if C.ZSTD_isError(remaining) != 0 || remaining != 0 {
        array_free(buffer);
        C.ZSTD_CCtx_reset(c.handle, .session_only);
        if C.ZSTD_isError(remaining) return .[], library_error(remaining);
        return .[], own_error(.DESTINATION_TOO_SMALL, "zstd.compress: the frame didn't fit in zstd's own bound");
    }
    written := output.pos;
    // The bound is a little more than the input. Give back what wasn't used, when that's worth a copy.
    if bound - written > 4096 {
        exact := uninitialized_bytes(cast(int) written);
        memcpy(exact.data, buffer.data, cast(int) written);
        array_free(buffer);
        return exact, .{};
    }
    buffer.count = cast(int) written;
    return buffer, .{};
} @UseResult

// [compress] with a compressor, for text.
compress :: (c: *Zstd_Compressor, text: string) -> [] u8, Zstd_Error {
    result, error := compress(c, cast([] u8) text);
    return result, error;
} @UseResult

// Records the size of the frame about to be streamed, so that its header says so, as a one-shot frame's does. Call it
// before the first [feed] of a frame. If the data then fed differs, [finish] fails with `.SOURCE_SIZE_WRONG`.
pledge_content_size :: (c: *Zstd_Compressor, size: int) -> Zstd_Error {
    if !c.handle return not_open("zstd.pledge_content_size");
    if c.in_frame return own_error(.OTHER, "zstd.pledge_content_size: a frame is already in progress");
    if size < 0 return own_error(.INVALID_PARAMETER, tprint("zstd.pledge_content_size: size must not be negative, not %", size));
    result := C.ZSTD_CCtx_setPledgedSrcSize(c.handle, cast(u64) size);
    if C.ZSTD_isError(result) return library_error(result);
    return .{};
}

// Compresses `data` as the next part of a streamed frame, appending whatever output is ready to `out`, which may be
// nothing yet. The first call starts a frame. `out` grows with its own allocator.
feed :: (c: *Zstd_Compressor, data: [] u8, out: *[..] u8) -> Zstd_Error {
    if !c.handle return not_open("zstd.feed");
    return stream(c, data, out, ._continue);
}

// [feed] for text.
feed :: (c: *Zstd_Compressor, text: string, out: *[..] u8) -> Zstd_Error {
    return feed(c, cast([] u8) text, out);
}

// Appends to `out` everything fed so far, as complete blocks, without ending the frame: what a reader on the other end
// of a connection needs to decompress all of it now. Costs a little ratio each time.
flush :: (c: *Zstd_Compressor, out: *[..] u8) -> Zstd_Error {
    if !c.handle return not_open("zstd.flush");
    return stream(c, .[], out, .flush);
}

// Ends the streamed frame, appending the rest of it to `out`. The next [feed] starts a new frame. Ending a frame
// nothing was fed into appends an empty frame.
finish :: (c: *Zstd_Compressor, out: *[..] u8) -> Zstd_Error {
    if !c.handle return not_open("zstd.finish");
    return stream(c, .[], out, .end);
}

// ---- Decompressor -----------------------------------------------------------------------------------------------

// A reusable decompressor: for many one-shot [decompress] calls with the same dictionary, or for streaming with [feed]
// and [finish]. Release it with [close].
//
// Don't share one between threads. Separate ones may run on separate threads.
//
// ```jai
// packed := compress("streamed back out in pieces");
// defer array_free(packed);
//
// d, error := open_decompressor();
// defer close(*d);
// text: [..] u8;
// defer array_free(text);
// for 0..packed.count - 1 assert(feed(*d, array_view(packed, it, 1), *text).kind == .NONE);
// assert(finish(*d).kind == .NONE);
// assert(cast(string) text == "streamed back out in pieces");
// ```
Zstd_Decompressor :: struct {
    handle: *C.ZSTD_DCtx;
    max_size: int; // As given to [open_decompressor]; 0 for no limit.
    produced: int; // Bytes output since the last [finish].
    fed: bool; // Anything fed since the last [finish].
    in_frame: bool; // The data so far stops in the middle of a frame.
}

// Makes a [Zstd_Decompressor]. Pair it with [close], which is safe even when this fails.
//
// `dictionary` is the one the data was compressed with, if any. `max_size`, above 0, limits the output of each
// [decompress], or of a stream between [finish] calls, failing with `.TOO_LARGE` past it. `window_log_max`, above 0,
// changes the largest window a frame may ask for, from zstd's default of 27 (128 MiB) up to 31.
open_decompressor :: (dictionary: [] u8 = .[], max_size := 0, window_log_max := 0) -> Zstd_Decompressor, Zstd_Error {
    if max_size < 0 return .{}, own_error(.INVALID_PARAMETER, tprint("zstd.open_decompressor: max_size must not be negative, not %", max_size));
    d: Zstd_Decompressor;
    d.handle = C.ZSTD_createDCtx();
    if !d.handle return .{}, own_error(.OUT_OF_MEMORY, "zstd.open_decompressor: out of memory");
    d.max_size = max_size;
    if window_log_max {
        if window_log_max < 10 || window_log_max > 31 {
            close(*d);
            return .{}, own_error(.INVALID_PARAMETER, tprint("zstd.open_decompressor: window_log_max must be 10 to 31, not %", window_log_max));
        }
        result := C.ZSTD_DCtx_setParameter(d.handle, .windowLogMax, cast(s32) window_log_max);
        if C.ZSTD_isError(result) {
            close(*d);
            return .{}, library_error(result);
        }
    }
    if dictionary.count {
        result := C.ZSTD_DCtx_loadDictionary(d.handle, dictionary.data, cast(u64) dictionary.count);
        if C.ZSTD_isError(result) {
            close(*d);
            return .{}, library_error(result);
        }
    }
    return d, .{};
} @Opens

// Frees what a [Zstd_Decompressor] holds, and zeroes it. Safe twice, and on a zero or failed value.
close :: (d: *Zstd_Decompressor) {
    if d.handle C.ZSTD_freeDCtx(d.handle);
    d.* = .{};
}

// Decompresses all of `data`, as the one-shot [decompress] does, with this decompressor's dictionary and limits. Drops
// any stream in progress. The result comes from `context.allocator`; free it with `array_free`.
decompress :: (d: *Zstd_Decompressor, data: [] u8) -> [] u8, Zstd_Error {
    if !d.handle return .[], not_open("zstd.decompress");
    reset_stream(d);

    out: [..] u8;
    // Size the output from the frames' headers, within reason: they can claim anything.
    bound := C.ZSTD_decompressBound(data.data, cast(u64) data.count);
    if bound != C.ZSTD_CONTENTSIZE_ERROR && bound <= cast(u64) (64 << 20) && (d.max_size == 0 || bound <= cast(u64) d.max_size) {
        array_reserve(*out, cast(int) bound + 1);
    }
    error := feed(d, data, *out);
    if !error.kind error = finish(d);
    if error.kind || out.count == 0 {
        array_free(out);
        return .[], error;
    }
    return out, .{};
} @UseResult

// Decompresses `data` as the next part of a stream, appending what it decodes to `out`, which grows with its own
// allocator. Frames may be split anywhere, and several may follow one another. After an error, `out` holds what was
// decoded before it, and the next call starts a new stream.
feed :: (d: *Zstd_Decompressor, data: [] u8, out: *[..] u8) -> Zstd_Error {
    if !d.handle return not_open("zstd.feed");
    if data.count d.fed = true;
    input := C.ZSTD_inBuffer.{ src = data.data, size = cast(u64) data.count };
    room := cast(int) C.ZSTD_DStreamOutSize();
    while true {
        make_room(out, room);
        output := C.ZSTD_outBuffer.{ dst = out.data + out.count, size = cast(u64) (out.allocated - out.count) };
        result := C.ZSTD_decompressStream(d.handle, *output, *input);
        out.count += cast(int) output.pos;
        d.produced += cast(int) output.pos;
        if C.ZSTD_isError(result) {
            reset_stream(d);
            return library_error(result);
        }
        d.in_frame = result != 0;
        if d.max_size != 0 && d.produced > d.max_size {
            reset_stream(d);
            return own_error(.TOO_LARGE, tprint("zstd: the output passed the limit of % bytes", d.max_size));
        }
        if input.pos == input.size && output.pos < output.size break;
    }
    return .{};
}

// Ends a stream, failing with `.TRUNCATED` if it stopped in the middle of a frame or nothing was fed. Either way, the
// next [feed] starts a new stream.
finish :: (d: *Zstd_Decompressor) -> Zstd_Error {
    if !d.handle return not_open("zstd.finish");
    defer reset_stream(d);
    if !d.fed return own_error(.TRUNCATED, "zstd: no data: a zstd stream holds at least one frame");
    if d.in_frame return own_error(.TRUNCATED, "zstd: the data ends in the middle of a frame");
    return .{};
}

// ---- Dictionaries -----------------------------------------------------------------------------------------------

// Trains a dictionary on `samples`: many small pieces of data like the ones you'll compress. It helps most with data
// of a few KB or less, where there's too little in each piece to learn from. Compress and decompress with the same
// dictionary, through `Zstd_Options.dictionary` and [decompress]'s `dictionary`.
//
// `max_size` is the largest the dictionary may be; 110 KB is zstd's usual choice, and samples together should be about
// 100 times that. Fails with `.DICTIONARY_CREATION_FAILED` when there's too little to learn from, as with fewer than
// about ten samples, with zstd's reason in the message. The result comes from `context.allocator`; free it with `array_free`.
train_dictionary :: (samples: [][] u8, max_size := 112640) -> [] u8, Zstd_Error {
    if max_size < 256 return .[], own_error(.INVALID_PARAMETER, tprint("zstd.train_dictionary: max_size must be at least 256, not %", max_size));
    if samples.count == 0 || samples.count > U32_MAX return .[], own_error(.DICTIONARY_CREATION_FAILED, tprint("zstd.train_dictionary: % samples is too few", samples.count));

    // ZDICT takes the samples end to end, and a list of their sizes.
    total := 0;
    for samples total += it.count;
    joined := uninitialized_bytes(total);
    defer array_free(joined);
    sizes := NewArray(samples.count, u64);
    defer array_free(sizes);
    at := 0;
    for samples {
        memcpy(joined.data + at, it.data, it.count);
        at += it.count;
        sizes[it_index] = cast(u64) it.count;
    }

    buffer := uninitialized_bytes(max_size);
    written := C.ZDICT_trainFromBuffer(buffer.data, cast(u64) max_size, joined.data, sizes.data, cast(u32) samples.count);
    if C.ZDICT_isError(written) {
        array_free(buffer);
        // ZDICT reports too little data as a wrong source size; callers only need to know training failed. `code`
        // and the message keep zstd's own reason.
        error := library_error(written);
        if error.kind != .OUT_OF_MEMORY error.kind = .DICTIONARY_CREATION_FAILED;
        error.message = to_string(C.ZDICT_getErrorName(written));
        return .[], error;
    }
    dictionary := uninitialized_bytes(cast(int) written);
    memcpy(dictionary.data, buffer.data, cast(int) written);
    array_free(buffer);
    return dictionary, .{};
} @UseResult

// [train_dictionary] for text samples.
train_dictionary :: (samples: [] string, max_size := 112640) -> [] u8, Zstd_Error {
    views := NewArray(samples.count, [] u8,, temp);
    for samples views[it_index] = cast([] u8) it;
    result, error := train_dictionary(views, max_size);
    return result, error;
} @UseResult

// The ID a trained dictionary carries, which frames made with it record. 0 for bytes that aren't a zstd dictionary,
// which zstd then uses as raw content, with no ID.
dictionary_id :: (dictionary: [] u8) -> u32 {
    return C.ZDICT_getDictID(dictionary.data, cast(u64) dictionary.count);
} @UseResult

// ---- Frames -----------------------------------------------------------------------------------------------------

// What a frame's header says. See [frame_header].
Zstd_Frame_Header :: struct {
    content_size: int = -1; // The decompressed size, or -1 when the header doesn't say, as for most streamed frames.
    window_size: int; // The memory a decompressor needs to keep, at most.
    block_size_max: int;
    dictionary_id: u32; // The dictionary the frame needs, or 0 for none or not recorded.
    has_checksum: bool; // The frame ends in a checksum of its content, which decompression verifies.
    header_size: int; // Bytes of header, from the magic number on.
    skippable: bool; // A skippable frame, holding user data that decompression passes over. Its `content_size`
    // is that data's size, and `dictionary_id` its magic number's variant, 0 to 15.
}

// Reads the header of the frame at the start of `data`, which needs only the first few bytes (up to 18). Fails with
// `.NOT_ZSTD` for data that isn't a frame, and `.TRUNCATED` when there's too little of it.
//
// ```jai
// packed := compress("twelve bytes");
// defer array_free(packed);
// header, error := frame_header(packed);
// assert(error.kind == .NONE);
// assert(header.content_size == 12 && !header.has_checksum && !header.skippable);
// ```
frame_header :: (data: [] u8) -> Zstd_Frame_Header, Zstd_Error {
    raw: C.ZSTD_FrameHeader;
    result := C.ZSTD_getFrameHeader(*raw, data.data, cast(u64) data.count);
    if C.ZSTD_isError(result) return .{}, library_error(result);
    if result > 0 return .{}, own_error(.TRUNCATED, tprint("zstd.frame_header: the header needs % bytes, and there are %", result, data.count));
    if raw.frameContentSize != C.ZSTD_CONTENTSIZE_UNKNOWN && raw.frameContentSize > cast(u64) S64_MAX {
        return .{}, own_error(.TOO_LARGE, "zstd.frame_header: the frame claims a content size beyond 2^63");
    }
    if raw.windowSize > cast(u64) S64_MAX return .{}, own_error(.TOO_LARGE, "zstd.frame_header: the frame claims a window beyond 2^63");

    header: Zstd_Frame_Header;
    if raw.frameContentSize != C.ZSTD_CONTENTSIZE_UNKNOWN header.content_size = cast(int) raw.frameContentSize;
    header.window_size = cast(int) raw.windowSize;
    header.block_size_max = raw.blockSizeMax;
    header.dictionary_id = raw.dictID;
    header.has_checksum = raw.checksumFlag != 0;
    header.header_size = raw.headerSize;
    header.skippable = raw.frameType == .skippableFrame;
    return header, .{};
}

// The size in bytes of the whole frame at the start of `data`, including a skippable one, so that the next frame starts
// after it. This walks the frame's blocks, without decompressing. Fails if the frame is damaged or cut short.
frame_compressed_size :: (data: [] u8) -> int, Zstd_Error {
    result := C.ZSTD_findFrameCompressedSize(data.data, cast(u64) data.count);
    if C.ZSTD_isError(result) {
        error := library_error(result);
        if error.kind == .SOURCE_SIZE_WRONG error.kind = .TRUNCATED;
        return -1, error;
    }
    return cast(int) result, .{};
}

// True if `data` starts with a zstd frame or a skippable frame, judging by its first four bytes.
is_zstd_frame :: (data: [] u8) -> bool {
    return C.ZSTD_isFrame(data.data, cast(u64) data.count) != 0;
} @UseResult

// ---- Internals --------------------------------------------------------------------------------------------------

#scope_file

own_error :: (kind: Zstd_Error_Kind, message: string) -> Zstd_Error {
    return .{ kind = kind, message = message };
}

not_open :: (procedure: string) -> Zstd_Error {
    return own_error(.NOT_OPEN, tprint("%: this isn't open; get one from open_compressor or open_decompressor, and don't use it after close", procedure));
}

// A zstd result that ZSTD_isError says is an error, as a Zstd_Error.
library_error :: (result: u64) -> Zstd_Error {
    code := C.ZSTD_getErrorCode(result);
    kind: Zstd_Error_Kind;
    if code == {
        case .prefix_unknown; kind = .NOT_ZSTD;
        case .version_unsupported; kind = .UNSUPPORTED;
        case .frameParameter_unsupported; kind = .UNSUPPORTED;
        case .frameParameter_windowTooLarge; kind = .WINDOW_TOO_LARGE;
        case .corruption_detected; kind = .CORRUPTED;
        case .literals_headerWrong; kind = .CORRUPTED;
        case .checksum_wrong; kind = .CHECKSUM_WRONG;
        case .dictionary_corrupted; kind = .DICTIONARY_CORRUPTED;
        case .dictionary_wrong; kind = .DICTIONARY_WRONG;
        case .dictionaryCreation_failed; kind = .DICTIONARY_CREATION_FAILED;
        case .parameter_unsupported; kind = .INVALID_PARAMETER;
        case .parameter_combination_unsupported; kind = .INVALID_PARAMETER;
        case .parameter_outOfBound; kind = .INVALID_PARAMETER;
        case .memory_allocation; kind = .OUT_OF_MEMORY;
        case .dstSize_tooSmall; kind = .DESTINATION_TOO_SMALL;
        case .srcSize_wrong; kind = .SOURCE_SIZE_WRONG;
        case; kind = .OTHER;
    }
    return .{ kind = kind, code = cast(s32) code, message = to_string(C.ZSTD_getErrorName(result)) };
}

apply_options :: (cctx: *C.ZSTD_CCtx, o: Zstd_Options) -> Zstd_Error {
    try_to_set :: (cctx: *C.ZSTD_CCtx, parameter: C.ZSTD_cParameter, value: int) -> Zstd_Error {
        if value < S32_MIN || value > S32_MAX return own_error(.INVALID_PARAMETER, tprint("zstd.open_compressor: % is out of range for %", value, parameter));
        result := C.ZSTD_CCtx_setParameter(cctx, parameter, cast(s32) value);
        if C.ZSTD_isError(result) {
            error := library_error(result);
            error.message = tprint("% (%)", error.message, parameter);
            return error;
        }
        return .{};
    }
    // Sets one, or ends apply_options with the error.
    set :: (parameter: C.ZSTD_cParameter, value: int) #expand {
        error := try_to_set(cctx, parameter, value);
        if error.kind return,invoker error;
    }

    set(.compressionLevel, o.level);
    set(.checksumFlag, ifx o.checksum then 1 else 0);
    set(.contentSizeFlag, ifx o.content_size then 1 else 0);
    set(.dictIDFlag, ifx o.dictionary_id then 1 else 0);
    if o.long_distance_matching set(.enableLongDistanceMatching, 1);
    if o.window_log set(.windowLog, o.window_log);
    if o.strategy != .DEFAULT set(.strategy, cast(int) o.strategy);
    if o.hash_log set(.hashLog, o.hash_log);
    if o.chain_log set(.chainLog, o.chain_log);
    if o.search_log set(.searchLog, o.search_log);
    if o.min_match set(.minMatch, o.min_match);
    if o.target_length set(.targetLength, o.target_length);
    if o.target_block_size set(.targetCBlockSize, o.target_block_size);
    if o.dictionary.count {
        result := C.ZSTD_CCtx_loadDictionary(cctx, o.dictionary.data, cast(u64) o.dictionary.count);
        if C.ZSTD_isError(result) return library_error(result);
        // zstd reads the dictionary when the first frame starts. Start one now, so that a damaged dictionary fails
        // here rather than at the first compress; what it reads is kept for later frames.
        scratch: [64] u8;
        input: C.ZSTD_inBuffer;
        output := C.ZSTD_outBuffer.{ dst = scratch.data, size = cast(u64) scratch.count };
        result = C.ZSTD_compressStream2(cctx, *output, *input, .end);
        C.ZSTD_CCtx_reset(cctx, .session_only);
        if C.ZSTD_isError(result) return library_error(result);
    }
    return .{};
}

stream :: (c: *Zstd_Compressor, data: [] u8, out: *[..] u8, directive: C.ZSTD_EndDirective) -> Zstd_Error {
    input := C.ZSTD_inBuffer.{ src = data.data, size = cast(u64) data.count };
    room := cast(int) C.ZSTD_CStreamOutSize();
    c.in_frame = true;
    while true {
        make_room(out, room);
        output := C.ZSTD_outBuffer.{ dst = out.data + out.count, size = cast(u64) (out.allocated - out.count) };
        remaining := C.ZSTD_compressStream2(c.handle, *output, *input, directive);
        out.count += cast(int) output.pos;
        if C.ZSTD_isError(remaining) {
            C.ZSTD_CCtx_reset(c.handle, .session_only);
            c.in_frame = false;
            return library_error(remaining);
        }
        if directive == ._continue {
            if input.pos == input.size break;
        } else if remaining == 0 {
            break;
        }
    }
    if directive == .end c.in_frame = false;
    return .{};
}

// `count` bytes from `context.allocator`, left as they come. NewArray's flag for this is spelled differently across
// Jacket versions.
uninitialized_bytes :: (count: int) -> [] u8 {
    bytes: [] u8;
    if count == 0 return bytes;
    bytes.data = alloc(count);
    bytes.count = count;
    return bytes;
}

// Makes sure `out` has at least `room` bytes free past its count, growing it geometrically.
make_room :: (out: *[..] u8, room: int) {
    if out.allocated - out.count >= room return;
    array_reserve(out, max(out.count + room, out.allocated * 2));
}

reset_stream :: (d: *Zstd_Decompressor) {
    C.ZSTD_DCtx_reset(d.handle, .session_only);
    d.produced = 0;
    d.fed = false;
    d.in_frame = false;
}
