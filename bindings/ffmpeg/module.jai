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
// The sections below go from reading to writing: errors, logging, [Media_File] for input, frame access, [Ffmpeg_Scaler]
// and [Ffmpeg_Resampler], [Ffmpeg_Filter_Graph], and [Media_Writer] for output.
//
// Memory: FFmpeg allocates its contexts, frames and packets with its own `av_malloc`, not `context.allocator`, and this
// module's own bookkeeping comes from `context.allocator` as it was at the open, and is freed there by [close].
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "ffmpeg/c";`, which is the module this one
// uses, so `frame.raw`, `packet.raw`, `media.format` and the rest pass straight to it under FFmpeg's own names
// (`C.avcodec_send_packet`, `C.AVERROR_EOF`).

#import "Basic";
#import "Math";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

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

    width: int;
    height: int;
    pixel_format: Ffmpeg_Pixel_Format;
    frame_rate: Ffmpeg_Rational;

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
    bit_rate: s64; // 0 if unknown
    last_error: Ffmpeg_Error;

    decoder_threads: int; // for decoders opened after this is set; 0 picks from the CPU count

    packet: *C.AVPacket;
    frame: *C.AVFrame;
    decoders: [] *C.AVCodecContext;
    draining: [] bool;
    read_failed: bool;
    memory: *Memory_Source;
    custom_io: *C.AVIOContext;
    allocator: Allocator;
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
    return finish_open(*media, path);
} @Opens

// Reads a file held in memory. `data` must stay valid until [close], which is safe even when this fails.
open_media_memory :: (data: [] u8) -> Media_File, Ffmpeg_Error {
    media: Media_File;
    media.allocator = context.allocator;
    media.memory = New(Memory_Source);
    media.memory.data = data;
    BUFFER_SIZE :: 16384;
    buffer := C.av_malloc(BUFFER_SIZE);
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
    return finish_open(*media, "memory");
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
    C.av_packet_free(*media.packet);
    C.av_frame_free(*media.frame);
    C.avformat_close_input(*media.format);
    if media.custom_io {
        // The buffer may have been replaced since it was allocated, so free what the context has now.
        C.av_freep(*media.custom_io.buffer);
        C.avio_context_free(*media.custom_io);
    }
    if media.memory free(media.memory);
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
read_packet :: (media: *Media_File) -> Media_Packet {
    if !media.format {
        media.last_error = not_open("read_packet", "Media_File", "open_media");
        return .{};
    }
    C.av_packet_unref(media.packet);
    r := C.av_read_frame(media.format, media.packet);
    if r == AVERROR_EOF return .{};
    if r < 0 {
        media.last_error = to_ffmpeg_error(r, "reading packet");
        return .{};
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
    #assert(flags == 0, "ffmpeg.packets: goes forward, by value");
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
next_frame :: (media: *Media_File, stream_index: int) -> Media_Frame {
    decoder, err := open_decoder(media, stream_index);
    if err.kind {
        media.last_error = err;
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
                if packet.stream_index == stream_index break;
            }
        }
        r := C.avcodec_send_packet(decoder, packet);
        if !packet media.draining[stream_index] = true;
        if packet C.av_packet_unref(packet);
        if r < 0 && r != AVERROR_EOF media.last_error = to_ffmpeg_error(r, tprint("decoding stream %", stream_index));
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
    #assert(flags == 0, "ffmpeg.frames: goes forward, by value");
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
// there when the outer loop ends.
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
    #assert(flags == 0, "ffmpeg.decoded_frames: goes forward, by value");
    it_index := -1;
    decoder, open_error := open_decoder(iterator.media, iterator.stream_index);
    if open_error.kind iterator.media.last_error = open_error;
    else {
        send_result := C.avcodec_send_packet(decoder, iterator.packet);
        if send_result < 0 && send_result != AVERROR_EOF
            iterator.media.last_error = to_ffmpeg_error(send_result, tprint("decoding stream %", iterator.stream_index));
        while true {
            it := receive_decoded(iterator.media, iterator.stream_index, decoder);
            if !it.raw break;
            it_index += 1;
            #scope_bind(iterators)(it_index, it);
            #insert,scope(body_scope) body;
        }
    }
}

// Jumps to the last keyframe at or before `seconds`, and resets all decoders.
seek :: (media: *Media_File, seconds: float64) -> Ffmpeg_Error {
    if !media.format return not_open("seek", "Media_File", "open_media");
    target := cast(s64) (seconds * C.AV_TIME_BASE);
    if media.format.start_time != MEDIA_NO_TIMESTAMP target += media.format.start_time;
    r := C.av_seek_frame(media.format, -1, target, C.AVSEEK_FLAG_BACKWARD);
    if r < 0 return to_ffmpeg_error(r, "seeking");
    for media.decoders if it C.avcodec_flush_buffers(it);
    for *media.draining it.* = false;
    media.read_failed = false;
    return .{};
}

// A value from the file's metadata such as "title", or an empty string. Borrowed, until [close].
metadata :: (media: *Media_File, key: string) -> string {
    if !media.format return "";
    return dictionary_value(media.format.metadata, key);
} @UseResult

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

    context_: *C.SwsContext;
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
        if C.sws_getColorspaceDetails(scaler.context_, *inverse_table, *source_range, *table, *destination_range, *brightness, *contrast, *saturation) >= 0 {
            // Without a tag, keep what swscale chose from the format: full range for gray and yuvj420p, say.
            if source.color_range == .JPEG source_range = 1;
            else if source.color_range == .MPEG source_range = 0;
            coefficients := C.sws_getCoefficients(cast(s32) source.colorspace);
            C.sws_setColorspaceDetails(scaler.context_, coefficients, source_range, table, destination_range, brightness, contrast, saturation);
        }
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
    C.sws_scale(scaler.context_, source.data.data, source.linesize.data, 0, source.height, scaler.output.data.data, scaler.output.linesize.data);
    return wrap_frame(scaler.output), .{};
}

// Frees what a scaler holds, and zeroes it. Safe twice, and on a zero value.
close :: (scaler: *Ffmpeg_Scaler) {
    C.sws_freeContext(scaler.context_);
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
}

// Makes a resampler to this rate, channel count and format. It sets itself up at the first frame, so a bad rate or count
// is reported by [resample_frame]. Pair it with [close].
make_resampler :: (sample_rate: int, channels: int, format: Ffmpeg_Sample_Format) -> Ffmpeg_Resampler {
    return .{ sample_rate = sample_rate, channels = channels, format = format };
} @Opens

// Converts one frame. The result belongs to the resampler and stays valid until its next call. It may have
// `nb_samples == 0`, as resampling buffers input. Its `pts` counts output samples and its `time_base` is 1/sample_rate.
// Every frame must have the same format as the first. At the end, call [flush_resampler].
resample_frame :: (resampler: *Ffmpeg_Resampler, source: Media_Frame) -> Media_Frame, Ffmpeg_Error {
    if !source.raw return .{}, invalid("ffmpeg.resample_frame: this is a zero Media_Frame; to flush, call flush_resampler");
    return convert_samples(resampler, source.raw);
}

// What a resampler still holds, after the last frame. The result is as from [resample_frame]. Fails if it never had input.
flush_resampler :: (resampler: *Ffmpeg_Resampler) -> Media_Frame, Ffmpeg_Error {
    if !resampler.context_ return .{}, invalid("ffmpeg.flush_resampler: this Ffmpeg_Resampler never had input");
    return convert_samples(resampler, null);
}

// Frees what a resampler holds, and zeroes it. Safe twice, and on a zero value.
close :: (resampler: *Ffmpeg_Resampler) {
    C.swr_free(*resampler.context_);
    C.av_frame_free(*resampler.output);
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
    graph: *C.AVFilterGraph_1;
    source: *C.AVFilterContext;
    sink: *C.AVFilterContext;
    output: *C.AVFrame;
    last_error: Ffmpeg_Error;
}

// Makes a graph from a filter description. Pair it with [close], which is safe even when this fails.
//
// `like` gives the input's kind and format: video if it has a width, otherwise audio. A frame from a decoder or an
// allocated one both work. It should have `time_base` set, or the graph uses 1/1000000 for its timestamps.
make_filter_graph :: (description: string, like: Media_Frame) -> Ffmpeg_Filter_Graph, Ffmpeg_Error {
    if !like.raw return .{}, invalid("ffmpeg.make_filter_graph: `like` is a zero Media_Frame");
    g: Ffmpeg_Filter_Graph;
    g.graph = C.avfilter_graph_alloc();
    g.output = C.av_frame_alloc();
    if !g.graph || !g.output {
        close(*g);
        return g, to_ffmpeg_error(AVERROR_ENOMEM, "making filter graph");
    }

    // An unset time base is 0/1 in a frame, and not usable as one.
    time_base := ifx like.time_base.num then like.time_base else C.AV_TIME_BASE_Q;
    is_video := like.width > 0;
    sink_filter := C.avfilter_get_by_name(ifx is_video then "buffersink".data else "abuffersink".data);
    g.source = C.avfilter_graph_alloc_filter(g.graph, C.avfilter_get_by_name(ifx is_video then "buffer".data else "abuffer".data), "in");
    if !g.source {
        close(*g);
        return g, to_ffmpeg_error(AVERROR_ENOMEM, "making filter graph");
    }

    // Every property the source knows of, so that real frames don't count as a mid-stream format change.
    parameters := C.av_buffersrc_parameters_alloc();
    if !parameters {
        close(*g);
        return g, to_ffmpeg_error(AVERROR_ENOMEM, "making filter graph");
    }
    defer C.av_free(parameters);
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
    } else {
        parameters.sample_rate = like.sample_rate;
        parameters.ch_layout = like.ch_layout; // set() below copies it
    }
    r := C.av_buffersrc_parameters_set(g.source, parameters);
    if r >= 0 r = C.avfilter_init_str(g.source, null);
    if r >= 0 r = C.avfilter_graph_create_filter(*g.sink, sink_filter, "out", null, null, g.graph);
    if r < 0 {
        err := to_ffmpeg_error(r, "making filter graph");
        close(*g);
        return g, err;
    }

    // The graph's open input joins our source and its open output joins our sink: these are named from our side.
    outputs := C.avfilter_inout_alloc();
    inputs := C.avfilter_inout_alloc();
    defer C.avfilter_inout_free(*outputs);
    defer C.avfilter_inout_free(*inputs);
    if outputs && inputs {
        outputs.name = C.av_strdup("in");
        outputs.filter_ctx = g.source;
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
} @Opens

// Feeds one frame. It isn't consumed, and stays the caller's.
push_filter_frame :: (graph: *Ffmpeg_Filter_Graph, frame: Media_Frame) -> Ffmpeg_Error {
    if !graph.source return not_open("push_filter_frame", "Ffmpeg_Filter_Graph", "make_filter_graph");
    if !frame.raw return invalid("ffmpeg.push_filter_frame: this is a zero Media_Frame; at the end, call finish_filter_input");
    return to_ffmpeg_error(C.av_buffersrc_add_frame_flags(graph.source, frame.raw, BUFFERSRC_KEEP_REF), "feeding filter graph");
}

// Marks the end of the input, so that [pull_filter_frame] can give what the graph still holds.
finish_filter_input :: (graph: *Ffmpeg_Filter_Graph) -> Ffmpeg_Error {
    if !graph.source return not_open("finish_filter_input", "Ffmpeg_Filter_Graph", "make_filter_graph");
    r := C.av_buffersrc_add_frame_flags(graph.source, null, BUFFERSRC_KEEP_REF);
    if r == AVERROR_EOF return .{}; // It had already ended.
    return to_ffmpeg_error(r, "ending filter graph input");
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

// `for output: filtered_frames(*graph, input) {...}`: pushes one input frame, then gives what comes out. A failure goes
// to `last_error`.
filtered_frames :: (graph: *Ffmpeg_Filter_Graph, input: Media_Frame) -> Ffmpeg_Filter_Iterator {
    return .{ graph, input, false };
} @UseResult

// `for output: drain_filter(*graph) {...}`: marks the end of the input, then gives what the graph still holds.
drain_filter :: (graph: *Ffmpeg_Filter_Graph) -> Ffmpeg_Filter_Iterator {
    return .{ graph, .{}, true };
} @UseResult

// What [filtered_frames] and [drain_filter] give to `for`.
Ffmpeg_Filter_Iterator :: struct {
    graph: *Ffmpeg_Filter_Graph;
    input: Media_Frame;
    at_end: bool;
}

// Runs a `for` loop over [filtered_frames] or [drain_filter].
for_expansion :: (iterator: Ffmpeg_Filter_Iterator, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    #assert(flags == 0, "ffmpeg.filtered_frames: goes forward, by value");
    it_index := -1;
    push_error := ifx iterator.at_end then finish_filter_input(iterator.graph) else push_filter_frame(iterator.graph, iterator.input);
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
    streams: [..] *Media_Output_Stream;
    packet: *C.AVPacket;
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

    scaler: Ffmpeg_Scaler;
    resampler: Ffmpeg_Resampler;
    fifo: *C.AVAudioFifo;
    chunk: *C.AVFrame;
}

// What [add_video_stream] makes. Width and height are required.
Media_Video_Settings :: struct {
    codec := Ffmpeg_Codec_Id.NONE; // NONE: the container's default video codec
    encoder_name: string; // instead of codec, to choose by name, such as "prores_ks"
    width: int;
    height: int;
    pixel_format := Ffmpeg_Pixel_Format.NONE; // NONE: the encoder's first choice
    frame_rate: Ffmpeg_Rational = .{ num = 25, den = 1 };
    bit_rate: s64; // 0: the encoder's default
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
// Pair it with [close], which is safe even when this fails. The bookkeeping, including what later calls add, comes from
// `context.allocator` as it is now, and [close] frees it there whatever is current then.
//
// ```jai
// writer, err := create_media("output.notacontainer");
// defer close(*writer);
// assert(err.kind != .NONE);
// ```
create_media :: (path: string, format_name := "") -> Media_Writer, Ffmpeg_Error {
    w: Media_Writer;
    w.allocator = context.allocator;
    r := C.avformat_alloc_output_context2(*w.format, null, ifx format_name then temp_c_string(format_name) else null, temp_c_string(path));
    if r < 0 return w, to_ffmpeg_error(r, tprint("creating %", path));
    w.path = copy_string(path);
    w.packet = C.av_packet_alloc();
    if !w.packet {
        close(*w);
        return w, to_ffmpeg_error(AVERROR_ENOMEM, "creating output");
    }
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
    id := ifx settings.codec != .NONE then settings.codec else writer.format.oformat.video_codec;
    codec, err := find_encoder(id, settings.encoder_name);
    if err.kind return null, err;

    encoder := C.avcodec_alloc_context3(codec);
    if !encoder return null, to_ffmpeg_error(AVERROR_ENOMEM, "add_video_stream");
    encoder.width = cast(s32) settings.width;
    encoder.height = cast(s32) settings.height;
    encoder.time_base = C.av_inv_q(settings.frame_rate);
    encoder.framerate = settings.frame_rate;
    encoder.gop_size = cast(s32) settings.gop_size;
    if settings.bit_rate encoder.bit_rate = settings.bit_rate;
    encoder.thread_count = cast(s32) settings.threads;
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
    return add_encoded_stream(writer, encoder, codec, settings.options);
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

// Adds a stream whose packets pass through [write_packet] unchanged, without re-encoding. The result belongs to the writer.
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
    push_allocator(writer.allocator);
    stream := New(Media_Output_Stream);
    stream.index = raw.index;
    stream.raw = raw;
    stream.source_time_base = source.time_base;
    array_add(*writer.streams, stream);
    return stream, .{};
}

// Opens the file and writes the header. Add all streams first.
begin_writing :: (writer: *Media_Writer) -> Ffmpeg_Error {
    if !writer.format return not_open("begin_writing", "Media_Writer", "create_media");
    if writer.header_written return invalid("ffmpeg.begin_writing: this Media_Writer has already begun");
    if !(writer.format.oformat.flags & C.AVFMT_NOFILE) && !writer.format.pb {
        r := C.avio_open(*writer.format.pb, temp_c_string(writer.path), C.AVIO_FLAG_WRITE);
        if r < 0 return to_ffmpeg_error(r, tprint("opening % for writing", writer.path));
    }
    r := C.avformat_write_header(writer.format, null);
    if r < 0 return to_ffmpeg_error(r, tprint("writing header of %", writer.path));
    writer.header_written = true;
    return .{};
}

// Encodes one frame, which stays the caller's. A video frame that isn't the stream's size or format is scaled, and an
// audio frame in another format or rate is resampled. Audio can come in any amount per call.
//
// Video timestamps: `pts` with `time_base` set is converted, `pts` without `time_base` is taken as the stream's frame
// count, and [MEDIA_NO_TIMESTAMP] continues the count by one. Audio timestamps always count samples.
write_frame :: (writer: *Media_Writer, stream: *Media_Output_Stream, frame: Media_Frame) -> Ffmpeg_Error {
    state_error := check_can_write(writer, stream, "write_frame");
    if state_error.kind return state_error;
    if !stream.encoder return to_ffmpeg_error(AVERROR_EINVAL, "write_frame on a copied stream; use write_packet");
    if !frame.raw return invalid("ffmpeg.write_frame: this is a zero Media_Frame");
    if stream.encoder.codec_type == .VIDEO return write_video_frame(writer, stream, frame);
    return write_audio_frame(writer, stream, frame);
}

// Writes an already encoded packet, such as one from [packets], to a stream from [add_copy_stream]. The packet is left
// empty; its data is taken.
write_packet :: (writer: *Media_Writer, stream: *Media_Output_Stream, packet: Media_Packet) -> Ffmpeg_Error {
    state_error := check_can_write(writer, stream, "write_packet");
    if state_error.kind return state_error;
    if stream.encoder return invalid("ffmpeg.write_packet: this stream encodes; use write_frame, or add_copy_stream");
    if !packet.raw return invalid("ffmpeg.write_packet: this is a zero Media_Packet");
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
        if !stream.encoder || stream.finished continue;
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
        if writer.format.pb && !(writer.format.oformat.flags & C.AVFMT_NOFILE) C.avio_closep(*writer.format.pb);
        C.avformat_free_context(writer.format);
    }
    C.av_packet_free(*writer.packet);
    free(writer.path);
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
    if !media.packet || !media.frame {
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
    media.bit_rate = media.format.bit_rate;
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
    info.pixel_format = .NONE;
    info.sample_format = .NONE;
    if info.kind == .VIDEO {
        info.width = par.width;
        info.height = par.height;
        info.pixel_format = cast(Ffmpeg_Pixel_Format) par.format;
        info.frame_rate = stream.avg_frame_rate;
        if !info.frame_rate.num info.frame_rate = stream.r_frame_rate;
    } else if info.kind == .AUDIO {
        info.sample_rate = par.sample_rate;
        info.channels = par.ch_layout.nb_channels;
        info.sample_format = cast(Ffmpeg_Sample_Format) par.format;
    }
    return info;
}

dictionary_value :: (dictionary: *C.AVDictionary, key: string) -> string {
    entry := C.av_dict_get(dictionary, temp_c_string(key), null, 0);
    if !entry return "";
    return to_string(entry.value);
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
    media.last_error = to_ffmpeg_error(r, tprint("decoding stream %", stream_index));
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
    count := ifx remaining < size then remaining else size;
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
    if writer.format.oformat.flags & C.AVFMT_GLOBALHEADER encoder.flags |= C.AV_CODEC_FLAG_GLOBAL_HEADER;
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
    if encoder.codec_type == .VIDEO stream.scaler = make_scaler(encoder.width, encoder.height, encoder.pix_fmt);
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

write_video_frame :: (writer: *Media_Writer, stream: *Media_Output_Stream, frame_in: Media_Frame) -> Ffmpeg_Error {
    frame := frame_in;
    encoder := stream.encoder;
    if frame.width != encoder.width || frame.height != encoder.height || frame.pixel_format != encoder.pix_fmt {
        scaled, err := scale_frame(*stream.scaler, frame);
        if err.kind return err;
        frame = scaled;
    }

    pts := stream.next_pts;
    if frame.pts != MEDIA_NO_TIMESTAMP {
        pts = frame.pts;
        if frame.time_base.num pts = C.av_rescale_q(pts, frame.time_base, encoder.time_base);
    }
    // Rounding to the encoder's coarser time base can tie, and muxers refuse that.
    if pts <= stream.last_pts pts = stream.last_pts + 1;
    stream.last_pts = pts;
    stream.next_pts = pts + 1;

    // The encoder takes its own reference when sent, so the caller's frame can be put back as it was.
    saved_pts, saved_type := frame.pts, frame.pict_type;
    frame.pts = pts;
    frame.pict_type = .AV_PICTURE_TYPE_NONE; // a decoder's frame types would force the encoder's hand
    err := encode_and_write(writer, stream, frame.raw);
    frame.pts = saved_pts;
    frame.pict_type = saved_type;
    return err;
}

write_audio_frame :: (writer: *Media_Writer, stream: *Media_Output_Stream, frame_in: Media_Frame) -> Ffmpeg_Error {
    frame := frame_in;
    encoder := stream.encoder;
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

// ---- Resampling internals -------------------------------------------------------------------------------------------

// The work of resample_frame and flush_resampler. A null source flushes.
convert_samples :: (resampler: *Ffmpeg_Resampler, source: *C.AVFrame) -> Media_Frame, Ffmpeg_Error {
    if !is_size(resampler.sample_rate) || !is_size(resampler.channels) {
        return .{}, invalid(tprint("ffmpeg.resample_frame: this Ffmpeg_Resampler has no usable format (% Hz, % channels); get one from make_resampler", resampler.sample_rate, resampler.channels));
    }
    if !resampler.context_ {
        layout: C.AVChannelLayout;
        C.av_channel_layout_default(*layout, cast(s32) resampler.channels);
        defer C.av_channel_layout_uninit(*layout);
        r := C.swr_alloc_set_opts2(*resampler.context_, *layout, resampler.format, cast(s32) resampler.sample_rate,
            *source.ch_layout, cast(Ffmpeg_Sample_Format) source.format, source.sample_rate, 0, null);
        if r < 0 return .{}, to_ffmpeg_error(r, "setting up resampler");
        r = C.swr_init(resampler.context_);
        if r < 0 return .{}, to_ffmpeg_error(r, "setting up resampler");
    }
    input_samples := ifx source then source.nb_samples else 0;
    wanted := C.swr_get_out_samples(resampler.context_, input_samples);
    if wanted < 0 return .{}, to_ffmpeg_error(wanted, "resampling");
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
    input_data: **u8;
    if source input_data = source.extended_data;
    written := C.swr_convert(resampler.context_, output.extended_data, resampler.capacity, input_data, input_samples);
    if written < 0 return .{}, to_ffmpeg_error(written, "resampling");
    output.nb_samples = written;
    output.pts = resampler.next_pts;
    output.time_base = .{ num = 1, den = cast(s32) resampler.sample_rate };
    resampler.next_pts += written;
    return wrap_frame(output), .{};
}
