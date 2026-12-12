// FFmpeg: read, decode, filter, scale, resample, encode and write media files.
//
// ```jai
// // A missing file is an error to branch on, and `close` is safe whether or not the open worked.
// media, err := open_media("no/such/movie.mp4");
// defer close(*media);
// assert(err.kind == .NOT_FOUND);
//
// // Frames are ordinary values with typed fields, and the C fields are there too.
// frame, frame_error := alloc_video_frame(32, 16, .RGB24);
// defer close(*frame);
// assert(frame_error.kind == .NONE);
// assert(frame.pixel_format == .RGB24 && frame.width == 32);
// ```
//
// Reading a file looks like this:
//
// ```jai,no_run
// media, err := open_media("movie.mp4");
// if err.kind {
//     print("%\n", error_text(err));
//     return;
// }
// defer close(*media);
//
// for media.streams print("#%: % %\n", it.index, it.kind, it.codec_name);
// for frame: video_frames(*media) print("% x % at % s\n", frame.width, frame.height, frame_seconds(frame));
// ```
//
// The sections below go from reading to writing: errors, logging, [Media_File] for input, [subtitles], frame access,
// [Ffmpeg_Scaler] and [Ffmpeg_Resampler], [Ffmpeg_Filter_Graph], and [Media_Writer] for output.
//
// Memory: FFmpeg allocates its contexts, frames and packets with its own `av_malloc`, not `context.allocator`, and this
// module's own bookkeeping comes from `context.allocator` as it was at the open, and is freed there by [close].
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "ffmpeg/c";`, which is the module this one
// uses, so `frame.raw`, `packet.raw`, `media.format` and the rest pass straight to it under FFmpeg's own names
// (`C.avcodec_send_packet`, `C.AVERROR_EOF`).

#import "Basic";
#import "Math";

#load "raw.jai";

// FFmpeg's pixel formats, under its own short names: `.YUV420P`, `.RGB24`, `.NONE`.
Ffmpeg_Pixel_Format :: C.AVPixelFormat;
// FFmpeg's sample formats, under its own short names: `.S16`, `.FLTP`, `.NONE`.
Ffmpeg_Sample_Format :: C.AVSampleFormat;
// FFmpeg's codec ids, under its own short names: `.MPEG4`, `.AAC`, `.NONE`.
Ffmpeg_Codec_Id :: C.AVCodecID;
// A fraction, used for time bases and frame rates: `.{num = 25, den = 1}`.
Ffmpeg_Rational :: C.AVRational;

// The timestamp of a frame or packet that doesn't have one.
MEDIA_NO_TIMESTAMP :: C.AV_NOPTS_VALUE;

// A fraction as a number. Gives 0 for a zero denominator.
//
// ```jai
// assert(to_float64(Ffmpeg_Rational.{ num = 1, den = 4 }) == 0.25);
// assert(to_float64(Ffmpeg_Rational.{}) == 0);
// ```
to_float64 :: (q: Ffmpeg_Rational) -> float64 {
    if !q.den return 0;
    return (cast(float64) q.num) / (cast(float64) q.den);
} @UseResult

// ---- Errors ---------------------------------------------------------------------------------------------------------

// What kind of thing went wrong. `.NONE` means success, so `if err.kind` reads naturally.
Ffmpeg_Error_Kind :: enum u8 {
    NONE;
    END_OF_FILE;
    NOT_FOUND; // A file, stream, codec, muxer, demuxer or filter that isn't there or isn't in this build.
    INVALID_DATA;
    INVALID_ARGUMENT;
    OUT_OF_MEMORY;
    OTHER;
    CANCELLED; // A callback given to [open_media_stream] or [create_media_stream] failed, which is how to stop one.
}

// A failure. `kind` is what to branch on, `code` is FFmpeg's own negative number (0 on success), and `message` says
// what failed and why, in temporary storage. Copy it to keep it past the frame. Errors never need freeing.
Ffmpeg_Error :: struct {
    kind: Ffmpeg_Error_Kind;
    code: s32;
    message: string;
}

// One line about an error, in temporary storage: "no error", or the kind then the message.
//
// ```jai
// assert(error_text(Ffmpeg_Error.{}) == "no error");
// _, err := open_media("no/such/movie.mp4");
// assert(error_text(err) == "NOT_FOUND: opening no/such/movie.mp4: No such file or directory");
// ```
error_text :: (error: Ffmpeg_Error) -> string {
    if error.kind == .NONE return "no error";
    return tprint("%: %", error.kind, error.message);
} @UseResult

// Turns a return value from the raw C API into an [Ffmpeg_Error], for code mixing the two. Non-negative values are
// success. `doing` starts the message.
to_ffmpeg_error :: (code: s32, doing := "") -> Ffmpeg_Error {
    if code >= 0 return .{};
    kind := Ffmpeg_Error_Kind.OTHER;
    if code == {
        case AVERROR_EOF;
            kind = .END_OF_FILE;
        case AVERROR_INVALIDDATA;
            kind = .INVALID_DATA;
        case AVERROR_EINVAL;
            kind = .INVALID_ARGUMENT;
        case AVERROR_ENOMEM;
            kind = .OUT_OF_MEMORY;
        case C.AVERROR_EXIT;
            kind = .CANCELLED;
        case AVERROR_ENOENT; #through;
        case AVERROR_STREAM_NOT_FOUND; #through;
        case AVERROR_DECODER_NOT_FOUND; #through;
        case AVERROR_ENCODER_NOT_FOUND; #through;
        case AVERROR_DEMUXER_NOT_FOUND; #through;
        case AVERROR_MUXER_NOT_FOUND; #through;
        case AVERROR_FILTER_NOT_FOUND; #through;
        case AVERROR_PROTOCOL_NOT_FOUND; #through;
        case AVERROR_OPTION_NOT_FOUND; #through;
        case AVERROR_BSF_NOT_FOUND;
            kind = .NOT_FOUND;
    }
    if doing return .{ kind, code, tprint("%: %", doing, C.av_err2str(code)) };
    return .{ kind, code, C.av_err2str(code) };
} @UseResult

// ---- Logging --------------------------------------------------------------------------------------------------------

// How much FFmpeg logs, from least to most.
Ffmpeg_Log_Level :: enum s32 {
    QUIET :: -8;
    PANIC :: 0;
    FATAL :: 8;
    ERROR :: 16;
    WARNING :: 24;
    INFO :: 32;
    VERBOSE :: 40;
    DEBUG :: 48;
    TRACE :: 56;
}

// How much FFmpeg logs. The library's default is INFO, to stderr. The setting is process-wide.
set_ffmpeg_log_level :: (level: Ffmpeg_Log_Level) {
    C.av_log_set_level(cast(s32) level);
}

// Receives FFmpeg's log lines. `component` is what logged it ("mov", "aac"), and may be empty. The strings are valid
// only during the call.
//
// It can run on any of FFmpeg's worker threads, with a fresh context that has its own temporary storage, so it must be
// safe to call concurrently and must not rely on your thread's context.
Ffmpeg_Log_Handler :: #type (level: Ffmpeg_Log_Level, component: string, message: string);

// Sends FFmpeg's log to `handler`, process-wide. Lines above the level from [set_ffmpeg_log_level] are not delivered.
set_ffmpeg_log_handler :: (handler: Ffmpeg_Log_Handler) {
    log_handler = handler;
    C.av_log_set_callback(cast(*void) log_trampoline);
}

// Sends FFmpeg's log to `context.logger` as it is now, process-wide, until [reset_ffmpeg_log_handler]. Errors and
// warnings arrive as `.ERROR` and `.WARNING`, INFO and VERBOSE as `.VERBOSE_ONLY`, and the rest as `.VERY_VERBOSE_ONLY`.
//
// Only the logger crosses to FFmpeg's threads, so it must be safe to call concurrently, and its `logger_data` must last
// until the reset. Nothing else of the caller's context does.
use_ffmpeg_context_logger :: () {
    forwarded_logger = context.logger;
    forwarded_logger_data = context.logger_data;
    set_ffmpeg_log_handler(forward_to_logger);
}

// Back to FFmpeg's default, which prints to stderr.
reset_ffmpeg_log_handler :: () {
    C.av_log_set_callback(cast(*void) C.av_log_default_callback);
    log_handler = null;
}

// ---- Library information --------------------------------------------------------------------------------------------

// FFmpeg's release version. Static.
//
// ```jai
// assert(ffmpeg_version() == "9.1");
// ```
ffmpeg_version :: () -> string {
    return to_string(C.av_version_info());
} @UseResult

// The license this build is under. Static.
ffmpeg_license :: () -> string {
    return to_string(C.avutil_license());
} @UseResult

// The ./configure line the archive was built with. Static.
ffmpeg_configuration :: () -> string {
    return to_string(C.avutil_configuration());
} @UseResult

// Whether this build has a decoder of this name.
//
// ```jai
// assert(ffmpeg_has_decoder("h264"));
// assert(!ffmpeg_has_decoder("no such codec"));
// ```
ffmpeg_has_decoder :: (name: string) -> bool {
    return C.avcodec_find_decoder_by_name(temp_c_string(name)) != null;
} @UseResult

// Whether this build has an encoder of this name.
ffmpeg_has_encoder :: (name: string) -> bool {
    return C.avcodec_find_encoder_by_name(temp_c_string(name)) != null;
} @UseResult

// The decoders in this build. The array is from `context.allocator`, so `,, temp` works, and the names are static.
//
// ```jai
// names := ffmpeg_decoder_names(,, temp);
// assert(array_find(names, "h264"));
// ```
ffmpeg_decoder_names :: () -> [] string {
    return codec_names(false);
} @UseResult

// The encoders in this build. The array is from `context.allocator`, so `,, temp` works, and the names are static.
ffmpeg_encoder_names :: () -> [] string {
    return codec_names(true);
} @UseResult

// The muxers in this build. The array is from `context.allocator`, so `,, temp` works, and the names are static.
ffmpeg_muxer_names :: () -> [] string {
    out: [..] string;
    opaque: *void;
    while true {
        m := C.av_muxer_iterate(*opaque);
        if !m break;
        array_add(*out, to_string(m.name));
    }
    return out;
} @UseResult

// The demuxers in this build. The array is from `context.allocator`, so `,, temp` works, and the names are static.
ffmpeg_demuxer_names :: () -> [] string {
    out: [..] string;
    opaque: *void;
    while true {
        d := C.av_demuxer_iterate(*opaque);
        if !d break;
        array_add(*out, to_string(d.name));
    }
    return out;
} @UseResult

// FFmpeg's name for a pixel format, or "none". Static.
//
// ```jai
// assert(pixel_format_name(.YUV420P) == "yuv420p");
// ```
pixel_format_name :: (format: Ffmpeg_Pixel_Format) -> string {
    name := C.av_get_pix_fmt_name(format);
    return ifx name then to_string(name) else "none";
} @UseResult

// FFmpeg's name for a sample format, or "none". Static.
sample_format_name :: (format: Ffmpeg_Sample_Format) -> string {
    name := C.av_get_sample_fmt_name(format);
    return ifx name then to_string(name) else "none";
} @UseResult

// FFmpeg's name for a codec. Static.
codec_name :: (id: Ffmpeg_Codec_Id) -> string {
    return to_string(C.avcodec_get_name(id));
} @UseResult

// ---- Reading --------------------------------------------------------------------------------------------------------

// What a stream contains.
Media_Kind :: enum s32 {
    UNKNOWN :: -1;
    VIDEO :: 0;
    AUDIO :: 1;
    DATA :: 2;
    SUBTITLE :: 3;
    ATTACHMENT :: 4;
}

// How a stream is meant to be used, as the container says: `if stream.disposition & .FORCED`.
Media_Disposition :: enum_flags u32 {
    DEFAULT :: 0x1;
    DUB :: 0x2;
    ORIGINAL :: 0x4;
    COMMENT :: 0x8;
    LYRICS :: 0x10;
    KARAOKE :: 0x20;
    FORCED :: 0x40;
    HEARING_IMPAIRED :: 0x80;
    VISUAL_IMPAIRED :: 0x100;
    CLEAN_EFFECTS :: 0x200;
    ATTACHED_PICTURE :: 0x400; // Cover art: a video stream holding one picture, which isn't part of the program.
}

// What one stream in an input contains. The fields that don't apply to its kind are zero. Strings are static or borrowed
// from the [Media_File], and last until it closes.
Media_Stream_Info :: struct {
    index: int;
    kind: Media_Kind;
    codec_id: Ffmpeg_Codec_Id;
    codec_name: string;
    time_base: Ffmpeg_Rational;
    duration_seconds: float64; // 0 if unknown
    frame_count: s64; // 0 if unknown; the container's claim, not a count
    bit_rate: s64; // 0 if unknown
    language: string; // from metadata; may be empty
    title: string; // from metadata, such as "Commentary"; may be empty
    disposition: Media_Disposition;

    width: int;
    height: int;
    pixel_format: Ffmpeg_Pixel_Format;
    frame_rate: Ffmpeg_Rational;
    sample_aspect_ratio: Ffmpeg_Rational; // width of a pixel over its height; 0/1 if unknown, which means square
    rotation_degrees: int; // turn the picture this far clockwise to show it: 0, 90, 180 or 270. Decoded frames aren't turned.

    sample_rate: int;
    channels: int;
    sample_format: Ffmpeg_Sample_Format;

    raw: *C.AVStream; // For the raw C API.
}

// A packet of compressed data. FFmpeg's fields are reachable directly (`packet.size`, `packet.stream_index`). A zero
// value has a null `raw`, which is what the procedures here give for "no packet".
Media_Packet :: struct {
    using raw: *C.AVPacket;
}

// A frame of decoded video or audio. FFmpeg's fields are reachable directly (`frame.width`, `frame.nb_samples`,
// `frame.pts`), and `pixel_format` and `sample_format` are `frame.format` with its type: `.NONE` for the other kind of
// frame. A zero value has a null `raw`, which is what the procedures here give for "no frame".
//
// A frame from an iterator, a scaler, a resampler or a filter graph is borrowed, and says for how long. One from
// [alloc_video_frame], [alloc_audio_frame] or [clone_frame] is yours, and needs [close].
//
// A procedure's arguments are read-only in Jai, and that takes in these fields. To set one on a frame passed in, write
// through `raw`: `frame.raw.pts = 1;`.
Media_Frame :: struct {
    using raw: *C.AVFrame;
    pixel_format := Ffmpeg_Pixel_Format.NONE;
    sample_format := Ffmpeg_Sample_Format.NONE;
    owned: bool; // Whether [close] frees it.
}

// An open input. Open with [open_media] or [open_media_memory]; release with [close].
//
// The iterators can't return errors, so a failure ends the loop and sets `last_error`. Reaching the end of the file
// isn't an error. A damaged packet doesn't stop decoding: `last_error` is set and the loop goes on. [packets] and
// [frames] clear `last_error` when a loop starts.
Media_File :: struct {
    format: *C.AVFormatContext; // For the raw C API.
    streams: [] Media_Stream_Info;
    container_name: string; // Static.
    duration_seconds: float64; // 0 if unknown
    start_seconds: float64; // The timestamp the file starts at. 0 for most, and above 1 for most MPEG-TS. See [position_seconds].
    bit_rate: s64; // 0 if unknown
    chapters: [] Media_Chapter;
    last_error: Ffmpeg_Error;

    decoder_threads: int; // for decoders opened after this is set; 0 picks from the CPU count

    packet: *C.AVPacket;
    frame: *C.AVFrame;
    kept_frame: *C.AVFrame;
    subtitle_text: [..] u8;
    decoders: [] *C.AVCodecContext;
    draining: [] bool;
    read_failed: bool;
    memory: *Memory_Source;
    stream_source: *Stream_Callbacks;
    custom_io: *C.AVIOContext;
    allocator: Allocator;
}

// A chapter of an input. `title` is borrowed from the [Media_File], and may be empty.
Media_Chapter :: struct {
    start_seconds: float64;
    end_seconds: float64;
    title: string;
}

// One `key = value` of metadata, from [metadata_tags]. Borrowed from what it came from.
Media_Tag :: struct {
    key: string;
    value: string;
}

// Opens a file. Pair it with [close], which is safe even when this fails. The bookkeeping comes from `context.allocator`,
// and [close] frees it there whatever is current then.
//
// ```jai
// media, err := open_media("no/such/movie.mp4");
// defer close(*media);
// assert(err.kind == .NOT_FOUND && err.code < 0);
// ```
open_media :: (path: string) -> Media_File, Ffmpeg_Error {
    media: Media_File;
    media.allocator = context.allocator;
    r := C.avformat_open_input(*media.format, temp_c_string(path), null, null);
    if r < 0 return media, to_ffmpeg_error(r, tprint("opening %", path));
    result, error := finish_open(*media, path);
    return result, error;
} @Opens

// Reads a file held in memory. `data` must stay valid until [close], which is safe even when this fails.
open_media_memory :: (data: [] u8) -> Media_File, Ffmpeg_Error {
    media: Media_File;
    media.allocator = context.allocator;
    media.memory = New(Memory_Source);
    media.memory.data = data;
    BUFFER_SIZE :: 16384;
    buffer := C.av_malloc(cast(u64) BUFFER_SIZE);
    if buffer media.custom_io = C.avio_alloc_context(buffer, BUFFER_SIZE, 0, media.memory, memory_read, null, memory_seek);
    if buffer && !media.custom_io C.av_free(buffer);
    media.format = C.avformat_alloc_context();
    if !media.custom_io || !media.format {
        close(*media);
        return media, to_ffmpeg_error(AVERROR_ENOMEM, "opening memory");
    }
    media.format.pb = media.custom_io;
    // On failure avformat_open_input frees the context and sets the pointer to null. close copes.
    r := C.avformat_open_input(*media.format, null, null, null);
    if r < 0 {
        err := to_ffmpeg_error(r, "opening memory");
        close(*media);
        return media, err;
    }
    result, error := finish_open(*media, "memory");
    return result, error;
} @Opens

// Gives FFmpeg up to `into.count` bytes of input. Returns how many, 0 at the end of the input, or a negative number to
// stop: whatever FFmpeg was doing ends with `.CANCELLED`, which is how to cancel a read.
Media_Read_Proc :: #type (user_data: *void, into: [] u8) -> int;
// Moves to `offset` bytes from `from`, for reading or writing. Returns the new position from the start, or a negative
// number if it can't.
Media_Seek_Proc :: #type (user_data: *void, offset: s64, from: Media_Seek_From) -> s64;
// Takes `data`, FFmpeg's output in order, which is valid during the call. Returns a negative number to fail.
Media_Write_Proc :: #type (user_data: *void, data: [] u8) -> int;

// Where a [Media_Seek_Proc] counts from.
Media_Seek_From :: enum s32 {
    START :: 0;
    CURRENT :: 1;
    END :: 2;
}

// Reads from your own source through callbacks: a socket, a pipe, a decryptor, a growing download. Pair it with [close],
// which is safe even when this fails. Without `seek`, FFmpeg reads forward only: an MP4 needs its index at the front, and
// [seek] can only skip ahead. `format_name` names the demuxer ("mpegts") for an input it can't recognize from its first
// bytes.
//
// The callbacks run on the thread calling into this module, under the context this was called with, so they can use it
// as usual until [close].
//
// ```jai
// Source :: struct { bytes: string; }
// read_none :: (user_data: *void, into: [] u8) -> int { return 0; } // End of input at once.
//
// media, err := open_media_stream(read_none);
// defer close(*media);
// assert(err.kind == .INVALID_DATA);
// ```
open_media_stream :: (read: Media_Read_Proc, seek: Media_Seek_Proc = null, user_data: *void = null, format_name := "") -> Media_File, Ffmpeg_Error {
    media: Media_File;
    media.allocator = context.allocator;
    if !read return media, invalid("ffmpeg.open_media_stream: `read` is null");
    input_format: *C.AVInputFormat;
    if format_name {
        input_format = C.av_find_input_format(temp_c_string(format_name));
        if !input_format return media, to_ffmpeg_error(AVERROR_DEMUXER_NOT_FOUND, tprint("opening a stream as %", format_name));
    }
    media.stream_source = New(Stream_Callbacks);
    media.stream_source.* = .{ read = read, seek = seek, user_data = user_data, caller_context = context };
    buffer := C.av_malloc(cast(u64) STREAM_BUFFER_SIZE);
    if buffer media.custom_io = C.avio_alloc_context(buffer, STREAM_BUFFER_SIZE, 0, media.stream_source, stream_read, null, ifx seek then stream_seek else null);
    if buffer && !media.custom_io C.av_free(buffer);
    media.format = C.avformat_alloc_context();
    if !media.custom_io || !media.format {
        close(*media);
        return media, to_ffmpeg_error(AVERROR_ENOMEM, "opening a stream");
    }
    media.format.pb = media.custom_io;
    // On failure avformat_open_input frees the context and sets the pointer to null. close copes.
    r := C.avformat_open_input(*media.format, null, input_format, null);
    if r < 0 {
        err := to_ffmpeg_error(r, "opening a stream");
        close(*media);
        return media, err;
    }
    result, error := finish_open(*media, "a stream");
    return result, error;
} @Opens

// Closes an input, frees what it holds under the allocator it was opened with, and zeroes it. Safe twice, and on a zero
// or failed value.
close :: (media: *Media_File) {
    if !media.allocator.proc return;
    push_allocator(media.allocator);
    for *media.decoders C.avcodec_free_context(it);
    array_free(media.decoders);
    array_free(media.draining);
    array_free(media.streams);
    array_free(media.chapters);
    array_free(media.subtitle_text);
    C.av_packet_free(*media.packet);
    C.av_frame_free(*media.frame);
    C.av_frame_free(*media.kept_frame);
    C.avformat_close_input(*media.format);
    if media.custom_io {
        // The buffer may have been replaced since it was allocated, so free what the context has now.
        C.av_freep(*media.custom_io.buffer);
        C.avio_context_free(*media.custom_io);
    }
    if media.memory free(media.memory);
    if media.stream_source free(media.stream_source);
    media.* = .{};
}

// The index of the stream FFmpeg considers the main one of this kind, or -1, also for an input that isn't open.
best_stream :: (media: *Media_File, kind: Media_Kind) -> int {
    if !media.format return -1;
    r := C.av_find_best_stream(media.format, cast(C.AVMediaType) kind, -1, -1, null, 0);
    return ifx r < 0 then -1 else r;
} @UseResult

// The next packet of any stream, or a packet with a null `raw` at the end of the file or on error (see `last_error`).
// The packet belongs to `media` and stays valid until the next read. Prefer `for packets(*media)`.
//
// Its `stream_index` is always within `media.streams`. Packets of a stream that appears after the file was opened, as in
// broadcast MPEG-TS, are left out, as `ffmpeg` does.
read_packet :: (media: *Media_File) -> Media_Packet {
    if !media.format {
        media.last_error = not_open("read_packet", "Media_File", "open_media");
        return .{};
    }
    while true {
        C.av_packet_unref(media.packet);
        r := C.av_read_frame(media.format, media.packet);
        if r == AVERROR_EOF return .{};
        if r < 0 {
            media.last_error = to_ffmpeg_error(r, "reading packet");
            return .{};
        }
        if media.packet.stream_index < media.streams.count break;
    }
    return .{ media.packet };
}

// `for packet: packets(*media) {...}`: each packet of every stream, in file order, valid during its iteration. Clears
// `last_error` when it starts, and goes forward, by value.
packets :: (media: *Media_File) -> Media_Packet_Iterator {
    return .{ media };
} @UseResult

// What [packets] gives to `for`.
Media_Packet_Iterator :: struct {
    media: *Media_File;
}

// Runs a `for` loop over [packets].
for_expansion :: (iterator: Media_Packet_Iterator, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "ffmpeg.packets: goes forward, by value";
    iterator.media.last_error = .{};
    it_index := -1;
    while true {
        it := read_packet(iterator.media);
        if !it.raw break;
        it_index += 1;
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// Opens (or finds) the decoder for a stream. Iterators do this for you. Use this first to catch an unsupported codec.
//
// Advanced: the result is the raw C context, for the raw C API. It belongs to `media`.
open_decoder :: (media: *Media_File, stream_index: int) -> *C.AVCodecContext, Ffmpeg_Error {
    if !media.format return null, not_open("open_decoder", "Media_File", "open_media");
    if stream_index < 0 || stream_index >= media.streams.count return null, to_ffmpeg_error(AVERROR_STREAM_NOT_FOUND, "opening decoder");
    if media.decoders[stream_index] return media.decoders[stream_index], .{};
    stream := media.streams[stream_index].raw;
    doing := tprint("opening decoder for stream %", stream_index);
    codec := C.avcodec_find_decoder(stream.codecpar.codec_id);
    if !codec return null, to_ffmpeg_error(AVERROR_DECODER_NOT_FOUND, tprint("% (%)", doing, codec_name(stream.codecpar.codec_id)));
    decoder := C.avcodec_alloc_context3(codec);
    if !decoder return null, to_ffmpeg_error(AVERROR_ENOMEM, doing);
    r := C.avcodec_parameters_to_context(decoder, stream.codecpar);
    if r >= 0 {
        decoder.pkt_timebase = stream.time_base;
        decoder.thread_count = cast(s32) clamp(media.decoder_threads, 0, S32_MAX);
        r = C.avcodec_open2(decoder, codec, null);
    }
    if r < 0 {
        C.avcodec_free_context(*decoder);
        return null, to_ffmpeg_error(r, doing);
    }
    media.decoders[stream_index] = decoder;
    return decoder, .{};
}

// The next decoded frame of one stream, or a frame with a null `raw` when it has no more or on error (see `last_error`).
// Packets of other streams are dropped. To decode several streams use [packets] with [decoded_frames]. The frame belongs
// to `media` and stays valid until the next call. Use [clone_frame] to keep it. Prefer `for video_frames(*media)`.
// Only video and audio streams have frames, so any other kind gives `.INVALID_ARGUMENT`; see [subtitles] for those.
next_frame :: (media: *Media_File, stream_index: int) -> Media_Frame {
    decoder, err := open_decoder(media, stream_index);
    if err.kind {
        media.last_error = err;
        return .{};
    }
    if !has_frames(media.streams[stream_index]) {
        media.last_error = invalid(tprint("ffmpeg.next_frame: stream % is %, which has no frames", stream_index, media.streams[stream_index].kind));
        return .{};
    }
    while true {
        got, done := receive_decoded(media, stream_index, decoder);
        if got.raw return got;
        if done return .{};
        if media.draining[stream_index] return .{};
        packet: *C.AVPacket;
        if !media.read_failed {
            while true {
                packet = read_packet(media).raw;
                if !packet {
                    media.read_failed = true;
                    break;
                }
                if packet.stream_index == stream_index && !is_empty_packet(packet) break;
            }
        }
        r := C.avcodec_send_packet(decoder, packet);
        if !packet media.draining[stream_index] = true;
        if packet C.av_packet_unref(packet);
        if r < 0 && r != AVERROR_EOF note_decode_error(media, r, stream_index);
    }
    return .{};
}

// `for frame: frames(*media, stream_index) {...}`: each frame of one stream, in presentation order. Each frame's
// `time_base` is set, so [frame_seconds] works. A frame is valid during its iteration, or until the next read if you
// `break`. Clears `last_error` when it starts, and goes forward, by value.
frames :: (media: *Media_File, stream_index: int) -> Media_Frame_Iterator {
    return .{ media, stream_index };
} @UseResult

// [frames] of the best video stream. No such stream sets `last_error`.
video_frames :: (media: *Media_File) -> Media_Frame_Iterator {
    return .{ media, best_stream(media, .VIDEO) };
} @UseResult

// [frames] of the best audio stream. No such stream sets `last_error`.
audio_frames :: (media: *Media_File) -> Media_Frame_Iterator {
    return .{ media, best_stream(media, .AUDIO) };
} @UseResult

// What [frames], [video_frames] and [audio_frames] give to `for`.
Media_Frame_Iterator :: struct {
    media: *Media_File;
    stream_index: int;
}

// Runs a `for` loop over [frames].
for_expansion :: (iterator: Media_Frame_Iterator, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "ffmpeg.frames: goes forward, by value";
    iterator.media.last_error = .{};
    it_index := -1;
    while true {
        it := next_frame(iterator.media, iterator.stream_index);
        if !it.raw break;
        it_index += 1;
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// `for frame: decoded_frames(*media, packet) {...}`: the frames that one packet yields, from the decoder of the packet's
// own stream. Use with [packets] to decode several streams together. Then, for each stream, get what the decoder still
// holds with [drain_decoder].
//
// This runs once per packet inside a longer loop, so it leaves `last_error` alone: a failure on one packet is still
// there when the outer loop ends. A packet of a subtitle or data stream gives no frames, and isn't a failure, so the
// loop can go over every stream.
decoded_frames :: (media: *Media_File, packet: Media_Packet) -> Media_Decode_Iterator {
    return .{ media, packet.raw, ifx packet.raw then packet.stream_index else -1 };
} @UseResult

// `for frame: drain_decoder(*media, stream_index) {...}`: the frames a stream's decoder still holds at the end of the file.
drain_decoder :: (media: *Media_File, stream_index: int) -> Media_Decode_Iterator {
    return .{ media, null, stream_index };
} @UseResult

// What [decoded_frames] and [drain_decoder] give to `for`.
Media_Decode_Iterator :: struct {
    media: *Media_File;
    packet: *C.AVPacket;
    stream_index: int;
}

// Runs a `for` loop over [decoded_frames] or [drain_decoder].
for_expansion :: (iterator: Media_Decode_Iterator, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "ffmpeg.decoded_frames: goes forward, by value";
    it_index := -1;
    has_stream := iterator.stream_index >= 0 && iterator.stream_index < iterator.media.streams.count;
    if !has_stream || has_frames(iterator.media.streams[iterator.stream_index]) {
    decoder, open_error := open_decoder(iterator.media, iterator.stream_index);
    if open_error.kind iterator.media.last_error = open_error;
    else {
        send_result: s32;
        if !is_empty_packet(iterator.packet) send_result = C.avcodec_send_packet(decoder, iterator.packet);
        if send_result < 0 && send_result != AVERROR_EOF note_decode_error(iterator.media, send_result, iterator.stream_index);
        while true {
            it := receive_decoded(iterator.media, iterator.stream_index, decoder);
            if !it.raw break;
            it_index += 1;
            #scope_bind(iterators)(it_index, it);
            #insert,scope(body_scope) body;
        }
    }
    }
}

// Jumps to the last keyframe at or before `seconds`, and resets all decoders. `seconds` counts from the start of the file,
// like `duration_seconds` and [position_seconds], and the next frame usually comes before that time: use [frame_at] for
// the frame at a time. Some containers, such as MPEG-TS, only find a keyframe near it, and may land after it.
seek :: (media: *Media_File, seconds: float64) -> Ffmpeg_Error {
    if !media.format return not_open("seek", "Media_File", "open_media");
    target := cast(s64) (seconds * C.AV_TIME_BASE);
    if media.format.start_time != MEDIA_NO_TIMESTAMP target += media.format.start_time;
    // Well before the start, for the packets some files have ahead of time zero, such as an MP4's audio priming, without
    // which the first frames decode differently; and as asked for the time itself, MPEG-TS lands on a later keyframe and
    // misses seconds. Containers that can't do that refuse, and go on to the plain seek.
    r: s32 = -1;
    BEFORE_THE_START :: 10 * C.AV_TIME_BASE;
    if seconds <= 0 r = C.av_seek_frame(media.format, -1, target - BEFORE_THE_START, C.AVSEEK_FLAG_BACKWARD);
    if r < 0 r = C.av_seek_frame(media.format, -1, target, C.AVSEEK_FLAG_BACKWARD);
    if r < 0 return to_ffmpeg_error(r, "seeking");
    for media.decoders if it C.avcodec_flush_buffers(it);
    for *media.draining it.* = false;
    media.read_failed = false;
    return .{};
}

// The frame showing at `seconds` from the start of the file: the first at or after it, as `ffmpeg -ss` gives, or the
// last frame of the stream if `seconds` is past that, as durations often overstate. The time is that of [seek].
//
// The result is meant to be what decoding from the beginning gives. This decodes forward from a keyframe, and goes further
// back when a container lands on the wrong side of the time or on a frame that isn't a keyframe, as MPEG-TS and MPEG-PS
// do. Lossy audio starts half a second early, for the decoder to settle, and some decoders still differ slightly: the
// README lists them.
//
// The frame belongs to `media` and stays valid until the next read. Reading continues from there. Gives a zero frame and
// an error if the stream has no frames, or the input can't seek, as with raw H.264. An attached picture is returned as it
// is, whatever `seconds` says.
frame_at :: (media: *Media_File, stream_index: int, seconds: float64) -> Media_Frame, Ffmpeg_Error {
    _, open_error := open_decoder(media, stream_index);
    if open_error.kind return .{}, open_error;
    stream := media.streams[stream_index];
    if !has_frames(stream) return .{}, invalid(tprint("ffmpeg.frame_at: stream % is %, which has no frames", stream_index, stream.kind));
    // The comparison is false for not-a-number.
    if !(seconds == seconds && seconds < 1.0e15) return .{}, invalid(tprint("ffmpeg.frame_at: % isn't a time", seconds));
    target := seconds;
    needs_keyframe := stream.kind == .VIDEO;

    // Timestamps can be off by a rounding error against a time worked out in seconds.
    TOLERANCE :: 0.000001;
    // Lossy audio needs some before it to settle. Stream formats have no index, and seek to a place near the time found by
    // reading, which can be inside a picture. Half a second early avoids starting on what's wanted.
    EARLY_START_SECONDS :: 0.5;
    margin: float64;
    if stream.kind == .AUDIO || (media.format.iformat.flags & C.AVFMT_TS_DISCONT) margin = EARLY_START_SECONDS;
    while true {
        // Past the end, where it would have nothing to settle on, it's the last frame that's wanted.
        seek_from := ifx media.duration_seconds > 0 then min(target, media.duration_seconds) else target;
        seek_to := max(seek_from - margin, 0);
        seek_error := seek(media, seek_to);
        if seek_error.kind return .{}, .{ seek_error.kind, seek_error.code, tprint("ffmpeg.frame_at: this input can't seek: %", seek_error.message) };
        media.last_error = .{};
        C.av_frame_unref(media.kept_frame);
        at_first_frame := true;
        landed_late := false;
        while true {
            frame := next_frame(media, stream_index);
            if !frame.raw break;
            position := position_seconds(media, frame);
            // Landing past the time, or anywhere but on a keyframe, which would decode to garbage from what's missing.
            if at_first_frame && seek_to > 0 && (position > target + TOLERANCE || (needs_keyframe && !is_keyframe(frame))) {
                landed_late = true;
                break;
            }
            at_first_frame = false;
            if position >= target - TOLERANCE return frame, .{};
            C.av_frame_unref(media.kept_frame);
            r := C.av_frame_ref(media.kept_frame, frame.raw);
            if r < 0 return .{}, to_ffmpeg_error(r, "keeping a frame");
        }
        if !landed_late && media.kept_frame.buf[0] return wrap_frame(media.kept_frame), .{};
        if seek_to <= 0 {
            if media.last_error.kind return .{}, media.last_error;
            return .{}, to_ffmpeg_error(AVERROR_EOF, tprint("finding a frame at % s", seconds));
        }
        margin = max(margin * 2, 1);
    }
    return .{}, .{};
}

// A frame's time from the start of the file, which is what progress and [seek] count in. It's [frame_seconds] less
// `start_seconds`, which is well above zero in most MPEG-TS.
position_seconds :: (media: *Media_File, frame: Media_Frame) -> float64 {
    return frame_seconds(frame) - media.start_seconds;
} @UseResult

// A value from the file's metadata such as "title", or an empty string. Borrowed, until [close].
metadata :: (media: *Media_File, key: string) -> string {
    if !media.format return "";
    return dictionary_value(media.format.metadata, key);
} @UseResult

// A value from a stream's metadata such as "handler_name", or an empty string. Borrowed, until [close].
metadata :: (stream: Media_Stream_Info, key: string) -> string {
    if !stream.raw return "";
    return dictionary_value(stream.raw.metadata, key);
} @UseResult

// `for tag: metadata_tags(*media) print("% = %\n", tag.key, tag.value);`: all the file's metadata. Keys differ by container,
// such as "artist" and "ARTIST". Goes forward, by value.
metadata_tags :: (media: *Media_File) -> Media_Tag_Iterator {
    return .{ ifx media.format then media.format.metadata else null };
} @UseResult

// All of a stream's metadata, like the file's above.
metadata_tags :: (stream: Media_Stream_Info) -> Media_Tag_Iterator {
    return .{ ifx stream.raw then stream.raw.metadata else null };
} @UseResult

// What [metadata_tags] gives to `for`.
Media_Tag_Iterator :: struct {
    dictionary: *C.AVDictionary;
}

// Runs a `for` loop over [metadata_tags].
for_expansion :: (iterator: Media_Tag_Iterator, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "ffmpeg.metadata_tags: goes forward, by value";
    it_index := -1;
    entry: *C.AVDictionaryEntry;
    while true {
        entry = C.av_dict_iterate(iterator.dictionary, entry);
        if !entry break;
        it := Media_Tag.{ to_string(entry.key), to_string(entry.value) };
        it_index += 1;
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// The name of a stream's channel layout such as "stereo" or "5.1(side)", in temporary storage. Empty for any other kind.
channel_layout_name :: (stream: Media_Stream_Info) -> string {
    if !stream.raw || stream.kind != .AUDIO return "";
    return layout_text(*stream.raw.codecpar.ch_layout);
} @UseResult

// The name of an audio frame's channel layout, in temporary storage. Empty for a video or zero frame.
channel_layout_name :: (frame: Media_Frame) -> string {
    if !frame.raw || frame.sample_format == .NONE return "";
    return layout_text(*frame.raw.ch_layout);
} @UseResult

// Whether a packet can start decoding by itself: what cutting and segmenting without re-encoding must start on.
is_keyframe :: (packet: Media_Packet) -> bool {
    return packet.raw != null && (packet.flags & C.AV_PKT_FLAG_KEY) != 0;
} @UseResult

// Whether a decoded frame is a keyframe.
is_keyframe :: (frame: Media_Frame) -> bool {
    return frame.raw != null && (frame.flags & C.AV_FRAME_FLAG_KEY) != 0;
} @UseResult

// ---- Subtitles ------------------------------------------------------------------------------------------------------

// One timed line of text from [subtitles], or for [write_subtitle]. `text` has styling removed and `\n` between lines.
Media_Subtitle :: struct {
    start_seconds: float64;
    end_seconds: float64; // Same as the start if the file doesn't say.
    text: string;
}

// `for cue: subtitles(*media, stream_index) {...}`: each cue of a text subtitle stream, such as SubRip, ASS, WebVTT or
// MP4's mov_text, with its times as in the file. `cue.text` is borrowed, and valid during its iteration. Other streams are
// dropped. Clears `last_error` when it starts, and goes forward, by value.
//
// Bitmap subtitles, such as DVD and Blu-ray ones, have no decoder in this build.
subtitles :: (media: *Media_File, stream_index: int) -> Media_Subtitle_Iterator {
    return .{ media, stream_index };
} @UseResult

// What [subtitles] gives to `for`.
Media_Subtitle_Iterator :: struct {
    media: *Media_File;
    stream_index: int;
}

// Runs a `for` loop over [subtitles].
for_expansion :: (iterator: Media_Subtitle_Iterator, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "ffmpeg.subtitles: goes forward, by value";
    media := iterator.media;
    media.last_error = .{};
    it_index := -1;
    decoder, open_error := open_decoder(media, iterator.stream_index);
    if open_error.kind media.last_error = open_error;
    else if media.streams[iterator.stream_index].kind != .SUBTITLE {
        media.last_error = invalid(tprint("ffmpeg.subtitles: stream % is %", iterator.stream_index, media.streams[iterator.stream_index].kind));
    } else while true {
        packet := read_packet(media);
        if !packet.raw break;
        if packet.stream_index != iterator.stream_index continue;
        it, has_cue := decode_subtitle_packet(media, decoder, packet);
        if !has_cue continue;
        it_index += 1;
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// A timestamp in seconds. Gives 0 for [MEDIA_NO_TIMESTAMP].
//
// ```jai
// assert(to_seconds(90000, .{ num = 1, den = 90000 }) == 1.0);
// assert(to_seconds(MEDIA_NO_TIMESTAMP, .{ num = 1, den = 90000 }) == 0.0);
// ```
to_seconds :: (timestamp: s64, time_base: Ffmpeg_Rational) -> float64 {
    if timestamp == MEDIA_NO_TIMESTAMP || time_base.den == 0 return 0;
    return (cast(float64) timestamp) * to_float64(time_base);
} @UseResult

// ---- Frames ---------------------------------------------------------------------------------------------------------

// A frame's timestamp in seconds. Gives 0 with no timestamp or `time_base`, or for a zero frame.
frame_seconds :: (frame: Media_Frame) -> float64 {
    if !frame.raw return 0;
    return to_seconds(frame.pts, frame.time_base);
} @UseResult

// A new writable video frame. Release with [close], which is safe even when this fails.
//
// ```jai
// frame, err := alloc_video_frame(33, 17, .YUV420P);
// defer close(*frame);
// assert(err.kind == .NONE);
// assert(video_plane(frame, 1).row_bytes == 17 && video_plane(frame, 1).height == 9);
//
// _, too_small := alloc_video_frame(0, 17, .YUV420P);
// assert(too_small.kind == .INVALID_ARGUMENT);
// ```
alloc_video_frame :: (width: int, height: int, format: Ffmpeg_Pixel_Format) -> Media_Frame, Ffmpeg_Error {
    if !is_size(width) || !is_size(height) return .{}, invalid(tprint("ffmpeg.alloc_video_frame: bad size %x%", width, height));
    frame := C.av_frame_alloc();
    if !frame return .{}, to_ffmpeg_error(AVERROR_ENOMEM, "allocating frame");
    frame.width = cast(s32) width;
    frame.height = cast(s32) height;
    frame.format = cast(s32) format;
    r := C.av_frame_get_buffer(frame, 0);
    if r < 0 {
        C.av_frame_free(*frame);
        return .{}, to_ffmpeg_error(r, "allocating video frame");
    }
    return wrap_frame(frame, owned = true), .{};
} @Opens

// A new writable audio frame, with the default channel layout for `channels`. Release with [close], which is safe even
// when this fails.
alloc_audio_frame :: (samples: int, sample_rate: int, channels: int, format: Ffmpeg_Sample_Format) -> Media_Frame, Ffmpeg_Error {
    if !is_size(samples) || !is_size(sample_rate) || !is_size(channels) {
        return .{}, invalid(tprint("ffmpeg.alloc_audio_frame: bad size: % samples at % Hz, % channels", samples, sample_rate, channels));
    }
    frame := C.av_frame_alloc();
    if !frame return .{}, to_ffmpeg_error(AVERROR_ENOMEM, "allocating frame");
    frame.nb_samples = cast(s32) samples;
    frame.sample_rate = cast(s32) sample_rate;
    frame.format = cast(s32) format;
    C.av_channel_layout_default(*frame.ch_layout, cast(s32) channels);
    r := C.av_frame_get_buffer(frame, 0);
    if r < 0 {
        C.av_frame_free(*frame);
        return .{}, to_ffmpeg_error(r, "allocating audio frame");
    }
    return wrap_frame(frame, owned = true), .{};
} @Opens

// A new reference to the same pixels or samples. Keeps a frame from an iterator. Release with [close]. Gives a zero frame
// for a zero frame, or when out of memory.
clone_frame :: (frame: Media_Frame) -> Media_Frame {
    if !frame.raw return .{};
    return wrap_frame(C.av_frame_clone(frame.raw), owned = true);
} @Opens

// Frees a frame that's yours, from [alloc_video_frame], [alloc_audio_frame] or [clone_frame], and zeroes it. On a borrowed
// frame this only zeroes your copy. Safe twice, and on a zero value.
close :: (frame: *Media_Frame) {
    if frame.owned C.av_frame_free(*frame.raw);
    frame.* = .{};
}

// Makes a frame safe to write to: if something else shares its data, such as an encoder or a clone, it gets its own copy.
// Call this before filling a frame again.
make_writable :: (frame: Media_Frame) -> Ffmpeg_Error {
    if !frame.raw return invalid("ffmpeg.make_writable: this is a zero Media_Frame");
    return to_ffmpeg_error(C.av_frame_make_writable(frame.raw), "making a frame writable");
}

// One plane of a video frame. Rows are `stride` bytes apart, and `row_bytes` of each row hold pixels.
Media_Video_Plane :: struct {
    data: *u8;
    stride: int;
    row_bytes: int;
    height: int;
}

// One plane of a video frame, borrowed from the frame. Plane 0 of YUV420P is Y, plane 1 is U and plane 2 is V. Packed
// formats such as RGB24 have only plane 0. Gives a plane with null `data` for one the format doesn't have, for an audio
// frame, and for a zero frame.
//
// ```jai
// frame := alloc_video_frame(10, 10, .RGB24);
// defer close(*frame);
// assert(video_plane(frame, 0).row_bytes == 30);
// assert(video_plane(frame, 1).data == null);
// ```
video_plane :: (frame: Media_Frame, plane: int) -> Media_Video_Plane {
    if !frame.raw return .{};
    format := frame.pixel_format;
    if plane < 0 || plane >= 4 || plane >= C.av_pix_fmt_count_planes(format) return .{};
    out: Media_Video_Plane;
    out.data = frame.data[plane];
    out.stride = frame.linesize[plane];
    out.row_bytes = C.av_image_get_linesize(format, frame.width, cast(s32) plane);
    out.height = frame.height;
    if plane == 1 || plane == 2 {
        shift := C.av_pix_fmt_desc_get(format).log2_chroma_h;
        out.height = (out.height + (1 << shift) - 1) >> shift;
    }
    return out;
} @UseResult

// The pixel bytes of row `y`, borrowed from the frame. Empty for a row outside the plane.
plane_row :: (plane: Media_Video_Plane, y: int) -> [] u8 {
    row: [] u8;
    if y < 0 || y >= plane.height return row;
    row.data = plane.data + y * plane.stride;
    row.count = plane.row_bytes;
    return row;
} @UseResult

// The samples of an audio frame as `[] T`, borrowed from the frame. T must match the frame's format: u8, s16, s32, s64,
// float32 or float64. Planar formats have one plane per channel. Packed formats have one interleaved plane, which is
// channel 0, of `nb_samples * channels` values. Gives an empty array for a mismatch and for a zero frame.
//
// ```jai
// frame := alloc_audio_frame(4, 48000, 2, .FLTP);
// defer close(*frame);
// assert(audio_samples(frame, float32, 1).count == 4);
// assert(audio_samples(frame, s16).count == 0);
// ```
audio_samples :: (frame: Media_Frame, $T: Type, channel := 0) -> [] T
#modify {
    if T == u8 || T == s16 || T == s32 || T == s64 || T == float32 || T == float64 return true;
    return false, "ffmpeg.audio_samples: T must be u8, s16, s32, s64, float32 or float64";
}

{
    out: [] T;
    if !frame.raw return out;
    format := frame.sample_format;
    #if T == u8 wanted, planar := Ffmpeg_Sample_Format.U8, Ffmpeg_Sample_Format.U8P;
    else #if T == s16 wanted, planar := Ffmpeg_Sample_Format.S16, Ffmpeg_Sample_Format.S16P;
    else #if T == s32 wanted, planar := Ffmpeg_Sample_Format.S32, Ffmpeg_Sample_Format.S32P;
    else #if T == s64 wanted, planar := Ffmpeg_Sample_Format.S64, Ffmpeg_Sample_Format.S64P;
    else #if T == float32 wanted, planar := Ffmpeg_Sample_Format.FLT, Ffmpeg_Sample_Format.FLTP;
    else wanted, planar := Ffmpeg_Sample_Format.DBL, Ffmpeg_Sample_Format.DBLP;
    if format == planar {
        if channel < 0 || channel >= frame.ch_layout.nb_channels return out;
        out.data = cast(*T) frame.extended_data[channel];
        out.count = frame.nb_samples;
    } else if format == wanted {
        if channel != 0 return out;
        out.data = cast(*T) frame.extended_data[0];
        out.count = frame.nb_samples * frame.ch_layout.nb_channels;
    }
    return out;
} @UseResult

// ---- Scaling --------------------------------------------------------------------------------------------------------

// How a scaler picks pixel values. The default in [make_scaler] is `.BICUBIC`.
Ffmpeg_Scale_Algorithm :: enum s32 {
    FAST_BILINEAR :: 1;
    BILINEAR :: 2;
    BICUBIC :: 4;
    POINT :: 0x10;
    AREA :: 0x20;
    LANCZOS :: 0x200;
}

// Converts video frames to one size and pixel format, from whatever arrives. Get one from [make_scaler]; release it with
// [close]. All its memory is FFmpeg's.
//
// ```jai
// source := alloc_video_frame(16, 16, .GRAY8);
// defer close(*source);
//
// scaler := make_scaler(8, 4, .RGB24);
// defer close(*scaler);
// rgb, err := scale_frame(*scaler, source);
// assert(err.kind == .NONE);
// assert(rgb.width == 8 && rgb.height == 4 && rgb.pixel_format == .RGB24);
//
// unset: Ffmpeg_Scaler;
// _, unset_error := scale_frame(*unset, source);
// assert(unset_error.kind == .INVALID_ARGUMENT);
// ```
Ffmpeg_Scaler :: struct {
    width: int;
    height: int;
    format: Ffmpeg_Pixel_Format;
    algorithm: Ffmpeg_Scale_Algorithm;

    target_range: C.AVColorRange; // of the output, where the format doesn't say; unset for the format's usual one

    context_: *C.SwsContext;
    range_context: *C.SwsContext;
    range_width: s32;
    range_height: s32;
    range_format: Ffmpeg_Pixel_Format;
    output: *C.AVFrame;
    configured_for: *C.SwsContext;
    source_range: C.AVColorRange;
    source_colorspace: C.AVColorSpace;
}

// Makes a scaler to this size and format. It sets itself up at the first frame, so a bad size or format is reported by
// [scale_frame]. Pair it with [close].
make_scaler :: (width: int, height: int, format: Ffmpeg_Pixel_Format, algorithm := Ffmpeg_Scale_Algorithm.BICUBIC) -> Ffmpeg_Scaler {
    return .{ width = width, height = height, format = format, algorithm = algorithm };
} @Opens

// Scales one frame. The result belongs to the scaler and stays valid until its next call. It keeps the source's timestamps.
scale_frame :: (scaler: *Ffmpeg_Scaler, source: Media_Frame) -> Media_Frame, Ffmpeg_Error {
    if !is_size(scaler.width) || !is_size(scaler.height) {
        return .{}, invalid(tprint("ffmpeg.scale_frame: this Ffmpeg_Scaler has no usable size (%x%); get one from make_scaler", scaler.width, scaler.height));
    }
    if !source.raw return .{}, invalid("ffmpeg.scale_frame: this is a zero Media_Frame");
    // SWS_ACCURATE_RND and SWS_FULL_CHR_H_INT: slower than the defaults, but values match what the math says.
    flags := (cast(s32) scaler.algorithm) | 0x40000 | 0x2000;
    scaler.context_ = C.sws_getCachedContext(scaler.context_, source.width, source.height, source.pixel_format,
        cast(s32) scaler.width, cast(s32) scaler.height, scaler.format, flags, null, null, null);
    if !scaler.context_ return .{}, to_ffmpeg_error(AVERROR_EINVAL, tprint("scaling from % to %", pixel_format_name(source.pixel_format), pixel_format_name(scaler.format)));
    // sws_scale only sees pixel data, so tell it how to read this source's YUV. Formats like RGB refuse, which is fine.
    if scaler.configured_for != scaler.context_ || scaler.source_range != source.color_range || scaler.source_colorspace != source.colorspace {
        inverse_table, table: *s32;
        source_range, destination_range, brightness, contrast, saturation: s32;
        if C.sws_getColorspaceDetails(scaler.context_, *inverse_table, *source_range, *table, *destination_range, *brightness, *contrast, *saturation) < 0 {
            // It refuses for a YUV destination, with nothing filled in, so here are its usual values. Full range is what
            // formats such as yuvj420p are.
            table = C.sws_getCoefficients(SWS_CS_DEFAULT);
            contrast = 1 << 16;
            saturation = 1 << 16;
            source_range = xx is_full_range_format(source.pixel_format);
            destination_range = xx is_full_range_format(scaler.format);
        }
        // Without a tag, keep what swscale chose from the format: full range for gray and yuvj420p, say.
        if source.color_range == .JPEG source_range = 1;
        else if source.color_range == .MPEG source_range = 0;
        if scaler.target_range == .JPEG destination_range = 1;
        else if scaler.target_range == .MPEG destination_range = 0;
        coefficients := C.sws_getCoefficients(cast(s32) source.colorspace);
        C.sws_setColorspaceDetails(scaler.context_, coefficients, source_range, table, destination_range, brightness, contrast, saturation);
        scaler.configured_for = scaler.context_;
        scaler.source_range = source.color_range;
        scaler.source_colorspace = source.colorspace;
    }
    if !scaler.output {
        output, err := alloc_video_frame(scaler.width, scaler.height, scaler.format);
        if err.kind return .{}, err;
        scaler.output = output.raw;
    }
    r := C.av_frame_make_writable(scaler.output);
    if r < 0 return .{}, to_ffmpeg_error(r, "scaling");
    C.av_frame_copy_props(scaler.output, source.raw);
    // Those described the source's pixels, and these are ours.
    scaler.output.color_range = .UNSPECIFIED;
    scaler.output.colorspace = .AVCOL_SPC_UNSPECIFIED;
    scaler.output.chroma_location = .UNSPECIFIED;
    scaling_context := scaler.context_;
    // Same size and format, and swscale would just copy: its range settings can only be chosen before it's set up for that.
    source_full := source.color_range == .JPEG || is_full_range_format(source.pixel_format);
    target_full := scaler.target_range == .JPEG || is_full_range_format(scaler.format);
    if source.width == scaler.width && source.height == scaler.height && source.pixel_format == scaler.format && source_full != target_full {
        if !scaler.range_context || scaler.range_width != source.width || scaler.range_height != source.height || scaler.range_format != source.pixel_format {
            C.sws_freeContext(scaler.range_context);
            scaler.range_context = make_range_converter(source.width, source.height, source.pixel_format, source_full, target_full, flags);
            if !scaler.range_context return .{}, to_ffmpeg_error(AVERROR_EINVAL, tprint("converting the range of %", pixel_format_name(source.pixel_format)));
            scaler.range_width, scaler.range_height, scaler.range_format = source.width, source.height, source.pixel_format;
        }
        scaling_context = scaler.range_context;
    }
    C.sws_scale(scaling_context, source.data.data, source.linesize.data, 0, source.height, scaler.output.data.data, scaler.output.linesize.data);
    return wrap_frame(scaler.output), .{};
}

// Frees what a scaler holds, and zeroes it. Safe twice, and on a zero value.
close :: (scaler: *Ffmpeg_Scaler) {
    C.sws_freeContext(scaler.context_);
    C.sws_freeContext(scaler.range_context);
    C.av_frame_free(*scaler.output);
    scaler.* = .{};
}

// ---- Resampling -----------------------------------------------------------------------------------------------------

// Converts audio frames to one sample rate, channel count and sample format. Get one from [make_resampler]; release it
// with [close]. All its memory is FFmpeg's.
//
// ```jai
// source := alloc_audio_frame(4, 48000, 2, .FLTP);
// defer close(*source);
// for channel: 0..1 for *audio_samples(source, float32, channel) it.* = 0.5;
//
// resampler := make_resampler(48000, 2, .S16);
// defer close(*resampler);
// out, err := resample_frame(*resampler, source);
// assert(err.kind == .NONE);
// assert(audio_samples(out, s16)[0] == 16384);
//
// last, last_error := flush_resampler(*resampler); // What it still holds.
// assert(last_error.kind == .NONE && last.sample_format == .S16);
//
// unset: Ffmpeg_Resampler;
// _, unset_error := resample_frame(*unset, source);
// assert(unset_error.kind == .INVALID_ARGUMENT);
// ```
Ffmpeg_Resampler :: struct {
    sample_rate: int;
    channels: int;
    format: Ffmpeg_Sample_Format;

    context_: *C.SwrContext;
    output: *C.AVFrame;
    capacity: s32;
    next_pts: s64;
    source_format: Ffmpeg_Sample_Format;
    source_rate: s32;
    source_layout: C.AVChannelLayout;
}

// Makes a resampler to this rate, channel count and format. It sets itself up at the first frame, so a bad rate or count
// is reported by [resample_frame]. Pair it with [close].
make_resampler :: (sample_rate: int, channels: int, format: Ffmpeg_Sample_Format) -> Ffmpeg_Resampler {
    return .{ sample_rate = sample_rate, channels = channels, format = format };
} @Opens

// Converts one frame. The result belongs to the resampler and stays valid until its next call. It may have
// `nb_samples == 0`, as resampling buffers input. Its `pts` counts output samples and its `time_base` is 1/sample_rate.
// A frame may differ in rate, channels or format from the one before, as happens inside broadcast recordings, and the
// resampler adjusts. At the end, call [flush_resampler].
resample_frame :: (resampler: *Ffmpeg_Resampler, source: Media_Frame) -> Media_Frame, Ffmpeg_Error {
    if !source.raw return .{}, invalid("ffmpeg.resample_frame: this is a zero Media_Frame; to flush, call flush_resampler");
    result, error := convert_samples(resampler, source.raw);
    return result, error;
}

// What a resampler still holds, after the last frame. The result is as from [resample_frame]. Fails if it never had input.
flush_resampler :: (resampler: *Ffmpeg_Resampler) -> Media_Frame, Ffmpeg_Error {
    if !resampler.context_ return .{}, invalid("ffmpeg.flush_resampler: this Ffmpeg_Resampler never had input");
    result, error := convert_samples(resampler, null);
    return result, error;
}

// Frees what a resampler holds, and zeroes it. Safe twice, and on a zero value.
close :: (resampler: *Ffmpeg_Resampler) {
    C.swr_free(*resampler.context_);
    C.av_frame_free(*resampler.output);
    C.av_channel_layout_uninit(*resampler.source_layout);
    resampler.* = .{};
}

// ---- Filter graphs --------------------------------------------------------------------------------------------------

// A one-input, one-output libavfilter graph, written like ffmpeg's -vf or -af. See the README for which filters are built.
// Get one from [make_filter_graph]; release it with [close]. All its memory is FFmpeg's.
//
// `last_error` holds any failure from the iterators. As they run once per input frame, it's only cleared by you.
//
// ```jai
// source := alloc_video_frame(16, 8, .GRAY8);
// defer close(*source);
//
// graph, err := make_filter_graph("crop=4:2:0:0", source);
// defer close(*graph);
// assert(err.kind == .NONE);
//
// count := 0;
// for output: filtered_frames(*graph, source) {
//     assert(output.width == 4 && output.height == 2);
//     count += 1;
// }
// for output: drain_filter(*graph) count += 1; // What it still holds at the end.
// assert(count == 1 && graph.last_error.kind == .NONE);
// ```
Ffmpeg_Filter_Graph :: struct {
    graph: *C.AVFilterGraph;
    source: *C.AVFilterContext;
    extra_sources: [MAX_FILTER_INPUTS - 1] *C.AVFilterContext;
    extra_source_count: int;
    sink: *C.AVFilterContext;
    output: *C.AVFrame;
    last_error: Ffmpeg_Error;
}

// How many inputs a graph can have.
MAX_FILTER_INPUTS :: 8;

// Makes a graph from a filter description. Pair it with [close], which is safe even when this fails.
//
// `like` gives the input's kind and format: video if it has a width, otherwise audio. A frame from a decoder or an
// allocated one both work. It should have `time_base` set, or the graph uses 1/1000000 for its timestamps. `frame_rate`
// is for filters and expressions that ask for it, such as `setpts=N/FRAME_RATE/TB`. Unset, it comes from the frame's
// duration, if it has one.
make_filter_graph :: (description: string, like: Media_Frame, frame_rate := Ffmpeg_Rational.{}) -> Ffmpeg_Filter_Graph, Ffmpeg_Error {
    single := like;
    result, error := make_filter_graph_of(description, .{ 1, *single }, frame_rate);
    return result, error;
} @Opens

// Makes a graph with several inputs, to mix or overlay them. The description names them `[in0]`, `[in1]` and so on, and
// each element of `like` describes one, as above: `make_filter_graph_inputs("[in0][in1]overlay=8:8", .[video, logo])`. Give each
// input's frames with `filtered_frames(*graph, frame, input)`. A graph holds its output until it has what it needs from
// every input, so a loop can go through a [filtered_frames] for each without any output, then get it all from a later one.
make_filter_graph_inputs :: (description: string, like: [] Media_Frame, frame_rate := Ffmpeg_Rational.{}) -> Ffmpeg_Filter_Graph, Ffmpeg_Error {
    result, error := make_filter_graph_of(description, like, frame_rate);
    return result, error;
} @Opens

// Feeds one frame to one input of the graph. It isn't consumed, and stays the caller's.
push_filter_frame :: (graph: *Ffmpeg_Filter_Graph, frame: Media_Frame, input := 0) -> Ffmpeg_Error {
    if !graph.source return not_open("push_filter_frame", "Ffmpeg_Filter_Graph", "make_filter_graph");
    if !frame.raw return invalid("ffmpeg.push_filter_frame: this is a zero Media_Frame; at the end, call finish_filter_input");
    source := filter_source(graph, input);
    if !source return invalid(tprint("ffmpeg.push_filter_frame: this graph has no input %", input));
    return to_ffmpeg_error(C.av_buffersrc_add_frame_flags(source, frame.raw, BUFFERSRC_KEEP_REF), "feeding filter graph");
}

// Marks the end of one input, or with a negative `input` all of them, so that [pull_filter_frame] can give what the graph
// still holds.
finish_filter_input :: (graph: *Ffmpeg_Filter_Graph, input := -1) -> Ffmpeg_Error {
    if !graph.source return not_open("finish_filter_input", "Ffmpeg_Filter_Graph", "make_filter_graph");
    for index: 0..graph.extra_source_count {
        if input >= 0 && input != index continue;
        r := C.av_buffersrc_add_frame_flags(filter_source(graph, index), null, BUFFERSRC_KEEP_REF);
        if r < 0 && r != AVERROR_EOF return to_ffmpeg_error(r, "ending filter graph input"); // EOF: it had already ended.
    }
    if input > graph.extra_source_count return invalid(tprint("ffmpeg.finish_filter_input: this graph has no input %", input));
    return .{};
}

// A frame from the graph, or a frame with a null `raw` when it needs more input or has finished. A real failure goes to
// `last_error`. The frame belongs to the graph and stays valid until the next call. Its `time_base` is set.
pull_filter_frame :: (graph: *Ffmpeg_Filter_Graph) -> Media_Frame {
    if !graph.sink {
        graph.last_error = not_open("pull_filter_frame", "Ffmpeg_Filter_Graph", "make_filter_graph");
        return .{};
    }
    C.av_frame_unref(graph.output);
    r := C.av_buffersink_get_frame(graph.sink, graph.output);
    if r >= 0 {
        graph.output.time_base = C.av_buffersink_get_time_base(graph.sink);
        return wrap_frame(graph.output);
    }
    if r != AVERROR_EAGAIN && r != AVERROR_EOF graph.last_error = to_ffmpeg_error(r, "reading filter graph");
    return .{};
}

// `for output: filtered_frames(*graph, frame) {...}`: pushes one frame, to input `input` of a graph with several, then gives
// what comes out. A failure goes to `last_error`.
filtered_frames :: (graph: *Ffmpeg_Filter_Graph, frame: Media_Frame, input := 0) -> Ffmpeg_Filter_Iterator {
    return .{ graph, frame, false, input };
} @UseResult

// `for output: drain_filter(*graph) {...}`: marks the end of the input, then gives what the graph still holds.
drain_filter :: (graph: *Ffmpeg_Filter_Graph) -> Ffmpeg_Filter_Iterator {
    return .{ graph, .{}, true, -1 };
} @UseResult

// What [filtered_frames] and [drain_filter] give to `for`.
Ffmpeg_Filter_Iterator :: struct {
    graph: *Ffmpeg_Filter_Graph;
    frame: Media_Frame;
    at_end: bool;
    input: int;
}

// Runs a `for` loop over [filtered_frames] or [drain_filter].
for_expansion :: (iterator: Ffmpeg_Filter_Iterator, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert flags == 0 "ffmpeg.filtered_frames: goes forward, by value";
    it_index := -1;
    push_error := ifx iterator.at_end then finish_filter_input(iterator.graph) else push_filter_frame(iterator.graph, iterator.frame, iterator.input);
    if push_error.kind iterator.graph.last_error = push_error;
    while true {
        it := pull_filter_frame(iterator.graph);
        if !it.raw break;
        it_index += 1;
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

// Frees what a graph holds, and zeroes it. Safe twice, and on a zero or failed value.
close :: (graph: *Ffmpeg_Filter_Graph) {
    C.avfilter_graph_free(*graph.graph);
    C.av_frame_free(*graph.output);
    graph.* = .{};
}

// ---- Writing --------------------------------------------------------------------------------------------------------

// An open output, from [create_media]. Release it with [close]. The order of calls is below. This one writes to FFmpeg's
// `null` container, so it makes no file: a real one takes only a path, as `create_media("out.mp4")`.
//
// ```jai
// writer, err := create_media("unused", "null");
// defer close(*writer);
// assert(err.kind == .NONE);
//
// video, video_error := add_video_stream(*writer, .{ codec = .RAWVIDEO, width = 16, height = 16, pixel_format = .RGB24 });
// assert(video_error.kind == .NONE);
//
// assert(begin_writing(*writer).kind == .NONE);
// frame := alloc_video_frame(16, 16, .RGB24);
// defer close(*frame);
// assert(write_frame(*writer, video, frame).kind == .NONE);
// assert(finish_writing(*writer).kind == .NONE);
// ```
//
// [write_frame] converts a frame that doesn't match its stream, and picks up timestamps. Without [finish_writing] the
// file is left incomplete.
Media_Writer :: struct {
    format: *C.AVFormatContext; // For the raw C API.
    path: string;
    // The source time that becomes zero in the output, to make a clip that starts at its beginning: `media.start_seconds`
    // plus where it should start. It's taken off the timestamps of what's written, so set it before the first write.
    // Frames before it are dropped. Packets aren't, as those after a keyframe may need the ones before them.
    start_seconds: float64;
    streams: [..] *Media_Output_Stream;
    packet: *C.AVPacket;
    options: string;
    chapter_count: s32;
    stream_sink: *Stream_Callbacks;
    custom_io: *C.AVIOContext;
    header_written: bool;
    trailer_written: bool;
    allocator: Allocator;
}

// One stream of a [Media_Writer]. Owned by the writer, and valid until it closes.
Media_Output_Stream :: struct {
    index: int;
    raw: *C.AVStream; // For the raw C API.
    encoder: *C.AVCodecContext; // For the raw C API. Null for a copied stream.
    source_time_base: Ffmpeg_Rational; // of a copied stream

    next_pts: s64;
    last_pts: s64 = S64_MIN;
    finished: bool;
    placed: bool; // whether an audio stream has seen its first timestamp
    late_frames: Media_Late_Frames;
    dropped_frames: int; // how many `.DROP` has left out

    scaler: Ffmpeg_Scaler;
    resampler: Ffmpeg_Resampler;
    fifo: *C.AVAudioFifo;
    chunk: *C.AVFrame;
}

// What [write_frame] does with a video frame whose timestamp isn't after the last one written, in the stream's ticks. That
// happens with input faster than the stream's `frame_rate`, the same frame written again, or two files in a row.
Media_Late_Frames :: enum u8 {
    ERROR; // Refuse it with an error, and write nothing. No frame is ever lost without you knowing.
    DROP; // Leave it out, as `ffmpeg -r` does for a lower frame rate, and count it in the stream's `dropped_frames`.
    NEXT_TICK; // Write it one tick after the last. No frame is lost, and timing slips: audio may fall out of step.
}

// What [add_video_stream] makes. Width and height are required.
Media_Video_Settings :: struct {
    codec := Ffmpeg_Codec_Id.NONE; // NONE: the container's default video codec
    encoder_name: string; // instead of codec, to choose by name, such as "prores_ks"
    width: int;
    height: int;
    pixel_format := Ffmpeg_Pixel_Format.NONE; // NONE: the encoder's first choice
    frame_rate: Ffmpeg_Rational = .{ num = 25, den = 1 }; // Set this from the source: see [write_frame]
    time_base: Ffmpeg_Rational; // what timestamps count in; unset: 1/frame_rate. A source's, to keep variable frame rate
    bit_rate: s64; // 0: the encoder's default
    quality: int; // a fixed quantizer, as ffmpeg's -q:v: 1 is best and 31 worst, for JPEG and MPEG-style codecs. 0: use bit_rate
    late_frames := Media_Late_Frames.ERROR; // a frame with a timestamp at or before the last one's: see [write_frame]
    gop_size := 12; // frames between keyframes
    threads: int; // 0: from the CPU count, where the codec allows that
    options: string; // encoder options, as "key=value:key=value"
    allow_experimental: bool;
}

// What [add_audio_stream] makes.
Media_Audio_Settings :: struct {
    codec := Ffmpeg_Codec_Id.NONE; // NONE: the container's default audio codec
    encoder_name: string;
    sample_rate := 48000;
    channels := 2;
    sample_format := Ffmpeg_Sample_Format.NONE; // NONE: the encoder's first choice
    bit_rate: s64;
    threads: int;
    options: string;
    allow_experimental: bool; // FFmpeg's native opus and vorbis encoders need this
}

// Starts an output. `path` picks the container by its extension, unless `format_name` names one ("matroska", "mp4").
// `options` are for the container, as "key=value:key=value", such as "movflags=faststart" for an MP4 that plays while
// downloading, or "segment_time=6" for the segment muxer. An option the container doesn't know is an error from
// [begin_writing].
//
// Pair it with [close], which is safe even when this fails. The bookkeeping, including what later calls add, comes from
// `context.allocator` as it is now, and [close] frees it there whatever is current then.
//
// ```jai
// writer, err := create_media("output.notacontainer");
// defer close(*writer);
// assert(err.kind != .NONE);
// ```
create_media :: (path: string, format_name := "", options := "") -> Media_Writer, Ffmpeg_Error {
    w: Media_Writer;
    w.allocator = context.allocator;
    r := C.avformat_alloc_output_context2(*w.format, null, ifx format_name then temp_c_string(format_name) else null, temp_c_string(path));
    if r < 0 return w, to_ffmpeg_error(r, tprint("creating %", path));
    w.path = copy_string(path);
    w.options = copy_string(options);
    w.packet = C.av_packet_alloc();
    if !w.packet {
        close(*w);
        return w, to_ffmpeg_error(AVERROR_ENOMEM, "creating output");
    }
    return w, .{};
} @Opens

// Starts an output that goes through a callback rather than to a file: a socket, a buffer, an encryptor. `format_name`
// picks the container, and `options` are as in [create_media]. Pair it with [close], which is safe even when this fails.
//
// Without `seek`, a container that goes back to fill in its header can't finish: for MP4 use
// "movflags=frag_keyframe+empty_moov", which many players stream, or a container made for it such as "mpegts".
//
// The callbacks run on the thread calling into this module, under the context this was called with.
create_media_stream :: (format_name: string, write: Media_Write_Proc, seek: Media_Seek_Proc = null, user_data: *void = null, options := "") -> Media_Writer, Ffmpeg_Error {
    if !write return .{}, invalid("ffmpeg.create_media_stream: `write` is null");
    w, err := create_media("", format_name, options);
    if err.kind return w, err;
    free(w.path);
    w.path = copy_string(tprint("a % stream", format_name));
    push_allocator(w.allocator);
    w.stream_sink = New(Stream_Callbacks);
    w.stream_sink.* = .{ write = write, seek = seek, user_data = user_data, caller_context = context };
    buffer := C.av_malloc(cast(u64) STREAM_BUFFER_SIZE);
    if buffer w.custom_io = C.avio_alloc_context(buffer, STREAM_BUFFER_SIZE, 1, w.stream_sink, null, stream_write, ifx seek then stream_seek else null);
    if buffer && !w.custom_io C.av_free(buffer);
    if !w.custom_io {
        close(*w);
        return w, to_ffmpeg_error(AVERROR_ENOMEM, "creating output");
    }
    w.format.pb = w.custom_io;
    return w, .{};
} @Opens

// Adds a video stream with its encoder. Add all streams before [begin_writing]. The result belongs to the writer.
add_video_stream :: (writer: *Media_Writer, settings: Media_Video_Settings) -> *Media_Output_Stream, Ffmpeg_Error {
    state_error := check_can_add_stream(writer, "add_video_stream");
    if state_error.kind return null, state_error;
    if !is_size(settings.width) || !is_size(settings.height) return null, to_ffmpeg_error(AVERROR_EINVAL, "add_video_stream: width and height are required");
    if settings.gop_size < 0 || settings.gop_size > S32_MAX || settings.threads < 0 || settings.threads > S32_MAX {
        return null, invalid("ffmpeg.add_video_stream: gop_size and threads must fit in 32 bits and not be negative");
    }
    if settings.quality < 0 || settings.quality > 255 return null, invalid(tprint("ffmpeg.add_video_stream: bad quality %", settings.quality));
    id := settings.codec;
    // By the path as well as the container, as image2 takes every image type and would put JPEG in a .png.
    if id == .NONE id = C.av_guess_codec(writer.format.oformat, null, temp_c_string(writer.path), null, .VIDEO);
    codec, err := find_encoder(id, settings.encoder_name);
    if err.kind return null, err;

    encoder := C.avcodec_alloc_context3(codec);
    if !encoder return null, to_ffmpeg_error(AVERROR_ENOMEM, "add_video_stream");
    encoder.width = cast(s32) settings.width;
    encoder.height = cast(s32) settings.height;
    encoder.time_base = ifx settings.time_base.num then settings.time_base else C.av_inv_q(settings.frame_rate);
    encoder.framerate = settings.frame_rate;
    encoder.gop_size = cast(s32) settings.gop_size;
    if settings.bit_rate encoder.bit_rate = settings.bit_rate;
    if settings.quality {
        encoder.flags |= C.AV_CODEC_FLAG_QSCALE;
        encoder.global_quality = cast(s32) (settings.quality * C.FF_QP2LAMBDA);
    }
    encoder.thread_count = cast(s32) settings.threads;
    // Square pixels, as from most sources. Unset, it would be 0/1, which most encoders take as unknown, but PNG's writes as is.
    encoder.sample_aspect_ratio = .{ num = 1, den = 1 };
    encoder.pix_fmt = settings.pixel_format;
    if encoder.pix_fmt == .NONE {
        supported: *void;
        count: s32;
        r := C.avcodec_get_supported_config(encoder, codec, .AV_CODEC_CONFIG_PIX_FORMAT, 0, *supported, *count);
        encoder.pix_fmt = ifx r >= 0 && count > 0 then (cast(*Ffmpeg_Pixel_Format) supported).* else .YUV420P;
    }
    // JPEG is full-range by definition.
    if codec.id == .MJPEG encoder.color_range = .JPEG;
    if settings.allow_experimental encoder.strict_std_compliance = C.FF_COMPLIANCE_EXPERIMENTAL;
    stream, stream_error := add_encoded_stream(writer, encoder, codec, settings.options);
    if stream_error.kind return null, stream_error;
    stream.late_frames = settings.late_frames;
    return stream, .{};
}

// Adds an audio stream with its encoder. Add all streams before [begin_writing]. The result belongs to the writer.
add_audio_stream :: (writer: *Media_Writer, settings: Media_Audio_Settings) -> *Media_Output_Stream, Ffmpeg_Error {
    state_error := check_can_add_stream(writer, "add_audio_stream");
    if state_error.kind return null, state_error;
    if !is_size(settings.sample_rate) || !is_size(settings.channels) {
        return null, invalid(tprint("ffmpeg.add_audio_stream: bad format: % Hz, % channels", settings.sample_rate, settings.channels));
    }
    if settings.threads < 0 || settings.threads > S32_MAX return null, invalid("ffmpeg.add_audio_stream: threads must fit in 32 bits and not be negative");
    id := ifx settings.codec != .NONE then settings.codec else writer.format.oformat.audio_codec;
    codec, err := find_encoder(id, settings.encoder_name);
    if err.kind return null, err;

    sample_rate := cast(s32) settings.sample_rate;
    channels := cast(s32) settings.channels;
    encoder := C.avcodec_alloc_context3(codec);
    if !encoder return null, to_ffmpeg_error(AVERROR_ENOMEM, "add_audio_stream");
    encoder.sample_rate = sample_rate;
    C.av_channel_layout_default(*encoder.ch_layout, channels);
    encoder.time_base = .{ num = 1, den = sample_rate };
    if settings.bit_rate encoder.bit_rate = settings.bit_rate;
    encoder.thread_count = cast(s32) settings.threads;
    encoder.sample_fmt = settings.sample_format;
    if encoder.sample_fmt == .NONE {
        supported: *void;
        count: s32;
        r := C.avcodec_get_supported_config(encoder, codec, .AV_CODEC_CONFIG_SAMPLE_FORMAT, 0, *supported, *count);
        encoder.sample_fmt = ifx r >= 0 && count > 0 then (cast(*Ffmpeg_Sample_Format) supported).* else .S16;
    }
    if settings.allow_experimental encoder.strict_std_compliance = C.FF_COMPLIANCE_EXPERIMENTAL;
    stream, stream_error := add_encoded_stream(writer, encoder, codec, settings.options);
    if stream_error.kind return null, stream_error;

    // Encoders want fixed-size frames, and frames arrive in any size. PCM has no fixed size, so it gets a usual one.
    chunk_samples := stream.encoder.frame_size;
    if chunk_samples <= 0 chunk_samples = 1024;
    stream.fifo = C.av_audio_fifo_alloc(stream.encoder.sample_fmt, channels, chunk_samples);
    chunk, chunk_error := alloc_audio_frame(chunk_samples, settings.sample_rate, settings.channels, stream.encoder.sample_fmt);
    stream.chunk = chunk.raw;
    if !stream.fifo || chunk_error.kind return null, to_ffmpeg_error(AVERROR_ENOMEM, "add_audio_stream");
    stream.resampler = make_resampler(settings.sample_rate, settings.channels, stream.encoder.sample_fmt);
    return stream, .{};
}

// Adds a stream whose packets pass through [write_packet] unchanged, without re-encoding, keeping its language and other
// metadata and its disposition. The result belongs to the writer.
add_copy_stream :: (writer: *Media_Writer, source: Media_Stream_Info) -> *Media_Output_Stream, Ffmpeg_Error {
    state_error := check_can_add_stream(writer, "add_copy_stream");
    if state_error.kind return null, state_error;
    if !source.raw return null, invalid("ffmpeg.add_copy_stream: this is a zero Media_Stream_Info");
    raw := C.avformat_new_stream(writer.format, null);
    if !raw return null, to_ffmpeg_error(AVERROR_ENOMEM, "add_copy_stream");
    r := C.avcodec_parameters_copy(raw.codecpar, source.raw.codecpar);
    if r < 0 return null, to_ffmpeg_error(r, "add_copy_stream");
    raw.codecpar.codec_tag = 0;
    raw.time_base = source.time_base;
    raw.avg_frame_rate = source.raw.avg_frame_rate;
    // The container's, which wins over the codec's when they differ, and the muxer refuses a difference.
    if source.raw.sample_aspect_ratio.num {
        raw.sample_aspect_ratio = source.raw.sample_aspect_ratio;
        raw.codecpar.sample_aspect_ratio = source.raw.sample_aspect_ratio;
    }
    raw.disposition = source.raw.disposition;
    r = C.av_dict_copy(*raw.metadata, source.raw.metadata, 0);
    if r < 0 return null, to_ffmpeg_error(r, "add_copy_stream");
    push_allocator(writer.allocator);
    stream := New(Media_Output_Stream);
    stream.index = raw.index;
    stream.raw = raw;
    stream.source_time_base = source.time_base;
    array_add(*writer.streams, stream);
    return stream, .{};
}

// Adds a text subtitle stream to fill with [write_subtitle]. The result belongs to the writer. `codec` must suit the
// container: `.MOV_TEXT` in MP4, `.SUBRIP` or `.ASS` in Matroska, `.SUBRIP` in .srt, `.WEBVTT` in .vtt and WebM.
add_subtitle_stream :: (writer: *Media_Writer, codec: Ffmpeg_Codec_Id, language := "") -> *Media_Output_Stream, Ffmpeg_Error {
    state_error := check_can_add_stream(writer, "add_subtitle_stream");
    if state_error.kind return null, state_error;
    found, err := find_encoder(codec, "");
    if err.kind return null, err;
    encoder := C.avcodec_alloc_context3(found);
    if !encoder return null, to_ffmpeg_error(AVERROR_ENOMEM, "add_subtitle_stream");
    encoder.time_base = C.AV_TIME_BASE_Q;
    // Text encoders read their styles from an ASS header, and need one even if nothing uses it. They free it.
    encoder.subtitle_header = cast(*u8) C.av_strdup(ASS_HEADER.data);
    if !encoder.subtitle_header {
        C.avcodec_free_context(*encoder);
        return null, to_ffmpeg_error(AVERROR_ENOMEM, "add_subtitle_stream");
    }
    encoder.subtitle_header_size = cast(s32) ASS_HEADER.count;
    stream, stream_error := add_encoded_stream(writer, encoder, found, "");
    if stream_error.kind return null, stream_error;
    if language {
        metadata_error := set_metadata(stream, "language", language);
        if metadata_error.kind return null, metadata_error;
    }
    return stream, .{};
}

// Writes one cue to a stream from [add_subtitle_stream]. Cues must come in order of start time. The times count like the
// other streams': `start_seconds` of the writer is taken off, and a cue ending before that is skipped.
write_subtitle :: (writer: *Media_Writer, stream: *Media_Output_Stream, cue: Media_Subtitle) -> Ffmpeg_Error {
    state_error := check_can_write(writer, stream, "write_subtitle");
    if state_error.kind return state_error;
    if !stream.encoder || stream.encoder.codec_type != .SUBTITLE return invalid("ffmpeg.write_subtitle: this isn't a stream from add_subtitle_stream");
    start := cue.start_seconds - writer.start_seconds;
    end := cue.end_seconds - writer.start_seconds;
    if end < 0 return .{};
    if start < 0 start = 0;
    if end < start return invalid("ffmpeg.write_subtitle: the cue ends before it starts");
    return encode_subtitle(writer, stream, start, end, cue.text);
}

// Sets a value of the file's metadata such as "title". Before [begin_writing].
set_metadata :: (writer: *Media_Writer, key: string, value: string) -> Ffmpeg_Error {
    if !writer.format return not_open("set_metadata", "Media_Writer", "create_media");
    if writer.header_written return invalid("ffmpeg.set_metadata: call this before begin_writing");
    return to_ffmpeg_error(C.av_dict_set(*writer.format.metadata, temp_c_string(key), temp_c_string(value), 0), "setting metadata");
}

// Sets a value of a stream's metadata such as "language" or "title". Before [begin_writing].
set_metadata :: (stream: *Media_Output_Stream, key: string, value: string) -> Ffmpeg_Error {
    if !stream || !stream.raw return invalid("ffmpeg.set_metadata: the stream is null");
    return to_ffmpeg_error(C.av_dict_set(*stream.raw.metadata, temp_c_string(key), temp_c_string(value), 0), "setting metadata");
}

// Copies the file's metadata and chapters from an input, as remuxing and transcoding usually should. Before
// [begin_writing], and after setting the writer's `start_seconds`: a chapter wholly before that is left out, and the rest
// move with it. `ffmpeg` does the same unless told not to.
copy_metadata :: (writer: *Media_Writer, source: *Media_File) -> Ffmpeg_Error {
    if !writer.format return not_open("copy_metadata", "Media_Writer", "create_media");
    if !source.format return not_open("copy_metadata", "Media_File", "open_media");
    if writer.header_written return invalid("ffmpeg.copy_metadata: call this before begin_writing");
    r := C.av_dict_copy(*writer.format.metadata, source.format.metadata, 0);
    if r < 0 return to_ffmpeg_error(r, "copying metadata");
    for index: 0..cast(int) source.format.nb_chapters - 1 {
        from := source.format.chapters[index];
        offset := C.av_rescale_q(seconds_to_timestamp(writer.start_seconds), C.AV_TIME_BASE_Q, from.time_base);
        if from.end - offset <= 0 continue;
        chapter := cast(*C.AVChapter) C.av_mallocz(size_of(C.AVChapter));
        if !chapter return to_ffmpeg_error(AVERROR_ENOMEM, "copying chapters");
        chapter.* = .{ id = from.id, time_base = from.time_base, start = max(from.start - offset, 0), end = from.end - offset };
        r = C.av_dict_copy(*chapter.metadata, from.metadata, 0);
        if r >= 0 r = C.av_dynarray_add_nofree(*writer.format.chapters, *writer.chapter_count, chapter);
        if r < 0 {
            C.av_dict_free(*chapter.metadata);
            C.av_free(chapter);
            return to_ffmpeg_error(r, "copying chapters");
        }
        writer.format.nb_chapters = cast(u32) writer.chapter_count;
    }
    return .{};
}

// Opens the file and writes the header. Add all streams first.
begin_writing :: (writer: *Media_Writer) -> Ffmpeg_Error {
    if !writer.format return not_open("begin_writing", "Media_Writer", "create_media");
    if writer.header_written return invalid("ffmpeg.begin_writing: this Media_Writer has already begun");
    if !(writer.format.oformat.flags & C.AVFMT_NOFILE) && !writer.format.pb {
        r := C.avio_open(*writer.format.pb, temp_c_string(writer.path), C.AVIO_FLAG_WRITE);
        if r < 0 return to_ffmpeg_error(r, tprint("opening % for writing", writer.path));
    }
    dictionary: *C.AVDictionary;
    defer C.av_dict_free(*dictionary);
    r: s32;
    if writer.options r = C.av_dict_parse_string(*dictionary, temp_c_string(writer.options), "=", ":", 0);
    if r < 0 return to_ffmpeg_error(r, tprint("reading options of %", writer.path));
    r = C.avformat_write_header(writer.format, *dictionary);
    if r < 0 return to_ffmpeg_error(r, tprint("writing header of %", writer.path));
    writer.header_written = true;
    return refuse_unused_options(dictionary, tprint("writing %", writer.path));
}

// Encodes one frame, which stays the caller's. A video frame that isn't the stream's size or format is scaled, and an
// audio frame in another format or rate is resampled. Audio can come in any amount per call.
//
// Video timestamps: `pts` with `time_base` set is converted, `pts` without `time_base` is taken as the stream's frame
// count, and [MEDIA_NO_TIMESTAMP] continues the count by one. A frame not after the last one, in ticks of the stream's
// `time_base` or `frame_rate`, is an error by default, and the stream's `late_frames` setting says otherwise. For a source
// that's simply copied, set `frame_rate` from it, and `time_base` too for variable frame rate. To repeat a frame or join
// files, use `.NEXT_TICK`, or give [MEDIA_NO_TIMESTAMP] on each frame.
//
// Audio timestamps: the first frame with `pts` and `time_base`, as decoded ones have, places the stream, so that it stays
// in step with video after a [seek]. From there it counts samples, and later timestamps aren't looked at.
//
// A frame before the writer's `start_seconds` is left out, and the rest move back by it. Audio is cut there to the sample.
write_frame :: (writer: *Media_Writer, stream: *Media_Output_Stream, frame: Media_Frame) -> Ffmpeg_Error {
    state_error := check_can_write(writer, stream, "write_frame");
    if state_error.kind return state_error;
    if !stream.encoder return to_ffmpeg_error(AVERROR_EINVAL, "write_frame on a copied stream; use write_packet");
    if !frame.raw return invalid("ffmpeg.write_frame: this is a zero Media_Frame");
    if stream.encoder.codec_type == .SUBTITLE return invalid("ffmpeg.write_frame: this is a subtitle stream; use write_subtitle");
    if stream.encoder.codec_type == .VIDEO {
        if frame.pixel_format == .NONE return invalid("ffmpeg.write_frame: this is a video stream, and that's an audio frame");
        return write_video_frame(writer, stream, frame);
    }
    if frame.sample_format == .NONE return invalid("ffmpeg.write_frame: this is an audio stream, and that's a video frame");
    return write_audio_frame(writer, stream, frame);
}

// Writes an already encoded packet, such as one from [packets], to a stream from [add_copy_stream]. The packet is left
// empty; its data is taken. The writer's `start_seconds` is taken off its timestamps.
write_packet :: (writer: *Media_Writer, stream: *Media_Output_Stream, packet: Media_Packet) -> Ffmpeg_Error {
    state_error := check_can_write(writer, stream, "write_packet");
    if state_error.kind return state_error;
    if stream.encoder return invalid("ffmpeg.write_packet: this stream encodes; use write_frame, or add_copy_stream");
    if !packet.raw return invalid("ffmpeg.write_packet: this is a zero Media_Packet");
    if writer.start_seconds != 0 {
        offset := C.av_rescale_q(seconds_to_timestamp(writer.start_seconds), C.AV_TIME_BASE_Q, stream.source_time_base);
        if packet.raw.pts != MEDIA_NO_TIMESTAMP packet.raw.pts -= offset;
        if packet.raw.dts != MEDIA_NO_TIMESTAMP packet.raw.dts -= offset;
    }
    C.av_packet_rescale_ts(packet.raw, stream.source_time_base, stream.raw.time_base);
    packet.raw.stream_index = cast(s32) stream.index;
    packet.raw.pos = -1;
    return to_ffmpeg_error(C.av_interleaved_write_frame(writer.format, packet.raw), "writing packet");
}

// Flushes all encoders and writes the trailer. Does nothing if that's already been done.
finish_writing :: (writer: *Media_Writer) -> Ffmpeg_Error {
    if !writer.format return not_open("finish_writing", "Media_Writer", "create_media");
    if writer.trailer_written return .{};
    if !writer.header_written return invalid("ffmpeg.finish_writing: call begin_writing first");
    for stream: writer.streams {
        if !stream.encoder || stream.finished || stream.encoder.codec_type == .SUBTITLE continue;
        stream.finished = true;
        if stream.encoder.codec_type == .AUDIO {
            err := flush_audio(writer, stream);
            if err.kind return err;
        }
        err := encode_and_write(writer, stream, null);
        if err.kind return err;
    }
    writer.trailer_written = true;
    return to_ffmpeg_error(C.av_write_trailer(writer.format), tprint("finishing %", writer.path));
}

// Closes an output, frees what it holds under the allocator it was created with, and zeroes it. Safe twice, and on a zero
// or failed value. Without [finish_writing] first, the file is left incomplete.
close :: (writer: *Media_Writer) {
    if !writer.allocator.proc return;
    push_allocator(writer.allocator);
    for stream: writer.streams {
        C.avcodec_free_context(*stream.encoder);
        close(*stream.scaler);
        close(*stream.resampler);
        if stream.fifo C.av_audio_fifo_free(stream.fifo);
        C.av_frame_free(*stream.chunk);
        free(stream);
    }
    array_free(writer.streams);
    if writer.format {
        if writer.custom_io {
            writer.format.pb = null;
            C.av_freep(*writer.custom_io.buffer);
            C.avio_context_free(*writer.custom_io);
        } else if writer.format.pb && !(writer.format.oformat.flags & C.AVFMT_NOFILE) {
            C.avio_closep(*writer.format.pb);
        }
        C.avformat_free_context(writer.format);
    }
    C.av_packet_free(*writer.packet);
    if writer.stream_sink free(writer.stream_sink);
    free(writer.path);
    free(writer.options);
    writer.* = .{};
}

#scope_file

// ---- Shared internals ------------------------------------------------------------------------------------------------

AVERROR_EOF :: C.AVERROR_EOF;
AVERROR_EAGAIN :: C.AVERROR_EAGAIN;
AVERROR_EINVAL :: C.AVERROR_EINVAL;
AVERROR_ENOMEM :: C.AVERROR_ENOMEM;
AVERROR_ENOENT :: C.AVERROR_ENOENT;
AVERROR_INVALIDDATA :: C.AVERROR_INVALIDDATA;
AVERROR_STREAM_NOT_FOUND :: C.AVERROR_STREAM_NOT_FOUND;
AVERROR_DECODER_NOT_FOUND :: C.AVERROR_DECODER_NOT_FOUND;
AVERROR_ENCODER_NOT_FOUND :: C.AVERROR_ENCODER_NOT_FOUND;
AVERROR_DEMUXER_NOT_FOUND :: C.AVERROR_DEMUXER_NOT_FOUND;
AVERROR_MUXER_NOT_FOUND :: C.AVERROR_MUXER_NOT_FOUND;
AVERROR_FILTER_NOT_FOUND :: C.AVERROR_FILTER_NOT_FOUND;
AVERROR_PROTOCOL_NOT_FOUND :: C.AVERROR_PROTOCOL_NOT_FOUND;
AVERROR_OPTION_NOT_FOUND :: C.AVERROR_OPTION_NOT_FOUND;
AVERROR_BSF_NOT_FOUND :: C.AVERROR_BSF_NOT_FOUND;

BUFFERSRC_KEEP_REF :: 8; // AV_BUFFERSRC_FLAG_KEEP_REF, an enum the generator leaves anonymous
STREAM_BUFFER_SIZE :: 32768;

// What the text subtitle encoders need to be told about styles, with FFmpeg's usual default.
ASS_HEADER :: "[Script Info]\nScriptType: v4.00+\nPlayResX: 384\nPlayResY: 288\n\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\nStyle: Default,Arial,16,&Hffffff,&Hffffff,&H0,&H0,0,0,0,0,100,100,0,0,1,1,0,2,10,10,10,1\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n\0";

// An error for misusing this module, with a message saying how.
invalid :: (message: string) -> Ffmpeg_Error {
    return .{ .INVALID_ARGUMENT, AVERROR_EINVAL, message };
}

// The error for a zero, failed or closed value.
not_open :: (procedure: string, type: string, opener: string) -> Ffmpeg_Error {
    return invalid(tprint("ffmpeg.%: this % isn't open; get one from %", procedure, type, opener));
}

// Whether a size is above zero and fits the C API's s32.
is_size :: (value: int) -> bool {
    return value > 0 && value <= S32_MAX;
}

wrap_frame :: (raw: *C.AVFrame, owned := false) -> Media_Frame {
    frame: Media_Frame;
    frame.raw = raw;
    if !raw return frame;
    frame.owned = owned;
    if raw.width > 0 frame.pixel_format = cast(Ffmpeg_Pixel_Format) raw.format;
    else frame.sample_format = cast(Ffmpeg_Sample_Format) raw.format;
    return frame;
}

// ---- Reading internals ---------------------------------------------------------------------------------------------

finish_open :: (media: *Media_File, name: string) -> Media_File, Ffmpeg_Error {
    r := C.avformat_find_stream_info(media.format, null);
    if r < 0 {
        err := to_ffmpeg_error(r, tprint("reading stream info of %", name));
        close(media);
        return media.*, err;
    }
    media.packet = C.av_packet_alloc();
    media.frame = C.av_frame_alloc();
    media.kept_frame = C.av_frame_alloc();
    if !media.packet || !media.frame || !media.kept_frame {
        close(media);
        return media.*, to_ffmpeg_error(AVERROR_ENOMEM, "opening media");
    }
    count := media.format.nb_streams;
    media.streams = NewArray(count, Media_Stream_Info);
    media.decoders = NewArray(count, *C.AVCodecContext);
    media.draining = NewArray(count, bool);
    for *media.streams it.* = describe_stream(media.format.streams[it_index]);
    media.container_name = to_string(media.format.iformat.name);
    if media.format.duration != MEDIA_NO_TIMESTAMP media.duration_seconds = (cast(float64) media.format.duration) / C.AV_TIME_BASE;
    if media.format.start_time != MEDIA_NO_TIMESTAMP media.start_seconds = (cast(float64) media.format.start_time) / C.AV_TIME_BASE;
    media.bit_rate = media.format.bit_rate;
    media.chapters = NewArray(media.format.nb_chapters, Media_Chapter);
    for *media.chapters {
        chapter := media.format.chapters[it_index];
        it.start_seconds = to_seconds(chapter.start, chapter.time_base);
        it.end_seconds = to_seconds(chapter.end, chapter.time_base);
        it.title = dictionary_value(chapter.metadata, "title");
    }
    return media.*, .{};
}

describe_stream :: (stream: *C.AVStream) -> Media_Stream_Info {
    par := stream.codecpar;
    info: Media_Stream_Info;
    info.raw = stream;
    info.index = stream.index;
    info.kind = cast(Media_Kind) par.codec_type;
    info.codec_id = par.codec_id;
    info.codec_name = codec_name(par.codec_id);
    info.time_base = stream.time_base;
    info.duration_seconds = to_seconds(stream.duration, stream.time_base);
    info.frame_count = stream.nb_frames;
    info.bit_rate = par.bit_rate;
    info.language = dictionary_value(stream.metadata, "language");
    info.title = dictionary_value(stream.metadata, "title");
    info.disposition = cast(Media_Disposition) stream.disposition;
    info.pixel_format = .NONE;
    info.sample_format = .NONE;
    if info.kind == .VIDEO {
        info.width = par.width;
        info.height = par.height;
        info.pixel_format = cast(Ffmpeg_Pixel_Format) par.format;
        info.frame_rate = stream.avg_frame_rate;
        if !info.frame_rate.num info.frame_rate = stream.r_frame_rate;
        info.sample_aspect_ratio = ifx stream.sample_aspect_ratio.num then stream.sample_aspect_ratio else par.sample_aspect_ratio;
        info.rotation_degrees = display_rotation(par);
    } else if info.kind == .AUDIO {
        info.sample_rate = par.sample_rate;
        info.channels = par.ch_layout.nb_channels;
        info.sample_format = cast(Ffmpeg_Sample_Format) par.format;
    }
    return info;
}

// How far to turn a stream's picture clockwise to show it, from its display matrix, to the nearest quarter turn. The
// matrix is a 3x3 of 16.16 values whose top-left 2x2 is a rotation, and FFmpeg's own angle for it runs counterclockwise.
display_rotation :: (par: *C.AVCodecParameters) -> int {
    data := C.av_packet_side_data_get(par.coded_side_data, par.nb_coded_side_data, .AV_PKT_DATA_DISPLAYMATRIX);
    if !data || data.size < 36 return 0;
    matrix := cast(*s32) data.data;
    if matrix[0] == 0 && matrix[1] == 0 return 0;
    counterclockwise := -atan2(cast(float64) matrix[1], cast(float64) matrix[0]) * 180 / PI;
    quarter_turns := cast(int) floor((-counterclockwise / 90) + 0.5);
    return (((quarter_turns % 4) + 4) % 4) * 90;
}

layout_text :: (layout: *C.AVChannelLayout) -> string {
    text: [128] u8;
    r := C.av_channel_layout_describe(layout, text.data, text.count);
    if r <= 0 return "";
    return copy_temporary_string(to_string(text.data));
}

// Whether frames can come out of a stream. The decoder calls abort on anything else.
has_frames :: (stream: Media_Stream_Info) -> bool {
    return stream.kind == .VIDEO || stream.kind == .AUDIO;
}

// A packet with nothing in it. Ogg gives one for a repeated Theora frame, and for a decoder it's a mistake if it has a
// buffer, and the end of the stream if it hasn't.
is_empty_packet :: (packet: *C.AVPacket) -> bool {
    return packet && packet.size == 0 && packet.side_data_elems == 0;
}

seconds_to_timestamp :: (seconds: float64) -> s64 {
    return cast(s64) floor(seconds * C.AV_TIME_BASE + 0.5);
}

// Options are removed from the dictionary as they're taken, so what's left wasn't known.
refuse_unused_options :: (dictionary: *C.AVDictionary, doing: string) -> Ffmpeg_Error {
    left := C.av_dict_iterate(dictionary, null);
    if !left return .{};
    return .{ .NOT_FOUND, AVERROR_OPTION_NOT_FOUND, tprint("%: no option named %", doing, to_string(left.key)) };
}

// A cue from a packet, or false if it doesn't complete one. A failure goes to `last_error`.
decode_subtitle_packet :: (media: *Media_File, decoder: *C.AVCodecContext, packet: Media_Packet) -> Media_Subtitle, bool {
    decoded: C.AVSubtitle;
    got: s32;
    r := C.avcodec_decode_subtitle2(decoder, *decoded, *got, packet.raw);
    if r < 0 {
        media.last_error = to_ffmpeg_error(r, tprint("decoding stream %", packet.stream_index));
        return .{}, false;
    }
    if !got return .{}, false;
    defer C.avsubtitle_free(*decoded);

    media.subtitle_text.count = 0;
    for index: 0..cast(int) decoded.num_rects - 1 {
        rect := decoded.rects[index];
        if media.subtitle_text.count array_add(*media.subtitle_text, #char "\n");
        if rect.text append_plain_text(*media.subtitle_text, to_string(rect.text));
        else if rect.ass append_plain_text(*media.subtitle_text, ass_event_text(to_string(rect.ass)));
    }
    time_base := media.streams[packet.stream_index].time_base;
    start := ifx decoded.pts != MEDIA_NO_TIMESTAMP then (cast(float64) decoded.pts) / C.AV_TIME_BASE else to_seconds(packet.pts, time_base);
    cue: Media_Subtitle;
    cue.start_seconds = start + (cast(float64) decoded.start_display_time) / 1000;
    cue.end_seconds = cue.start_seconds;
    if decoded.end_display_time != U32_MAX cue.end_seconds = start + (cast(float64) decoded.end_display_time) / 1000;
    cue.text = to_string(media.subtitle_text.data, media.subtitle_text.count);
    return cue, true;
}

// The Text of an ASS event, "ReadOrder,Layer,Style,Name,MarginL,MarginR,MarginV,Effect,Text", which is what decoders give.
ass_event_text :: (event: string) -> string {
    commas := 0;
    for 0..event.count - 1 {
        if event[it] != #char "," continue;
        commas += 1;
        if commas == 8 return string.{ event.count - it - 1, event.data + it + 1 };
    }
    return "";
}

// ASS text as plain text: `{\\...}` overrides out, `\N` and `\n` to line breaks, `\h` to a space, and `\{`, `\}` and `\\` to
// themselves, which is how a decoder writes those in the source's text.
append_plain_text :: (out: *[..] u8, text: string) {
    i := 0;
    while i < text.count {
        c := text[i];
        if c == #char "{" {
            closing := i + 1;
            while closing < text.count && text[closing] != #char "}" closing += 1;
            // Only a block with a tag in it is one, or an empty one, which FFmpeg writes as a separator. `ffmpeg` keeps others.
            is_override := closing == i + 1;
            for i + 1..closing - 1 if closing < text.count && text[it] == #char "\\" is_override = true;
            if closing < text.count && is_override {
                i = closing + 1;
                continue;
            }
        }
        if c == #char "\\" && i + 1 < text.count {
            next := text[i + 1];
            if next == #char "N" || next == #char "n" || next == #char "h" {
                array_add(out, cast(u8) (ifx next == #char "h" then #char " " else #char "\n"));
                i += 2;
                continue;
            }
            if next == #char "{" || next == #char "}" || next == #char "\\" {
                array_add(out, next);
                i += 2;
                continue;
            }
        }
        array_add(out, c);
        i += 1;
    }
}

// Whether an hls writer's segments are fragmented MP4, as the muxer itself reads its options: FFmpeg takes
// `hls_segment_type=fmp4` or `=1`. The muxer applies the options again when the header is written, to the same value.
hls_writes_fmp4 :: (writer: *Media_Writer) -> bool {
    HLS_SEGMENT_TYPE_FMP4 :: 1; // SEGMENT_TYPE_FMP4 in libavformat/hlsenc.c
    if !writer.format.priv_data return false;
    if writer.options {
        dictionary: *C.AVDictionary;
        defer C.av_dict_free(*dictionary);
        if C.av_dict_parse_string(*dictionary, temp_c_string(writer.options), "=", ":", 0) >= 0 {
            entry := C.av_dict_get(dictionary, "hls_segment_type", null, 0);
            // A value the muxer refuses is left for begin_writing to report.
            if entry C.av_opt_set(writer.format.priv_data, "hls_segment_type", entry.value, 0);
        }
    }
    value: s64;
    if C.av_opt_get_int(writer.format.priv_data, "hls_segment_type", 0, *value) < 0 return false;
    return value == HLS_SEGMENT_TYPE_FMP4;
}

dictionary_value :: (dictionary: *C.AVDictionary, key: string) -> string {
    entry := C.av_dict_get(dictionary, temp_c_string(key), null, 0);
    if !entry return "";
    return to_string(entry.value);
}

// Being cancelled stays the reason: what's left in the decoder is cut short by it, and it complains.
note_decode_error :: (media: *Media_File, code: s32, stream_index: int) {
    if media.last_error.kind != .CANCELLED media.last_error = to_ffmpeg_error(code, tprint("decoding stream %", stream_index));
}

// A frame, or `done` when the decoder has finished. Neither means it needs another packet.
receive_decoded :: (media: *Media_File, stream_index: int, decoder: *C.AVCodecContext) -> frame: Media_Frame, done: bool {
    frame := media.frame;
    C.av_frame_unref(frame);
    r := C.avcodec_receive_frame(decoder, frame);
    if r == 0 {
        if frame.best_effort_timestamp != MEDIA_NO_TIMESTAMP frame.pts = frame.best_effort_timestamp;
        frame.time_base = media.streams[stream_index].time_base;
        return wrap_frame(frame), false;
    }
    if r == AVERROR_EAGAIN return .{}, false;
    if r == AVERROR_EOF return .{}, true;
    note_decode_error(media, r, stream_index);
    return .{}, true;
}

codec_names :: (encoders: bool) -> [] string {
    out: [..] string;
    opaque: *void;
    while true {
        codec := C.av_codec_iterate(*opaque);
        if !codec break;
        if (C.av_codec_is_encoder(codec) != 0) == encoders array_add(*out, to_string(codec.name));
    }
    return out;
}

// ---- Memory input --------------------------------------------------------------------------------------------------

Memory_Source :: struct {
    data: [] u8;
    position: s64;
}

memory_read :: (opaque: *void, buffer: *u8, size: s32) -> s32 #c_call {
    source := cast(*Memory_Source) opaque;
    remaining := source.data.count - source.position;
    if remaining <= 0 return AVERROR_EOF;
    count := ifx remaining < size then remaining else cast(s64) size;
    new_context: #Context;
    push_context new_context {
        memcpy(buffer, source.data.data + source.position, count);
    }
    source.position += count;
    return cast(s32) count;
}

memory_seek :: (opaque: *void, offset: s64, whence: s32) -> s64 #c_call {
    AVSEEK_SIZE :: 0x10000;
    source := cast(*Memory_Source) opaque;
    if whence & AVSEEK_SIZE return source.data.count;
    base: s64;
    mode := whence & 3;
    if mode == 1 base = source.position;
    else if mode == 2 base = source.data.count;
    target := base + offset;
    if target < 0 || target > source.data.count return AVERROR_EINVAL;
    source.position = target;
    return target;
}

// ---- Callback input and output -------------------------------------------------------------------------------------

Stream_Callbacks :: struct {
    read: Media_Read_Proc;
    write: Media_Write_Proc;
    seek: Media_Seek_Proc;
    user_data: *void;
    caller_context: #Context;
}

// A callback's failure, whatever number it gave, as FFmpeg's error for being told to stop.
stream_read :: (opaque: *void, buffer: *u8, size: s32) -> s32 #c_call {
    callbacks := cast(*Stream_Callbacks) opaque;
    result: int;
    push_context callbacks.caller_context {
        into: [] u8;
        into.data = buffer;
        into.count = size;
        result = callbacks.read(callbacks.user_data, into);
    }
    if result < 0 return C.AVERROR_EXIT;
    if result == 0 return AVERROR_EOF;
    return cast(s32) result;
}

stream_write :: (opaque: *void, buffer: *u8, size: s32) -> s32 #c_call {
    callbacks := cast(*Stream_Callbacks) opaque;
    result: int;
    push_context callbacks.caller_context {
        data: [] u8;
        data.data = buffer;
        data.count = size;
        result = callbacks.write(callbacks.user_data, data);
    }
    if result < 0 return C.AVERROR_EXIT;
    return size;
}

stream_seek :: (opaque: *void, offset: s64, whence: s32) -> s64 #c_call {
    AVSEEK_SIZE :: 0x10000;
    callbacks := cast(*Stream_Callbacks) opaque;
    result: s64;
    push_context callbacks.caller_context {
        if whence & AVSEEK_SIZE {
            // FFmpeg asks for the size, which a seek to the end gives. The position goes back as it was.
            position := callbacks.seek(callbacks.user_data, 0, .CURRENT);
            result = callbacks.seek(callbacks.user_data, 0, .END);
            if position >= 0 callbacks.seek(callbacks.user_data, position, .START);
        } else {
            result = callbacks.seek(callbacks.user_data, offset, cast(Media_Seek_From) (whence & 3));
        }
    }
    return result;
}

// ---- Logging internals ---------------------------------------------------------------------------------------------

log_handler: Ffmpeg_Log_Handler;
forwarded_logger: type_of(context.logger);
forwarded_logger_data: *void;

// FFmpeg logs from threads it made, so the only context to use is a new one. A bare #Context has no temporary storage,
// where `tprint` and `log` would allocate for good, so this gives it some.
with_callback_context :: (body: Code) #expand {
    new_context: #Context;
    push_context new_context {
        page: [4096] u8 = ---;
        storage: Temporary_Storage_Paged_Alloc;
        storage.data = page.data;
        storage.size = page.count;
        context.temporary_storage = *storage.base;
        defer reset_temporary_storage();
        #insert body;
    }
}

// va_list goes through as an opaque pointer to av_log_format_line2, FFmpeg's own formatter, so this needs no libc
// vsnprintf (which UCRT doesn't export) and no knowledge of va_list. See c/c_extra.jai for why that's portable.
log_trampoline :: (avcl: *void, level: s32, fmt: *u8, vl: *void) #c_call {
    if level > C.av_log_get_level() return;
    handler := log_handler;
    if !handler return;
    line: [1024] u8 = ---;
    print_prefix: s32; // 0: only the message; the component comes separately
    C.av_log_format_line2(avcl, level, fmt, vl, line.data, line.count, *print_prefix);
    component: *u8;
    if avcl {
        class := (cast(**C.AVClass) avcl).*;
        if class && class.item_name component = class.item_name(avcl);
    }
    with_callback_context(#code {
        message := to_string(line.data);
        while message.count && message[message.count - 1] == #char "\n" message.count -= 1;
        if message.count handler(cast(Ffmpeg_Log_Level) level, ifx component then to_string(component) else "", message);
    });
}

forward_to_logger :: (level: Ffmpeg_Log_Level, component: string, message: string) {
    context.logger = forwarded_logger;
    context.logger_data = forwarded_logger_data;
    flags: Log_Flags;
    if level <= .ERROR flags = .ERROR;
    else if level == .WARNING flags = .WARNING;
    else if level <= .VERBOSE flags = .VERBOSE_ONLY;
    else flags = .VERY_VERBOSE_ONLY;
    if component log("%: %", component, message, flags = flags);
    else log("%", message, flags = flags);
}

// ---- Writing internals ---------------------------------------------------------------------------------------------

check_can_add_stream :: (writer: *Media_Writer, procedure: string) -> Ffmpeg_Error {
    if !writer.format return not_open(procedure, "Media_Writer", "create_media");
    if writer.header_written return invalid(tprint("ffmpeg.%: add all streams before begin_writing", procedure));
    return .{};
}

check_can_write :: (writer: *Media_Writer, stream: *Media_Output_Stream, procedure: string) -> Ffmpeg_Error {
    if !writer.format return not_open(procedure, "Media_Writer", "create_media");
    if !writer.header_written return invalid(tprint("ffmpeg.%: call begin_writing first", procedure));
    if writer.trailer_written return invalid(tprint("ffmpeg.%: finish_writing has already run", procedure));
    if !stream return invalid(tprint("ffmpeg.%: the stream is null", procedure));
    if stream.index < 0 || stream.index >= writer.streams.count || writer.streams[stream.index] != stream {
        return invalid(tprint("ffmpeg.%: that stream belongs to another writer", procedure));
    }
    return .{};
}

find_encoder :: (id: Ffmpeg_Codec_Id, name: string) -> *C.AVCodec, Ffmpeg_Error {
    codec: *C.AVCodec;
    if name {
        codec = C.avcodec_find_encoder_by_name(temp_c_string(name));
        if !codec return null, to_ffmpeg_error(AVERROR_ENCODER_NOT_FOUND, tprint("finding encoder %", name));
        return codec, .{};
    }
    if id == .NONE return null, to_ffmpeg_error(AVERROR_ENCODER_NOT_FOUND, "this container has no default codec of that kind");
    codec = C.avcodec_find_encoder(id);
    if !codec return null, to_ffmpeg_error(AVERROR_ENCODER_NOT_FOUND, tprint("finding encoder for %, which this build doesn't include", codec_name(id)));
    return codec, .{};
}

add_encoded_stream :: (writer: *Media_Writer, encoder_in: *C.AVCodecContext, codec: *C.AVCodec, options: string) -> *Media_Output_Stream, Ffmpeg_Error {
    encoder := encoder_in;
    // The hls muxer asks for global headers, for its fragmented MP4 segments. MPEG-TS has nowhere to keep them, and an MPEG-4
    // encoder asked for them leaves the stream without any, so no segment could be decoded.
    in_mpegts_segments := to_string(writer.format.oformat.name) == "hls" && !hls_writes_fmp4(writer);
    if writer.format.oformat.flags & C.AVFMT_GLOBALHEADER && !in_mpegts_segments encoder.flags |= C.AV_CODEC_FLAG_GLOBAL_HEADER;
    dictionary: *C.AVDictionary;
    defer C.av_dict_free(*dictionary);
    r: s32;
    if options r = C.av_dict_parse_string(*dictionary, temp_c_string(options), "=", ":", 0);
    if r >= 0 r = C.avcodec_open2(encoder, codec, *dictionary);
    doing := tprint("opening encoder %", to_string(codec.name));
    if r < 0 {
        C.avcodec_free_context(*encoder);
        return null, to_ffmpeg_error(r, doing);
    }
    unused := refuse_unused_options(dictionary, doing);
    if unused.kind {
        C.avcodec_free_context(*encoder);
        return null, unused;
    }

    raw := C.avformat_new_stream(writer.format, null);
    if !raw {
        C.avcodec_free_context(*encoder);
        return null, to_ffmpeg_error(AVERROR_ENOMEM, doing);
    }
    r = C.avcodec_parameters_from_context(raw.codecpar, encoder);
    if r < 0 {
        C.avcodec_free_context(*encoder);
        return null, to_ffmpeg_error(r, doing);
    }
    raw.time_base = encoder.time_base;
    raw.avg_frame_rate = encoder.framerate;

    // Under the writer's allocator, whatever is current now, as close frees these there.
    push_allocator(writer.allocator);
    stream := New(Media_Output_Stream);
    stream.index = raw.index;
    stream.raw = raw;
    stream.encoder = encoder;
    if encoder.codec_type == .VIDEO {
        stream.scaler = make_scaler(encoder.width, encoder.height, encoder.pix_fmt);
        stream.scaler.target_range = encoder.color_range;
    }
    array_add(*writer.streams, stream);
    return stream, .{};
}

// Sends one frame (or null to flush) and writes every packet the encoder gives back.
encode_and_write :: (writer: *Media_Writer, stream: *Media_Output_Stream, frame: *C.AVFrame) -> Ffmpeg_Error {
    r := C.avcodec_send_frame(stream.encoder, frame);
    if r < 0 return to_ffmpeg_error(r, tprint("encoding stream %", stream.index));
    packet := writer.packet;
    while true {
        r = C.avcodec_receive_packet(stream.encoder, packet);
        if r == AVERROR_EAGAIN || r == AVERROR_EOF return .{};
        if r < 0 return to_ffmpeg_error(r, tprint("encoding stream %", stream.index));
        C.av_packet_rescale_ts(packet, stream.encoder.time_base, stream.raw.time_base);
        packet.stream_index = cast(s32) stream.index;
        r = C.av_interleaved_write_frame(writer.format, packet);
        if r < 0 return to_ffmpeg_error(r, tprint("writing stream %", stream.index));
    }
    return .{};
}

encode_subtitle :: (writer: *Media_Writer, stream: *Media_Output_Stream, start: float64, end: float64, text: string) -> Ffmpeg_Error {
    // Encoders take an ASS event, so the text gets the eight fields before it, and its line breaks spelled as ASS does.
    event: String_Builder;
    event.allocator = temp;
    append(*event, "0,0,Default,,0,0,0,,");
    for 0..text.count - 1 {
        if text[it] == #char "\n" append(*event, "\\N");
        else if text[it] != #char "\r" append(*event, text[it]);
    }
    rect: C.AVSubtitleRect;
    rect.type = .SUBTITLE_ASS;
    rect.ass = temp_c_string(builder_to_string(*event,, temp));
    rect_pointer := *rect;
    subtitle: C.AVSubtitle;
    subtitle.format = 1; // text
    subtitle.num_rects = 1;
    subtitle.rects = *rect_pointer;
    subtitle.pts = seconds_to_timestamp(start);
    subtitle.end_display_time = cast(u32) floor((end - start) * 1000 + 0.5);

    buffer: [65536] u8 = ---;
    size := C.avcodec_encode_subtitle(stream.encoder, buffer.data, buffer.count, *subtitle);
    if size < 0 return to_ffmpeg_error(size, tprint("encoding stream %", stream.index));
    packet := writer.packet;
    r := C.av_new_packet(packet, size);
    if r < 0 return to_ffmpeg_error(r, tprint("encoding stream %", stream.index));
    memcpy(packet.data, buffer.data, size);
    packet.pts = C.av_rescale_q(subtitle.pts, C.AV_TIME_BASE_Q, stream.raw.time_base);
    packet.dts = packet.pts;
    packet.duration = C.av_rescale_q(seconds_to_timestamp(end - start), C.AV_TIME_BASE_Q, stream.raw.time_base);
    packet.stream_index = cast(s32) stream.index;
    return to_ffmpeg_error(C.av_interleaved_write_frame(writer.format, packet), tprint("writing stream %", stream.index));
}

write_video_frame :: (writer: *Media_Writer, stream: *Media_Output_Stream, frame_in: Media_Frame) -> Ffmpeg_Error {
    frame := frame_in;
    encoder := stream.encoder;
    if frame.width != encoder.width || frame.height != encoder.height || frame.pixel_format != encoder.pix_fmt || range_differs(frame, encoder) {
        scaled, err := scale_frame(*stream.scaler, frame);
        if err.kind return err;
        frame = scaled;
    }

    pts := stream.next_pts;
    if frame.pts != MEDIA_NO_TIMESTAMP {
        pts = frame.pts;
        if frame.time_base.num pts = C.av_rescale_q(pts, frame.time_base, encoder.time_base);
        if writer.start_seconds != 0 {
            // In the frame's own time, as the stream's ticks can round a frame before the start to be on it.
            if frame.time_base.num && frame_seconds(frame) < writer.start_seconds - 0.000001 return .{};
            pts -= C.av_rescale_q(seconds_to_timestamp(writer.start_seconds), C.AV_TIME_BASE_Q, encoder.time_base);
            if pts < 0 {
                if frame.time_base.num pts = 0; // Rounded down past it.
                else return .{};
            }
        }
        // A muxer refuses a timestamp that doesn't go forward, so someone has to choose: see Media_Late_Frames.
        if pts <= stream.last_pts {
            if #complete stream.late_frames == {
                case .ERROR;
                    return invalid(tprint("ffmpeg.write_frame: the frame at % s isn't after the last one on stream %, at tick % of %/%. Set the stream's frame_rate from the source, or late_frames to .DROP or .NEXT_TICK", frame_seconds(frame), stream.index, stream.last_pts, encoder.time_base.num, encoder.time_base.den));
                case .DROP;
                    stream.dropped_frames += 1;
                    return .{};
                case .NEXT_TICK;
                    pts = stream.last_pts + 1;
            }
        }
    }
    stream.last_pts = pts;
    stream.next_pts = pts + 1;

    // The encoder takes its own reference when sent, so the caller's frame can be put back as it was.
    saved_pts, saved_type, saved_quality := frame.pts, frame.pict_type, frame.quality;
    frame.pts = pts;
    frame.pict_type = .AV_PICTURE_TYPE_NONE; // a decoder's frame types would force the encoder's hand
    // A fixed quantizer is read from each frame, and encoders don't copy it from their own setting.
    if encoder.flags & C.AV_CODEC_FLAG_QSCALE frame.quality = encoder.global_quality;
    err := encode_and_write(writer, stream, frame.raw);
    frame.pts = saved_pts;
    frame.pict_type = saved_type;
    frame.quality = saved_quality;
    return err;
}

// The same samples without the first `skip`, as a new reference to them.
trim_audio_front :: (source: *C.AVFrame, skip: s32) -> *C.AVFrame {
    trimmed := C.av_frame_clone(source);
    if !trimmed return null;
    format := cast(Ffmpeg_Sample_Format) source.format;
    is_planar := C.av_sample_fmt_is_planar(format) != 0;
    channels := source.ch_layout.nb_channels;
    step := cast(int) skip * C.av_get_bytes_per_sample(format) * (ifx is_planar then 1 else channels);
    for 0..(ifx is_planar then channels else 1) - 1 trimmed.extended_data[it] += step;
    trimmed.nb_samples -= skip;
    return trimmed;
}

write_audio_frame :: (writer: *Media_Writer, stream: *Media_Output_Stream, frame_in: Media_Frame) -> Ffmpeg_Error {
    frame := frame_in;
    encoder := stream.encoder;
    trimmed: *C.AVFrame;
    defer C.av_frame_free(*trimmed);
    if !stream.placed {
        // Where a decoded stream starts, so that it stays in step with video. A negative time is an encoder's priming.
        if frame.pts != MEDIA_NO_TIMESTAMP && frame.time_base.num {
            first := C.av_rescale_q(frame.pts, frame.time_base, encoder.time_base);
            first -= C.av_rescale_q(seconds_to_timestamp(writer.start_seconds), C.AV_TIME_BASE_Q, encoder.time_base);
            if !(writer.start_seconds == 0) && first < 0 {     // not !=, which is false with a NaN beside && on the official compiler
                // Before the start of the clip. Wholly, and it isn't wanted. In part, and it starts the clip without that part.
                skip := C.av_rescale_q_rnd(-first, encoder.time_base, .{ 1, frame.sample_rate }, .AV_ROUND_NEAR_INF);
                if skip >= frame.nb_samples return .{};
                trimmed = trim_audio_front(frame.raw, cast(s32) skip);
                if !trimmed return to_ffmpeg_error(AVERROR_ENOMEM, "cutting audio");
                frame = wrap_frame(trimmed);
                first = 0;
            }
            stream.next_pts = max(first, 0);
        }
        stream.placed = true;
    }
    needs_conversion := stream.resampler.context_ != null
        || frame.sample_format != encoder.sample_fmt
        || frame.sample_rate != encoder.sample_rate
        || frame.ch_layout.nb_channels != encoder.ch_layout.nb_channels;
    if needs_conversion {
        converted, err := resample_frame(*stream.resampler, frame);
        if err.kind return err;
        frame = converted;
    }
    if frame.nb_samples {
        r := C.av_audio_fifo_write(stream.fifo, cast(**void) frame.extended_data, frame.nb_samples);
        if r < 0 return to_ffmpeg_error(r, "buffering audio");
    }
    while C.av_audio_fifo_size(stream.fifo) >= stream.chunk.nb_samples {
        err := write_audio_chunk(writer, stream, stream.chunk.nb_samples);
        if err.kind return err;
    }
    return .{};
}

SWS_CS_DEFAULT :: 5;

make_range_converter :: (width: s32, height: s32, format: Ffmpeg_Pixel_Format, source_full: bool, target_full: bool, flags: s32) -> *C.SwsContext {
    converter := C.sws_alloc_context();
    if !converter return null;
    Setting :: struct { name: *u8; value: s64; }
    settings := Setting.[
        .{ "srcw".data, width }, .{ "srch".data, height }, .{ "src_format".data, cast(s64) format },
        .{ "dstw".data, width }, .{ "dsth".data, height }, .{ "dst_format".data, cast(s64) format },
        .{ "src_range".data, ifx source_full then 1 else 0 }, .{ "dst_range".data, ifx target_full then 1 else 0 },
        .{ "sws_flags".data, flags },
    ];
    for settings {
        if C.av_opt_set_int(converter, it.name, it.value, 0) < 0 {
            C.sws_freeContext(converter);
            return null;
        }
    }
    if C.sws_init_context(converter, null, null) < 0 {
        C.sws_freeContext(converter);
        return null;
    }
    return converter;
}

is_full_range_format :: (format: Ffmpeg_Pixel_Format) -> bool {
    return format == .YUVJ420P || format == .YUVJ422P || format == .YUVJ444P || format == .YUVJ440P || format == .YUVJ411P || format == .GRAY8;
}

// Whether a YUV frame's values mean something else in the encoder's range. Untagged YUV is limited range, except formats
// such as yuvj420p, which say they are full. An untagged encoder writes what players read as limited.
range_differs :: (frame: Media_Frame, encoder: *C.AVCodecContext) -> bool {
    description := C.av_pix_fmt_desc_get(frame.pixel_format);
    if !description || description.flags & C.AV_PIX_FMT_FLAG_RGB || description.nb_components < 3 return false;
    is_full := frame.color_range == .JPEG || is_full_range_format(frame.pixel_format);
    return is_full != (encoder.color_range == .JPEG || is_full_range_format(encoder.pix_fmt));
}

// Encodes `samples` from the FIFO in one frame. The chunk is reset to its full size afterwards.
write_audio_chunk :: (writer: *Media_Writer, stream: *Media_Output_Stream, samples: s32) -> Ffmpeg_Error {
    chunk := stream.chunk;
    full_size := chunk.nb_samples;
    defer chunk.nb_samples = full_size;
    r := C.av_frame_make_writable(chunk);
    if r < 0 return to_ffmpeg_error(r, "encoding audio");
    r = C.av_audio_fifo_read(stream.fifo, cast(**void) chunk.extended_data, samples);
    if r < 0 return to_ffmpeg_error(r, "encoding audio");
    chunk.nb_samples = samples;
    // An encoder that can't take a short last frame gets the rest of it as silence.
    SMALL_LAST_FRAME :: 1 << 6;
    VARIABLE_FRAME_SIZE :: 1 << 16;
    capabilities := stream.encoder.codec.capabilities;
    if samples < full_size && !(capabilities & (SMALL_LAST_FRAME | VARIABLE_FRAME_SIZE)) {
        C.av_samples_set_silence(chunk.extended_data, samples, full_size - samples, chunk.ch_layout.nb_channels, cast(Ffmpeg_Sample_Format) chunk.format);
        chunk.nb_samples = full_size;
    }
    chunk.pts = stream.next_pts;
    stream.next_pts += chunk.nb_samples;
    return encode_and_write(writer, stream, chunk);
}

flush_audio :: (writer: *Media_Writer, stream: *Media_Output_Stream) -> Ffmpeg_Error {
    if stream.resampler.context_ {
        rest, err := flush_resampler(*stream.resampler);
        if err.kind return err;
        if rest.nb_samples {
            r := C.av_audio_fifo_write(stream.fifo, cast(**void) rest.extended_data, rest.nb_samples);
            if r < 0 return to_ffmpeg_error(r, "buffering audio");
        }
    }
    while true {
        left := C.av_audio_fifo_size(stream.fifo);
        if left <= 0 break;
        err := write_audio_chunk(writer, stream, min(left, stream.chunk.nb_samples));
        if err.kind return err;
    }
    return .{};
}

// ---- Filter graph internals -----------------------------------------------------------------------------------------

filter_source :: (graph: *Ffmpeg_Filter_Graph, input: int) -> *C.AVFilterContext {
    if input == 0 return graph.source;
    if input < 0 || input > graph.extra_source_count return null;
    return graph.extra_sources[input - 1];
}

// One source filter, set up like a frame, with every property the source knows of, so that real frames don't count as a
// mid-stream format change.
make_filter_source :: (graph: *C.AVFilterGraph, like: Media_Frame, name: string, frame_rate: Ffmpeg_Rational) -> *C.AVFilterContext, s32 {
    is_video := like.width > 0;
    source := C.avfilter_graph_alloc_filter(graph, C.avfilter_get_by_name(ifx is_video then "buffer".data else "abuffer".data), temp_c_string(name));
    if !source return null, AVERROR_ENOMEM;
    parameters := C.av_buffersrc_parameters_alloc();
    if !parameters return null, AVERROR_ENOMEM;
    defer C.av_free(parameters);
    // An unset time base is 0/1 in a frame, and not usable as one.
    time_base := ifx like.time_base.num then like.time_base else C.AV_TIME_BASE_Q;
    parameters.format = like.format;
    parameters.time_base = time_base;
    if is_video {
        parameters.width = like.width;
        parameters.height = like.height;
        parameters.sample_aspect_ratio = ifx like.sample_aspect_ratio.den then like.sample_aspect_ratio else Ffmpeg_Rational.{ num = 1, den = 1 };
        parameters.color_space = like.colorspace;
        parameters.color_range = like.color_range;
        parameters.chroma_location = like.chroma_location;
        parameters.alpha_mode = like.alpha_mode;
        parameters.frame_rate = frame_rate;
        if !frame_rate.num && like.duration > 0 && like.time_base.num {
            parameters.frame_rate = C.av_inv_q(.{ num = cast,trunc(s32) (like.duration * like.time_base.num), den = like.time_base.den });
        }
    } else {
        parameters.sample_rate = like.sample_rate;
        parameters.ch_layout = like.ch_layout; // set() below copies it
    }
    r := C.av_buffersrc_parameters_set(source, parameters);
    if r >= 0 r = C.avfilter_init_str(source, null);
    return source, r;
}

make_filter_graph_of :: (description: string, like: [] Media_Frame, frame_rate: Ffmpeg_Rational) -> Ffmpeg_Filter_Graph, Ffmpeg_Error {
    if like.count < 1 || like.count > MAX_FILTER_INPUTS return .{}, invalid(tprint("ffmpeg.make_filter_graph: % inputs; it takes 1 to %", like.count, MAX_FILTER_INPUTS));
    for like if !it.raw return .{}, invalid("ffmpeg.make_filter_graph: `like` is a zero Media_Frame");
    g: Ffmpeg_Filter_Graph;
    g.graph = C.avfilter_graph_alloc();
    g.output = C.av_frame_alloc();
    if !g.graph || !g.output {
        close(*g);
        return g, to_ffmpeg_error(AVERROR_ENOMEM, "making filter graph");
    }

    is_single := like.count == 1;
    outputs: *C.AVFilterInOut;
    defer C.avfilter_inout_free(*outputs);
    r: s32;
    for < frame, index: like {
        // Built last to first, as each goes on the front of the list. A single input is `in`, FFmpeg's default for the
        // graph's open input, so that a description needs no labels.
        name := ifx is_single then "in" else tprint("in%", index);
        source: *C.AVFilterContext;
        source, r = make_filter_source(g.graph, frame, name, frame_rate);
        if r < 0 break;
        if index == 0 g.source = source;
        else g.extra_sources[index - 1] = source;
        link := C.avfilter_inout_alloc();
        if !link {
            r = AVERROR_ENOMEM;
            break;
        }
        link.name = C.av_strdup(temp_c_string(name));
        link.filter_ctx = source;
        link.next = outputs;
        outputs = link;
    }
    g.extra_source_count = like.count - 1;
    if r >= 0 {
        sink_filter := C.avfilter_get_by_name(ifx like[0].width > 0 then "buffersink".data else "abuffersink".data);
        r = C.avfilter_graph_create_filter(*g.sink, sink_filter, "out", null, null, g.graph);
    }
    if r < 0 {
        err := to_ffmpeg_error(r, "making filter graph");
        close(*g);
        return g, err;
    }

    // The graph's open inputs join our sources and its open output joins our sink: these are named from our side.
    inputs := C.avfilter_inout_alloc();
    defer C.avfilter_inout_free(*inputs);
    if inputs {
        inputs.name = C.av_strdup("out");
        inputs.filter_ctx = g.sink;
        r = C.avfilter_graph_parse_ptr(g.graph, temp_c_string(description), *inputs, *outputs, null);
        if r >= 0 r = C.avfilter_graph_config(g.graph, null);
    } else {
        r = AVERROR_ENOMEM;
    }
    if r < 0 {
        err := to_ffmpeg_error(r, tprint("filter graph \"%\"", description));
        close(*g);
        return g, err;
    }
    return g, .{};
}

// ---- Resampling internals -------------------------------------------------------------------------------------------

// The work of resample_frame and flush_resampler. A null source flushes. A source in a new format first flushes what the
// old one left behind, into the same output.
convert_samples :: (resampler: *Ffmpeg_Resampler, source: *C.AVFrame) -> Media_Frame, Ffmpeg_Error {
    if !is_size(resampler.sample_rate) || !is_size(resampler.channels) {
        return .{}, invalid(tprint("ffmpeg.resample_frame: this Ffmpeg_Resampler has no usable format (% Hz, % channels); get one from make_resampler", resampler.sample_rate, resampler.channels));
    }
    leaving: *C.SwrContext;
    defer C.swr_free(*leaving);
    if source {
        format := cast(Ffmpeg_Sample_Format) source.format;
        if !resampler.context_ || format != resampler.source_format || source.sample_rate != resampler.source_rate || C.av_channel_layout_compare(*source.ch_layout, *resampler.source_layout) != 0 {
            leaving = resampler.context_;
            resampler.context_ = null;
            layout: C.AVChannelLayout;
            C.av_channel_layout_default(*layout, cast(s32) resampler.channels);
            defer C.av_channel_layout_uninit(*layout);
            r := C.swr_alloc_set_opts2(*resampler.context_, *layout, resampler.format, cast(s32) resampler.sample_rate,
                *source.ch_layout, format, source.sample_rate, 0, null);
            if r >= 0 r = C.swr_init(resampler.context_);
            if r >= 0 r = C.av_channel_layout_copy(*resampler.source_layout, *source.ch_layout);
            if r < 0 {
                C.swr_free(*resampler.context_);
                resampler.context_ = leaving;
                leaving = null;
                return .{}, to_ffmpeg_error(r, "setting up resampler");
            }
            resampler.source_format = format;
            resampler.source_rate = source.sample_rate;
        }
    }
    input_samples := ifx source then source.nb_samples else 0;
    wanted := C.swr_get_out_samples(resampler.context_, input_samples);
    if wanted < 0 return .{}, to_ffmpeg_error(wanted, "resampling");
    if leaving {
        tail := C.swr_get_out_samples(leaving, 0);
        if tail < 0 return .{}, to_ffmpeg_error(tail, "resampling");
        wanted += tail;
    }
    if wanted == 0 wanted = 1;
    if !resampler.output || resampler.capacity < wanted {
        C.av_frame_free(*resampler.output);
        output, err := alloc_audio_frame(wanted, resampler.sample_rate, resampler.channels, resampler.format);
        if err.kind return .{}, err;
        resampler.output = output.raw;
        resampler.capacity = wanted;
    }
    output := resampler.output;
    // Its full size, in case this makes a new buffer: the last call may have left a smaller count, and swr_convert fills
    // `capacity` samples.
    output.nb_samples = resampler.capacity;
    r := C.av_frame_make_writable(output);
    if r < 0 return .{}, to_ffmpeg_error(r, "resampling");
    written: s32;
    if leaving {
        written = C.swr_convert(leaving, output.extended_data, resampler.capacity, null, 0);
        if written < 0 return .{}, to_ffmpeg_error(written, "resampling");
    }
    input_data: **u8;
    if source input_data = source.extended_data;
    planes: [64] *u8;
    is_planar := C.av_sample_fmt_is_planar(resampler.format) != 0;
    plane_count := ifx is_planar then resampler.channels else 1;
    step := cast(int) C.av_get_bytes_per_sample(resampler.format) * written * (ifx is_planar then 1 else resampler.channels);
    if plane_count > planes.count return .{}, invalid("ffmpeg.resample_frame: too many channels");
    for 0..plane_count - 1 planes[it] = output.extended_data[it] + step;
    more := C.swr_convert(resampler.context_, planes.data, resampler.capacity - written, input_data, input_samples);
    if more < 0 return .{}, to_ffmpeg_error(more, "resampling");
    written += more;
    output.nb_samples = written;
    output.pts = resampler.next_pts;
    output.time_base = .{ num = 1, den = cast(s32) resampler.sample_rate };
    resampler.next_pts += written;
    return wrap_frame(output), .{};
}
