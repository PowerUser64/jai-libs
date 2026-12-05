// FFmpeg: read, decode, filter, scale, resample, encode and write media files.
//
//     #import "ffmpeg";
//
//     media, err := open_media("movie.mp4");
//     if err.code { print("%\n", err.message); return; }
//     defer close_media(*media);
//
//     for media.streams print("#%: % %\n", it.index, it.kind, it.codec_name);
//     for frame: video_frames(*media) print("% x % at % s\n", frame.width, frame.height, frame_seconds(frame));
//
// The sections below go from reading to writing: errors, logging, [Media_File] for input, frame access, [Scaler] and
// [Resampler], [Filter_Graph], and [Media_Writer] for output. The whole C API stays available as `C`, with FFmpeg's own
// names (`C.avcodec_send_packet`), so anything the wrappers don't cover is one call away. The usual C types are
// re-exported under their own names: [AVFrame], [AVPacket], [AVRational] and so on.

C :: #import,file "c.jai";

AVFrame         :: C.AVFrame;
AVPacket        :: C.AVPacket;
AVStream        :: C.AVStream;
AVRational      :: C.AVRational;
AVPixelFormat   :: C.AVPixelFormat;
AVSampleFormat  :: C.AVSampleFormat;
AVCodecID       :: C.AVCodecID;
AVMediaType     :: C.AVMediaType;
AVCodecContext  :: C.AVCodecContext;
AVFormatContext :: C.AVFormatContext;
AVChannelLayout :: C.AVChannelLayout;

// ---- Function-like C macros, which the generator can't produce ----------------------------------------------------

AV_NOPTS_VALUE      :: C.AV_NOPTS_VALUE;
AV_TIME_BASE        :: C.AV_TIME_BASE;
AV_TIME_BASE_Q      :: AVRational.{num = 1, den = 1000000};
AV_ERROR_MAX_STRING_SIZE :: C.AV_ERROR_MAX_STRING_SIZE;

// Native-endian pixel formats. All supported targets are little-endian. Spot checks are in tests/basics.jai.
AV_PIX_FMT_RGB32     :: AVPixelFormat.BGRA;
AV_PIX_FMT_RGB32_1   :: AVPixelFormat.ABGR;
AV_PIX_FMT_BGR32     :: AVPixelFormat.RGBA;
AV_PIX_FMT_BGR32_1   :: AVPixelFormat.ARGB;
AV_PIX_FMT_GRAY16    :: AVPixelFormat.GRAY16LE;
AV_PIX_FMT_RGB48     :: AVPixelFormat.RGB48LE;
AV_PIX_FMT_RGB565    :: AVPixelFormat.RGB565LE;
AV_PIX_FMT_YUV420P10 :: AVPixelFormat.YUV420P10LE;
AV_PIX_FMT_YUV422P10 :: AVPixelFormat.YUV422P10LE;
AV_PIX_FMT_YUV444P10 :: AVPixelFormat.YUV444P10LE;

MKTAG :: (a: u8, b: u8, c: u8, d: u8) -> u32 {
    return (cast(u32) a) | ((cast(u32) b) << 8) | ((cast(u32) c) << 16) | ((cast(u32) d) << 24);
}

FFERRTAG :: (a: u8, b: u8, c: u8, d: u8) -> s32 {
    return -cast,no_check(s32) MKTAG(a, b, c, d);
}

// A negative FFmpeg error code from a positive POSIX errno. errno values differ by OS, so prefer the AVERROR_E* constants.
AVERROR   :: inline (errno: s32) -> s32 { return -errno; }
AVUNERROR :: inline (code: s32) -> s32 { return -code; }

AVERROR_BSF_NOT_FOUND      :: #run FFERRTAG(0xF8, #char "B", #char "S", #char "F");
AVERROR_BUG                :: #run FFERRTAG(#char "B", #char "U", #char "G", #char "!");
AVERROR_BUFFER_TOO_SMALL   :: #run FFERRTAG(#char "B", #char "U", #char "F", #char "S");
AVERROR_DECODER_NOT_FOUND  :: #run FFERRTAG(0xF8, #char "D", #char "E", #char "C");
AVERROR_DEMUXER_NOT_FOUND  :: #run FFERRTAG(0xF8, #char "D", #char "E", #char "M");
AVERROR_ENCODER_NOT_FOUND  :: #run FFERRTAG(0xF8, #char "E", #char "N", #char "C");
AVERROR_EOF                :: #run FFERRTAG(#char "E", #char "O", #char "F", #char " ");
AVERROR_EXIT               :: #run FFERRTAG(#char "E", #char "X", #char "I", #char "T");
AVERROR_EXTERNAL           :: #run FFERRTAG(#char "E", #char "X", #char "T", #char " ");
AVERROR_FILTER_NOT_FOUND   :: #run FFERRTAG(0xF8, #char "F", #char "I", #char "L");
AVERROR_INVALIDDATA        :: #run FFERRTAG(#char "I", #char "N", #char "D", #char "A");
AVERROR_MUXER_NOT_FOUND    :: #run FFERRTAG(0xF8, #char "M", #char "U", #char "X");
AVERROR_OPTION_NOT_FOUND   :: #run FFERRTAG(0xF8, #char "O", #char "P", #char "T");
AVERROR_PATCHWELCOME       :: #run FFERRTAG(#char "P", #char "A", #char "W", #char "E");
AVERROR_PROTOCOL_NOT_FOUND :: #run FFERRTAG(0xF8, #char "P", #char "R", #char "O");
AVERROR_STREAM_NOT_FOUND   :: #run FFERRTAG(0xF8, #char "S", #char "T", #char "R");
AVERROR_UNKNOWN            :: #run FFERRTAG(#char "U", #char "N", #char "K", #char "N");
AVERROR_EXPERIMENTAL       :: C.AVERROR_EXPERIMENTAL;
AVERROR_INPUT_CHANGED      :: C.AVERROR_INPUT_CHANGED;
AVERROR_OUTPUT_CHANGED     :: C.AVERROR_OUTPUT_CHANGED;

// errno as FFmpeg sees it, for the values its API returns. These vary by OS: EAGAIN is 11 on Linux and Windows and 35 on macOS.
AVERROR_EINVAL :: -22;
AVERROR_ENOMEM :: -12;
AVERROR_ENOENT :: -2;
AVERROR_EIO    :: -5;
AVERROR_EPIPE  :: -32;
AVERROR_ERANGE :: -34;
#if OS == .MACOS {
    AVERROR_EAGAIN :: -35;
    AVERROR_ENOSYS :: -78;
} else #if OS == .WINDOWS {
    AVERROR_EAGAIN :: -11;
    AVERROR_ENOSYS :: -40;
} else {
    AVERROR_EAGAIN :: -11;
    AVERROR_ENOSYS :: -38;
}

// These are static inline in FFmpeg's headers, so the archive has no symbols for them.
av_make_q :: inline (num: s32, den: s32) -> AVRational { return .{num = num, den = den}; }
av_q2d    :: inline (a: AVRational) -> float64 { return (cast(float64) a.num) / (cast(float64) a.den); }
av_inv_q  :: inline (a: AVRational) -> AVRational { return .{num = a.den, den = a.num}; }
av_cmp_q  :: (a: AVRational, b: AVRational) -> s32 {
    t := (cast(s64) a.num) * b.den - (cast(s64) b.num) * a.den;
    if t return ifx t < 0 then cast(s32) -1 else cast(s32) 1;
    if a.den && b.den return 0;
    if a.num && b.num return (a.num >> 31) - (b.num >> 31);
    return S32_MIN;
}
// The text for an error code, in temporary storage.
av_err2str :: (code: s32) -> string {
    buffer := cast(*u8) talloc(AV_ERROR_MAX_STRING_SIZE);
    C.av_strerror(code, buffer, AV_ERROR_MAX_STRING_SIZE);
    return to_string(buffer);
}

// ---- Errors ---------------------------------------------------------------------------------------------------------

// `code` is 0 on success and otherwise a negative FFmpeg code to compare against the AVERROR_* constants. `message`
// says what failed and why, from `av_strerror`, in temporary storage. Copy it to keep it past the frame.
Av_Error :: struct {
    code: s32;
    message: string;
}

// Turns a C return value into an [Av_Error]. Non-negative values are success.
av_check :: (code: s32, doing := "") -> Av_Error {
    if code >= 0 return .{};
    if doing return .{code, tprint("%: %", doing, av_err2str(code))};
    return .{code, av_err2str(code)};
}

// ---- Logging --------------------------------------------------------------------------------------------------------

Ffmpeg_Log_Level :: enum s32 {
    QUIET   :: -8;
    PANIC   :: 0;
    FATAL   :: 8;
    ERROR   :: 16;
    WARNING :: 24;
    INFO    :: 32;
    VERBOSE :: 40;
    DEBUG   :: 48;
    TRACE   :: 56;
}

// How much FFmpeg logs. The library's default is INFO, to stderr.
set_ffmpeg_log_level :: (level: Ffmpeg_Log_Level) {
    C.av_log_set_level(cast(s32) level);
}

// Receives FFmpeg's log lines. `component` is what logged it ("mov", "aac"), and may be empty. The strings are valid
// only during the call.
//
// It can run on any of FFmpeg's worker threads, with a fresh context, so it must be safe to call concurrently and
// must not rely on your thread's context.
Ffmpeg_Log_Handler :: #type (level: Ffmpeg_Log_Level, component: string, message: string);

// Sends FFmpeg's log to `handler`. Lines above the level from [set_ffmpeg_log_level] are not delivered.
set_ffmpeg_log_handler :: (handler: Ffmpeg_Log_Handler) {
    log_handler = handler;
    C.av_log_set_callback(cast(*void) log_trampoline);
}

// Back to FFmpeg's default, which prints to stderr.
reset_ffmpeg_log_handler :: () {
    C.av_log_set_callback(cast(*void) C.av_log_default_callback);
    log_handler = null;
}

// ---- Library information --------------------------------------------------------------------------------------------

// FFmpeg's release version, such as "9.1".
ffmpeg_version :: () -> string { return to_string(C.av_version_info()); }
ffmpeg_license :: () -> string { return to_string(C.avutil_license()); }
// The ./configure line the archive was built with.
ffmpeg_configuration :: () -> string { return to_string(C.avutil_configuration()); }

has_decoder :: (name: string) -> bool { return C.avcodec_find_decoder_by_name(temp_c_string(name)) != null; }
has_encoder :: (name: string) -> bool { return C.avcodec_find_encoder_by_name(temp_c_string(name)) != null; }

// What this build contains. Arrays and names are in temporary storage or static.
decoder_names :: () -> [] string { return codec_names(false); }
encoder_names :: () -> [] string { return codec_names(true); }
muxer_names :: () -> [] string {
    push_allocator(temp);
    out: [..] string;
    opaque: *void;
    while true {
        m := C.av_muxer_iterate(*opaque);
        if !m break;
        array_add(*out, to_string(m.name));
    }
    return out;
}
demuxer_names :: () -> [] string {
    push_allocator(temp);
    out: [..] string;
    opaque: *void;
    while true {
        d := C.av_demuxer_iterate(*opaque);
        if !d break;
        array_add(*out, to_string(d.name));
    }
    return out;
}

pixel_format_name :: (format: AVPixelFormat) -> string {
    name := C.av_get_pix_fmt_name(format);
    return ifx name then to_string(name) else "none";
}
sample_format_name :: (format: AVSampleFormat) -> string {
    name := C.av_get_sample_fmt_name(format);
    return ifx name then to_string(name) else "none";
}
codec_name :: (id: AVCodecID) -> string { return to_string(C.avcodec_get_name(id)); }

// ---- Reading --------------------------------------------------------------------------------------------------------

Media_Kind :: enum s32 {
    UNKNOWN    :: -1;
    VIDEO      :: 0;
    AUDIO      :: 1;
    DATA       :: 2;
    SUBTITLE   :: 3;
    ATTACHMENT :: 4;
}

// What one stream in an input contains. The fields that don't apply to its kind are zero.
Stream_Info :: struct {
    index: s32;
    kind: Media_Kind;
    codec_id: AVCodecID;
    codec_name: string;
    time_base: AVRational;
    duration_seconds: float64;   // 0 if unknown
    frame_count: s64;            // 0 if unknown; the container's claim, not a count
    bit_rate: s64;               // 0 if unknown
    language: string;            // from metadata; may be empty

    width: s32;
    height: s32;
    pixel_format: AVPixelFormat;
    frame_rate: AVRational;

    sample_rate: s32;
    channels: s32;
    sample_format: AVSampleFormat;

    raw: *AVStream;
}

// An open input. Open with [open_media] or [open_media_memory]; release with [close_media].
//
// The iterators can't return errors, so a failure ends the loop and sets `last_error`. Reaching the end of the file
// isn't an error. A damaged packet doesn't stop decoding: `last_error` is set and the loop goes on.
Media_File :: struct {
    format: *AVFormatContext;
    streams: [] Stream_Info;
    container_name: string;
    duration_seconds: float64;   // 0 if unknown
    bit_rate: s64;               // 0 if unknown
    last_error: Av_Error;

    decoder_threads: s32;        // for decoders opened after this is set; 0 picks from the CPU count

    packet: *AVPacket;
    frame: *AVFrame;
    decoders: [] *AVCodecContext;
    draining: [] bool;
    read_failed: bool;
    memory: *Memory_Source;
    custom_io: *C.AVIOContext;
}

open_media :: (path: string) -> Media_File, Av_Error {
    media: Media_File;
    r := C.avformat_open_input(*media.format, temp_c_string(path), null, null);
    if r < 0 return media, av_check(r, tprint("opening %", path));
    return finish_open(*media, path);
}

// Reads a file held in memory. `data` must stay valid until [close_media].
open_media_memory :: (data: [] u8) -> Media_File, Av_Error {
    media: Media_File;
    media.memory = New(Memory_Source);
    media.memory.data = data;
    BUFFER_SIZE :: 16384;
    media.custom_io = C.avio_alloc_context(C.av_malloc(BUFFER_SIZE), BUFFER_SIZE, 0, media.memory, memory_read, null, memory_seek);
    media.format = C.avformat_alloc_context();
    if !media.custom_io || !media.format { close_media(*media); return media, av_check(AVERROR_ENOMEM, "opening memory"); }
    media.format.pb = media.custom_io;
    // On failure avformat_open_input frees the context and sets the pointer to null. close_media copes.
    r := C.avformat_open_input(*media.format, null, null, null);
    if r < 0 {
        err := av_check(r, "opening memory");
        close_media(*media);
        return media, err;
    }
    return finish_open(*media, "memory");
}

// Safe on a Media_File that failed to open, or one already closed.
close_media :: (media: *Media_File) {
    for * media.decoders C.avcodec_free_context(it);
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

// The stream FFmpeg considers the main one of this kind, or -1.
best_stream :: (media: *Media_File, kind: Media_Kind) -> s32 {
    r := C.av_find_best_stream(media.format, cast(AVMediaType) kind, -1, -1, null, 0);
    return ifx r < 0 then cast(s32) -1 else r;
}

// The next packet of any stream, or null at the end of the file or on error (see `last_error`). The packet belongs to
// `media` and stays valid until the next read. Prefer `for packets(*media)`.
read_packet :: (media: *Media_File) -> *AVPacket {
    C.av_packet_unref(media.packet);
    r := C.av_read_frame(media.format, media.packet);
    if r == AVERROR_EOF return null;
    if r < 0 { media.last_error = av_check(r, "reading packet"); return null; }
    return media.packet;
}

// `for packet: packets(*media) {...}`: each packet of every stream, in file order, valid during its iteration.
packets :: (media: *Media_File) -> Packet_Iterator { return .{media}; }
Packet_Iterator :: struct { media: *Media_File; }
for_expansion :: (iterator: Packet_Iterator, body: Code, flags: For_Flags) #expand {
    `it_index := -1;
    while true {
        `it := read_packet(iterator.media);
        if !it break;
        it_index += 1;
        #insert body;
    }
}

// Opens (or finds) the decoder for a stream. Iterators do this for you. Use this first to catch an unsupported codec.
open_decoder :: (media: *Media_File, stream_index: s32) -> *AVCodecContext, Av_Error {
    if stream_index < 0 || stream_index >= media.streams.count return null, av_check(AVERROR_STREAM_NOT_FOUND, "opening decoder");
    if media.decoders[stream_index] return media.decoders[stream_index], .{};
    stream := media.streams[stream_index].raw;
    doing := tprint("opening decoder for stream %", stream_index);
    codec := C.avcodec_find_decoder(stream.codecpar.codec_id);
    if !codec return null, av_check(AVERROR_DECODER_NOT_FOUND, tprint("% (%)", doing, codec_name(stream.codecpar.codec_id)));
    decoder := C.avcodec_alloc_context3(codec);
    if !decoder return null, av_check(AVERROR_ENOMEM, doing);
    r := C.avcodec_parameters_to_context(decoder, stream.codecpar);
    if r >= 0 {
        decoder.pkt_timebase = stream.time_base;
        decoder.thread_count = media.decoder_threads;
        r = C.avcodec_open2(decoder, codec, null);
    }
    if r < 0 {
        C.avcodec_free_context(*decoder);
        return null, av_check(r, doing);
    }
    media.decoders[stream_index] = decoder;
    return decoder, .{};
}

// The next decoded frame of one stream, or null when it has no more or on error (see `last_error`). Packets of other
// streams are dropped. To decode several streams use `packets` with `decoded_frames`. The frame belongs to `media` and
// stays valid until the next call. Use [clone_frame] to keep it. Prefer `for video_frames(*media)`.
next_frame :: (media: *Media_File, stream_index: s32) -> *AVFrame {
    decoder, err := open_decoder(media, stream_index);
    if err.code { media.last_error = err; return null; }
    while true {
        got, done := receive_decoded(media, stream_index, decoder);
        if got return got;
        if done return null;
        if media.draining[stream_index] return null;
        packet: *AVPacket;
        if !media.read_failed {
            while true {
                packet = read_packet(media);
                if !packet { media.read_failed = true; break; }
                if packet.stream_index == stream_index break;
            }
        }
        r := C.avcodec_send_packet(decoder, packet);
        if !packet media.draining[stream_index] = true;
        if packet C.av_packet_unref(packet);
        if r < 0 && r != AVERROR_EOF media.last_error = av_check(r, tprint("decoding stream %", stream_index));
    }
    return null;
}

// `for frame: frames(*media, stream_index) {...}`: each frame of one stream, in presentation order. Each frame's
// `time_base` is set, so [frame_seconds] works. A frame is valid during its iteration.
frames :: (media: *Media_File, stream_index: s32) -> Frame_Iterator { return .{media, stream_index}; }
// [frames] of the best video stream. No such stream sets `last_error`.
video_frames :: (media: *Media_File) -> Frame_Iterator { return .{media, best_stream(media, .VIDEO)}; }
// [frames] of the best audio stream. No such stream sets `last_error`.
audio_frames :: (media: *Media_File) -> Frame_Iterator { return .{media, best_stream(media, .AUDIO)}; }
Frame_Iterator :: struct { media: *Media_File; stream_index: s32; }
for_expansion :: (iterator: Frame_Iterator, body: Code, flags: For_Flags) #expand {
    `it_index := -1;
    while true {
        `it := next_frame(iterator.media, iterator.stream_index);
        if !it break;
        it_index += 1;
        #insert body;
    }
}

// `for frame: decoded_frames(*media, packet) {...}`: the frames that one packet yields, from the decoder of the
// packet's own stream. Use with `packets` to decode several streams together. Then, for each stream, drain what the
// decoder still holds with `decoded_frames(*media, null, stream_index)`.
decoded_frames :: (media: *Media_File, packet: *AVPacket, flush_stream := -1) -> Decode_Iterator {
    return .{media, packet, cast(s32) (ifx packet then packet.stream_index else flush_stream)};
}
Decode_Iterator :: struct { media: *Media_File; packet: *AVPacket; stream_index: s32; }
for_expansion :: (iterator: Decode_Iterator, body: Code, flags: For_Flags) #expand {
    `it_index := -1;
    decoder, open_error := open_decoder(iterator.media, iterator.stream_index);
    if open_error.code iterator.media.last_error = open_error;
    else {
        send_result := C.avcodec_send_packet(decoder, iterator.packet);
        if send_result < 0 && send_result != AVERROR_EOF
            iterator.media.last_error = av_check(send_result, tprint("decoding stream %", iterator.stream_index));
        while true {
            `it := receive_decoded(iterator.media, iterator.stream_index, decoder);
            if !it break;
            it_index += 1;
            #insert body;
        }
    }
}

// Jumps to the last keyframe at or before `seconds`, and resets all decoders.
seek_media :: (media: *Media_File, seconds: float64) -> Av_Error {
    target := cast(s64) (seconds * AV_TIME_BASE);
    if media.format.start_time != AV_NOPTS_VALUE target += media.format.start_time;
    r := C.av_seek_frame(media.format, -1, target, C.AVSEEK_FLAG_BACKWARD);
    if r < 0 return av_check(r, "seeking");
    for media.decoders if it C.avcodec_flush_buffers(it);
    for * media.draining it.* = false;
    media.read_failed = false;
    return .{};
}

// A value from the file's metadata such as "title", or an empty string. Static for the life of `media`.
media_metadata :: (media: *Media_File, key: string) -> string {
    return dictionary_value(media.format.metadata, key);
}

// A timestamp in seconds. Gives 0 for AV_NOPTS_VALUE.
to_seconds :: (timestamp: s64, time_base: AVRational) -> float64 {
    if timestamp == AV_NOPTS_VALUE || time_base.den == 0 return 0;
    return (cast(float64) timestamp) * av_q2d(time_base);
}

// ---- Frames ---------------------------------------------------------------------------------------------------------

frame_seconds :: (frame: *AVFrame) -> float64 { return to_seconds(frame.pts, frame.time_base); }
frame_pixel_format :: (frame: *AVFrame) -> AVPixelFormat { return cast(AVPixelFormat) frame.format; }
frame_sample_format :: (frame: *AVFrame) -> AVSampleFormat { return cast(AVSampleFormat) frame.format; }

// A new writable video frame. Release with [free_frame].
alloc_video_frame :: (width: s32, height: s32, format: AVPixelFormat) -> *AVFrame, Av_Error {
    frame := C.av_frame_alloc();
    if !frame return null, av_check(AVERROR_ENOMEM, "allocating frame");
    frame.width = width;
    frame.height = height;
    frame.format = cast(s32) format;
    r := C.av_frame_get_buffer(frame, 0);
    if r < 0 { C.av_frame_free(*frame); return null, av_check(r, "allocating video frame"); }
    return frame, .{};
}

// A new writable audio frame, with the default channel layout for `channels`. Release with [free_frame].
alloc_audio_frame :: (samples: s32, sample_rate: s32, channels: s32, format: AVSampleFormat) -> *AVFrame, Av_Error {
    frame := C.av_frame_alloc();
    if !frame return null, av_check(AVERROR_ENOMEM, "allocating frame");
    frame.nb_samples = samples;
    frame.sample_rate = sample_rate;
    frame.format = cast(s32) format;
    C.av_channel_layout_default(*frame.ch_layout, channels);
    r := C.av_frame_get_buffer(frame, 0);
    if r < 0 { C.av_frame_free(*frame); return null, av_check(r, "allocating audio frame"); }
    return frame, .{};
}

// A new reference to the same pixels or samples. Keeps a frame from an iterator. Release with [free_frame].
clone_frame :: (frame: *AVFrame) -> *AVFrame { return C.av_frame_clone(frame); }

// Sets the pointer to null. Safe on null.
free_frame :: (frame: **AVFrame) { C.av_frame_free(frame); }

// One plane of a video frame. Rows are `stride` bytes apart, and `row_bytes` of each row hold pixels.
Video_Plane :: struct {
    data: *u8;
    stride: int;
    row_bytes: int;
    height: int;
}

// Plane 0 of YUV420P is Y, plane 1 is U and plane 2 is V. Packed formats such as RGB24 have only plane 0. Gives a
// plane with null `data` for one the format doesn't have.
video_plane :: (frame: *AVFrame, plane: int) -> Video_Plane {
    format := frame_pixel_format(frame);
    if plane < 0 || plane >= 4 || plane >= C.av_pix_fmt_count_planes(format) return .{};
    out: Video_Plane;
    out.data = frame.data[plane];
    out.stride = frame.linesize[plane];
    out.row_bytes = C.av_image_get_linesize(format, frame.width, cast(s32) plane);
    out.height = frame.height;
    if plane == 1 || plane == 2 {
        shift := C.av_pix_fmt_desc_get(format).log2_chroma_h;
        out.height = (out.height + (1 << shift) - 1) >> shift;
    }
    return out;
}

// The pixel bytes of row `y`.
plane_row :: (plane: Video_Plane, y: int) -> [] u8 {
    row: [] u8;
    row.data = plane.data + y * plane.stride;
    row.count = plane.row_bytes;
    return row;
}

// The samples of an audio frame as `[] T`. T must match the frame's format: u8, s16, s32, s64, float32 or float64.
// Planar formats have one plane per channel. Packed formats have one interleaved plane, which is channel 0, of
// `nb_samples * channels` values. Gives an empty array for a mismatch.
audio_samples :: (frame: *AVFrame, $T: Type, channel := 0) -> [] T {
    out: [] T;
    format := frame_sample_format(frame);
    #if T == u8           wanted, planar := AVSampleFormat.U8, AVSampleFormat.U8P;
    else #if T == s16     wanted, planar := AVSampleFormat.S16, AVSampleFormat.S16P;
    else #if T == s32     wanted, planar := AVSampleFormat.S32, AVSampleFormat.S32P;
    else #if T == s64     wanted, planar := AVSampleFormat.S64, AVSampleFormat.S64P;
    else #if T == float32 wanted, planar := AVSampleFormat.FLT, AVSampleFormat.FLTP;
    else #if T == float64 wanted, planar := AVSampleFormat.DBL, AVSampleFormat.DBLP;
    else #assert(false, "audio_samples: T must be u8, s16, s32, s64, float32 or float64");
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
}

// ---- Scaling --------------------------------------------------------------------------------------------------------

Scale_Algorithm :: enum s32 {
    FAST_BILINEAR :: 1;
    BILINEAR      :: 2;
    BICUBIC       :: 4;
    POINT         :: 0x10;
    AREA          :: 0x20;
    LANCZOS       :: 0x200;
}

// Converts video frames to one size and pixel format, from whatever arrives. Release with [close_scaler].
//
//     scaler := make_scaler(320, 240, .RGB24);
//     defer close_scaler(*scaler);
//     rgb, err := scale_frame(*scaler, frame);
Scaler :: struct {
    width: s32;
    height: s32;
    format: AVPixelFormat;
    algorithm: Scale_Algorithm;

    context_: *C.SwsContext;
    output: *AVFrame;
    configured_for: *C.SwsContext;
    source_range: C.AVColorRange;
    source_colorspace: C.AVColorSpace;
}

make_scaler :: (width: s32, height: s32, format: AVPixelFormat, algorithm := Scale_Algorithm.BICUBIC) -> Scaler {
    return .{width = width, height = height, format = format, algorithm = algorithm};
}

// The result belongs to the scaler and stays valid until its next call. It keeps the source's timestamps.
scale_frame :: (scaler: *Scaler, source: *AVFrame) -> *AVFrame, Av_Error {
    // SWS_ACCURATE_RND and SWS_FULL_CHR_H_INT: slower than the defaults, but values match what the math says.
    flags := (cast(s32) scaler.algorithm) | 0x40000 | 0x2000;
    scaler.context_ = C.sws_getCachedContext(scaler.context_, source.width, source.height, frame_pixel_format(source),
        scaler.width, scaler.height, scaler.format, flags, null, null, null);
    if !scaler.context_ return null, av_check(AVERROR_EINVAL, tprint("scaling from % to %", pixel_format_name(frame_pixel_format(source)), pixel_format_name(scaler.format)));
    // sws_scale only sees pixel data, so tell it how to read this source's YUV. Formats like RGB refuse, which is fine.
    if scaler.configured_for != scaler.context_ || scaler.source_range != source.color_range || scaler.source_colorspace != source.colorspace {
        inverse_table, table: *s32;
        source_range, destination_range, brightness, contrast, saturation: s32;
        if C.sws_getColorspaceDetails(scaler.context_, *inverse_table, *source_range, *table, *destination_range, *brightness, *contrast, *saturation) >= 0 {
            // Without a tag, keep what swscale chose from the format: full range for gray and yuvj420p, say.
            if source.color_range == .AVCOL_RANGE_JPEG source_range = 1;
            else if source.color_range == .AVCOL_RANGE_MPEG source_range = 0;
            coefficients := C.sws_getCoefficients(cast(s32) source.colorspace);
            C.sws_setColorspaceDetails(scaler.context_, coefficients, source_range, table, destination_range, brightness, contrast, saturation);
        }
        scaler.configured_for = scaler.context_;
        scaler.source_range = source.color_range;
        scaler.source_colorspace = source.colorspace;
    }
    if !scaler.output {
        output, err := alloc_video_frame(scaler.width, scaler.height, scaler.format);
        if err.code return null, err;
        scaler.output = output;
    }
    r := C.av_frame_make_writable(scaler.output);
    if r < 0 return null, av_check(r, "scaling");
    C.av_frame_copy_props(scaler.output, source);
    // Those described the source's pixels, and these are ours.
    scaler.output.color_range = .AVCOL_RANGE_UNSPECIFIED;
    scaler.output.colorspace = .AVCOL_SPC_UNSPECIFIED;
    scaler.output.chroma_location = .AVCHROMA_LOC_UNSPECIFIED;
    C.sws_scale(scaler.context_, source.data.data, source.linesize.data, 0, source.height, scaler.output.data.data, scaler.output.linesize.data);
    return scaler.output, .{};
}

close_scaler :: (scaler: *Scaler) {
    C.sws_freeContext(scaler.context_);
    C.av_frame_free(*scaler.output);
    scaler.* = .{};
}

// ---- Resampling -----------------------------------------------------------------------------------------------------

// Converts audio frames to one sample rate, channel count and sample format. Release with [close_resampler].
//
//     resampler := make_resampler(44100, 2, .S16);
//     defer close_resampler(*resampler);
//     for frame: audio_frames(*media) {
//         out, err := resample_frame(*resampler, frame);
//         ...
//     }
//     last, err := resample_frame(*resampler, null);   // what it still holds
Resampler :: struct {
    sample_rate: s32;
    channels: s32;
    format: AVSampleFormat;

    context_: *C.SwrContext;
    output: *AVFrame;
    capacity: s32;
    next_pts: s64;
}

make_resampler :: (sample_rate: s32, channels: s32, format: AVSampleFormat) -> Resampler {
    return .{sample_rate = sample_rate, channels = channels, format = format};
}

// Pass null to flush at the end. The result belongs to the resampler and stays valid until its next call. It may have
// `nb_samples == 0`, as resampling buffers input. Its `pts` counts output samples and its `time_base` is 1/sample_rate.
// Every frame must have the same format as the first.
resample_frame :: (resampler: *Resampler, source: *AVFrame) -> *AVFrame, Av_Error {
    if !resampler.context_ {
        if !source return null, av_check(AVERROR_EINVAL, "flushing a resampler that never had input");
        layout: AVChannelLayout;
        C.av_channel_layout_default(*layout, resampler.channels);
        defer C.av_channel_layout_uninit(*layout);
        r := C.swr_alloc_set_opts2(*resampler.context_, *layout, resampler.format, resampler.sample_rate,
            *source.ch_layout, frame_sample_format(source), source.sample_rate, 0, null);
        if r < 0 return null, av_check(r, "setting up resampler");
        r = C.swr_init(resampler.context_);
        if r < 0 return null, av_check(r, "setting up resampler");
    }
    input_samples := ifx source then source.nb_samples else 0;
    wanted := C.swr_get_out_samples(resampler.context_, input_samples);
    if wanted < 0 return null, av_check(wanted, "resampling");
    if wanted == 0 wanted = 1;
    if !resampler.output || resampler.capacity < wanted {
        C.av_frame_free(*resampler.output);
        output, err := alloc_audio_frame(wanted, resampler.sample_rate, resampler.channels, resampler.format);
        if err.code return null, err;
        resampler.output = output;
        resampler.capacity = wanted;
    }
    output := resampler.output;
    r := C.av_frame_make_writable(output);
    if r < 0 return null, av_check(r, "resampling");
    input_data: **u8;
    if source input_data = source.extended_data;
    written := C.swr_convert(resampler.context_, output.extended_data, resampler.capacity, input_data, input_samples);
    if written < 0 return null, av_check(written, "resampling");
    output.nb_samples = written;
    output.pts = resampler.next_pts;
    output.time_base = .{num = 1, den = resampler.sample_rate};
    resampler.next_pts += written;
    return output, .{};
}

close_resampler :: (resampler: *Resampler) {
    C.swr_free(*resampler.context_);
    C.av_frame_free(*resampler.output);
    resampler.* = .{};
}

// ---- Filter graphs --------------------------------------------------------------------------------------------------

// A one-input, one-output libavfilter graph, written like ffmpeg's -vf or -af. See the README for which filters are built.
//
//     graph, err := make_filter_graph("hflip,scale=320:-2", first_frame);
//     defer close_filter_graph(*graph);
//     for output: filtered_frames(*graph, frame) {...}
//     for output: filtered_frames(*graph, null) {...}   // what it still holds at the end
Filter_Graph :: struct {
    graph: *C.AVFilterGraph_1;
    source: *C.AVFilterContext;
    sink: *C.AVFilterContext;
    output: *AVFrame;
    last_error: Av_Error;
}

// `like` gives the input's kind and format: video if it has a width, otherwise audio. A frame from a decoder or an
// allocated one both work. It should have `time_base` set, or the graph uses 1/AV_TIME_BASE for its timestamps.
make_filter_graph :: (description: string, like: *AVFrame) -> Filter_Graph, Av_Error {
    g: Filter_Graph;
    g.graph = C.avfilter_graph_alloc();
    g.output = C.av_frame_alloc();
    if !g.graph || !g.output { close_filter_graph(*g); return g, av_check(AVERROR_ENOMEM, "making filter graph"); }

    // An unset time base is 0/1 in a frame, and not usable as one.
    time_base := ifx like.time_base.num then like.time_base else AV_TIME_BASE_Q;
    is_video := like.width > 0;
    sink_filter := C.avfilter_get_by_name(ifx is_video then "buffersink".data else "abuffersink".data);
    g.source = C.avfilter_graph_alloc_filter(g.graph, C.avfilter_get_by_name(ifx is_video then "buffer".data else "abuffer".data), "in");
    if !g.source { close_filter_graph(*g); return g, av_check(AVERROR_ENOMEM, "making filter graph"); }

    // Every property the source knows of, so that real frames don't count as a mid-stream format change.
    parameters := C.av_buffersrc_parameters_alloc();
    if !parameters { close_filter_graph(*g); return g, av_check(AVERROR_ENOMEM, "making filter graph"); }
    defer C.av_free(parameters);
    parameters.format = like.format;
    parameters.time_base = time_base;
    if is_video {
        parameters.width = like.width;
        parameters.height = like.height;
        parameters.sample_aspect_ratio = ifx like.sample_aspect_ratio.den then like.sample_aspect_ratio else AVRational.{num = 1, den = 1};
        parameters.color_space = like.colorspace;
        parameters.color_range = like.color_range;
        parameters.chroma_location = like.chroma_location;
        parameters.alpha_mode = like.alpha_mode;
    } else {
        parameters.sample_rate = like.sample_rate;
        parameters.ch_layout = like.ch_layout;   // set() below copies it
    }
    r := C.av_buffersrc_parameters_set(g.source, parameters);
    if r >= 0 r = C.avfilter_init_str(g.source, null);
    if r >= 0 r = C.avfilter_graph_create_filter(*g.sink, sink_filter, "out", null, null, g.graph);
    if r < 0 {
        err := av_check(r, "making filter graph");
        close_filter_graph(*g);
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
        err := av_check(r, tprint("filter graph \"%\"", description));
        close_filter_graph(*g);
        return g, err;
    }
    return g, .{};
}

// Feeds one frame. Pass null to mark the end of the input. The frame isn't consumed, and stays the caller's.
push_filter_frame :: (graph: *Filter_Graph, frame: *AVFrame) -> Av_Error {
    KEEP_REF :: 8;   // AV_BUFFERSRC_FLAG_KEEP_REF, an enum the generator leaves anonymous
    return av_check(C.av_buffersrc_add_frame_flags(graph.source, frame, KEEP_REF), "feeding filter graph");
}

// A frame from the graph, or null when it needs more input or has finished. A real failure goes to `last_error`. The
// frame belongs to the graph and stays valid until the next call. Its `time_base` is set.
pull_filter_frame :: (graph: *Filter_Graph) -> *AVFrame {
    C.av_frame_unref(graph.output);
    r := C.av_buffersink_get_frame(graph.sink, graph.output);
    if r >= 0 {
        graph.output.time_base = C.av_buffersink_get_time_base(graph.sink);
        return graph.output;
    }
    if r != AVERROR_EAGAIN && r != AVERROR_EOF graph.last_error = av_check(r, "reading filter graph");
    return null;
}

// `for output: filtered_frames(*graph, input) {...}`: pushes one input frame (or null at the end), then gives what comes out.
filtered_frames :: (graph: *Filter_Graph, input: *AVFrame) -> Filter_Iterator { return .{graph, input}; }
Filter_Iterator :: struct { graph: *Filter_Graph; input: *AVFrame; }
for_expansion :: (iterator: Filter_Iterator, body: Code, flags: For_Flags) #expand {
    `it_index := -1;
    push_error := push_filter_frame(iterator.graph, iterator.input);
    if push_error.code iterator.graph.last_error = push_error;
    while true {
        `it := pull_filter_frame(iterator.graph);
        if !it break;
        it_index += 1;
        #insert body;
    }
}

close_filter_graph :: (graph: *Filter_Graph) {
    C.avfilter_graph_free(*graph.graph);
    C.av_frame_free(*graph.output);
    graph.* = .{};
}

// ---- Writing --------------------------------------------------------------------------------------------------------

// An open output, from [create_media]. The order of calls is:
//
//     writer, err := create_media("out.mp4");
//     defer close_media_writer(*writer);
//     video, err2 := add_video_stream(*writer, .{width = 640, height = 480, frame_rate = .{num = 25, den = 1}});
//     err = begin_writing(*writer);
//     for ... err = write_frame(*writer, video, frame);
//     err = finish_writing(*writer);
//
// [write_frame] converts a frame that doesn't match its stream, and picks up timestamps. Without [finish_writing] the
// file is left incomplete.
Media_Writer :: struct {
    format: *AVFormatContext;
    path: string;
    streams: [..] *Output_Stream;
    packet: *AVPacket;
    header_written: bool;
    trailer_written: bool;
}

// One stream of a [Media_Writer]. Owned by the writer.
Output_Stream :: struct {
    index: s32;
    raw: *AVStream;
    encoder: *AVCodecContext;     // null for a copied stream
    source_time_base: AVRational; // of a copied stream

    next_pts: s64;
    last_pts: s64 = S64_MIN;
    finished: bool;

    scaler: Scaler;
    resampler: Resampler;
    fifo: *C.AVAudioFifo;
    chunk: *AVFrame;
}

Video_Settings :: struct {
    codec: AVCodecID = .NONE;            // NONE: the container's default video codec
    encoder_name: string;                // instead of codec, to choose by name, such as "prores_ks"
    width: s32;
    height: s32;
    pixel_format: AVPixelFormat = .NONE; // NONE: the encoder's first choice
    frame_rate: AVRational = .{num = 25, den = 1};
    bit_rate: s64;                       // 0: the encoder's default
    gop_size: s32 = 12;                  // frames between keyframes
    threads: s32;                        // 0: from the CPU count, where the codec allows that
    options: string;                     // encoder options, as "key=value:key=value"
    allow_experimental: bool;
}

Audio_Settings :: struct {
    codec: AVCodecID = .NONE;              // NONE: the container's default audio codec
    encoder_name: string;
    sample_rate: s32 = 48000;
    channels: s32 = 2;
    sample_format: AVSampleFormat = .NONE; // NONE: the encoder's first choice
    bit_rate: s64;
    threads: s32;
    options: string;
    allow_experimental: bool;             // FFmpeg's native opus and vorbis encoders need this
}

// `path` picks the container by its extension, unless `format_name` names one ("matroska", "mp4").
create_media :: (path: string, format_name := "") -> Media_Writer, Av_Error {
    w: Media_Writer;
    r := C.avformat_alloc_output_context2(*w.format, null, ifx format_name then temp_c_string(format_name) else null, temp_c_string(path));
    if r < 0 return w, av_check(r, tprint("creating %", path));
    w.path = copy_string(path);
    w.packet = C.av_packet_alloc();
    if !w.packet { close_media_writer(*w); return w, av_check(AVERROR_ENOMEM, "creating output"); }
    return w, .{};
}

add_video_stream :: (writer: *Media_Writer, settings: Video_Settings) -> *Output_Stream, Av_Error {
    id := ifx settings.codec != .NONE then settings.codec else writer.format.oformat.video_codec;
    codec, err := find_encoder(id, settings.encoder_name);
    if err.code return null, err;
    if settings.width <= 0 || settings.height <= 0 return null, av_check(AVERROR_EINVAL, "add_video_stream: width and height are required");

    encoder := C.avcodec_alloc_context3(codec);
    if !encoder return null, av_check(AVERROR_ENOMEM, "add_video_stream");
    encoder.width = settings.width;
    encoder.height = settings.height;
    encoder.time_base = av_inv_q(settings.frame_rate);
    encoder.framerate = settings.frame_rate;
    encoder.gop_size = settings.gop_size;
    if settings.bit_rate encoder.bit_rate = settings.bit_rate;
    encoder.thread_count = settings.threads;
    encoder.pix_fmt = settings.pixel_format;
    if encoder.pix_fmt == .NONE {
        supported: *void;
        count: s32;
        r := C.avcodec_get_supported_config(encoder, codec, .AV_CODEC_CONFIG_PIX_FORMAT, 0, *supported, *count);
        encoder.pix_fmt = ifx r >= 0 && count > 0 then (cast(*AVPixelFormat) supported).* else .YUV420P;
    }
    // JPEG is full-range by definition.
    if codec.id == .MJPEG encoder.color_range = .AVCOL_RANGE_JPEG;
    if settings.allow_experimental encoder.strict_std_compliance = C.FF_COMPLIANCE_EXPERIMENTAL;
    return add_encoded_stream(writer, encoder, codec, settings.options);
}

add_audio_stream :: (writer: *Media_Writer, settings: Audio_Settings) -> *Output_Stream, Av_Error {
    id := ifx settings.codec != .NONE then settings.codec else writer.format.oformat.audio_codec;
    codec, err := find_encoder(id, settings.encoder_name);
    if err.code return null, err;

    encoder := C.avcodec_alloc_context3(codec);
    if !encoder return null, av_check(AVERROR_ENOMEM, "add_audio_stream");
    encoder.sample_rate = settings.sample_rate;
    C.av_channel_layout_default(*encoder.ch_layout, settings.channels);
    encoder.time_base = .{num = 1, den = settings.sample_rate};
    if settings.bit_rate encoder.bit_rate = settings.bit_rate;
    encoder.thread_count = settings.threads;
    encoder.sample_fmt = settings.sample_format;
    if encoder.sample_fmt == .NONE {
        supported: *void;
        count: s32;
        r := C.avcodec_get_supported_config(encoder, codec, .AV_CODEC_CONFIG_SAMPLE_FORMAT, 0, *supported, *count);
        encoder.sample_fmt = ifx r >= 0 && count > 0 then (cast(*AVSampleFormat) supported).* else .S16;
    }
    if settings.allow_experimental encoder.strict_std_compliance = C.FF_COMPLIANCE_EXPERIMENTAL;
    stream, stream_error := add_encoded_stream(writer, encoder, codec, settings.options);
    if stream_error.code return null, stream_error;

    // Encoders want fixed-size frames, and frames arrive in any size. PCM has no fixed size, so it gets a usual one.
    chunk_samples := stream.encoder.frame_size;
    if chunk_samples <= 0 chunk_samples = 1024;
    stream.fifo = C.av_audio_fifo_alloc(stream.encoder.sample_fmt, settings.channels, chunk_samples);
    chunk, chunk_error := alloc_audio_frame(chunk_samples, settings.sample_rate, settings.channels, stream.encoder.sample_fmt);
    if !stream.fifo || chunk_error.code return null, av_check(AVERROR_ENOMEM, "add_audio_stream");
    stream.chunk = chunk;
    stream.resampler = make_resampler(settings.sample_rate, settings.channels, stream.encoder.sample_fmt);
    return stream, .{};
}

// Adds a stream whose packets pass through [write_packet] unchanged, without re-encoding.
add_copy_stream :: (writer: *Media_Writer, source: Stream_Info) -> *Output_Stream, Av_Error {
    raw := C.avformat_new_stream(writer.format, null);
    if !raw return null, av_check(AVERROR_ENOMEM, "add_copy_stream");
    r := C.avcodec_parameters_copy(raw.codecpar, source.raw.codecpar);
    if r < 0 return null, av_check(r, "add_copy_stream");
    raw.codecpar.codec_tag = 0;
    raw.time_base = source.time_base;
    stream := New(Output_Stream);
    stream.index = raw.index;
    stream.raw = raw;
    stream.source_time_base = source.time_base;
    array_add(*writer.streams, stream);
    return stream, .{};
}

// Opens the file and writes the header. Add all streams first.
begin_writing :: (writer: *Media_Writer) -> Av_Error {
    if !(writer.format.oformat.flags & C.AVFMT_NOFILE) {
        r := C.avio_open(*writer.format.pb, temp_c_string(writer.path), C.AVIO_FLAG_WRITE);
        if r < 0 return av_check(r, tprint("opening % for writing", writer.path));
    }
    r := C.avformat_write_header(writer.format, null);
    if r < 0 return av_check(r, tprint("writing header of %", writer.path));
    writer.header_written = true;
    return .{};
}

// Encodes one frame, which stays the caller's. A video frame that isn't the stream's size or format is scaled, and an
// audio frame in another format or rate is resampled. Audio can come in any amount per call.
//
// Video timestamps: `pts` with `time_base` set is converted, `pts` without `time_base` is taken as the stream's frame
// count, and AV_NOPTS_VALUE continues the count by one. Audio timestamps always count samples.
write_frame :: (writer: *Media_Writer, stream: *Output_Stream, frame: *AVFrame) -> Av_Error {
    if !stream.encoder return av_check(AVERROR_EINVAL, "write_frame on a copied stream; use write_packet");
    if stream.encoder.codec_type == .VIDEO return write_video_frame(writer, stream, frame);
    return write_audio_frame(writer, stream, frame);
}

// Writes an already encoded packet, such as one from `packets`, to a stream from [add_copy_stream]. The packet is left
// empty; its data is taken.
write_packet :: (writer: *Media_Writer, stream: *Output_Stream, packet: *AVPacket) -> Av_Error {
    C.av_packet_rescale_ts(packet, stream.source_time_base, stream.raw.time_base);
    packet.stream_index = stream.index;
    packet.pos = -1;
    return av_check(C.av_interleaved_write_frame(writer.format, packet), "writing packet");
}

// Flushes all encoders and writes the trailer.
finish_writing :: (writer: *Media_Writer) -> Av_Error {
    if writer.trailer_written return .{};
    for stream: writer.streams {
        if !stream.encoder || stream.finished continue;
        stream.finished = true;
        if stream.encoder.codec_type == .AUDIO {
            err := flush_audio(writer, stream);
            if err.code return err;
        }
        err := encode_and_write(writer, stream, null);
        if err.code return err;
    }
    writer.trailer_written = true;
    return av_check(C.av_write_trailer(writer.format), tprint("finishing %", writer.path));
}

close_media_writer :: (writer: *Media_Writer) {
    for stream: writer.streams {
        C.avcodec_free_context(*stream.encoder);
        close_scaler(*stream.scaler);
        close_resampler(*stream.resampler);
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

#import "Basic";
#import "Math";

// ---- Reading internals ---------------------------------------------------------------------------------------------

finish_open :: (media: *Media_File, name: string) -> Media_File, Av_Error {
    r := C.avformat_find_stream_info(media.format, null);
    if r < 0 {
        err := av_check(r, tprint("reading stream info of %", name));
        close_media(media);
        return media.*, err;
    }
    media.packet = C.av_packet_alloc();
    media.frame = C.av_frame_alloc();
    if !media.packet || !media.frame {
        close_media(media);
        return media.*, av_check(AVERROR_ENOMEM, "opening media");
    }
    count := media.format.nb_streams;
    media.streams = NewArray(count, Stream_Info);
    media.decoders = NewArray(count, *AVCodecContext);
    media.draining = NewArray(count, bool);
    for * media.streams it.* = describe_stream(media.format.streams[it_index]);
    media.container_name = to_string(media.format.iformat.name);
    if media.format.duration != AV_NOPTS_VALUE media.duration_seconds = (cast(float64) media.format.duration) / AV_TIME_BASE;
    media.bit_rate = media.format.bit_rate;
    return media.*, .{};
}

describe_stream :: (stream: *AVStream) -> Stream_Info {
    par := stream.codecpar;
    info: Stream_Info;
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
        info.pixel_format = cast(AVPixelFormat) par.format;
        info.frame_rate = stream.avg_frame_rate;
        if !info.frame_rate.num info.frame_rate = stream.r_frame_rate;
    } else if info.kind == .AUDIO {
        info.sample_rate = par.sample_rate;
        info.channels = par.ch_layout.nb_channels;
        info.sample_format = cast(AVSampleFormat) par.format;
    }
    return info;
}

dictionary_value :: (dictionary: *C.AVDictionary, key: string) -> string {
    entry := C.av_dict_get(dictionary, temp_c_string(key), null, 0);
    if !entry return "";
    return to_string(entry.value);
}

// A frame, or `done` when the decoder has finished. Neither means it needs another packet.
receive_decoded :: (media: *Media_File, stream_index: s32, decoder: *AVCodecContext) -> frame: *AVFrame, done: bool {
    frame := media.frame;
    C.av_frame_unref(frame);
    r := C.avcodec_receive_frame(decoder, frame);
    if r == 0 {
        if frame.best_effort_timestamp != AV_NOPTS_VALUE frame.pts = frame.best_effort_timestamp;
        frame.time_base = media.streams[stream_index].time_base;
        return frame, false;
    }
    if r == AVERROR_EAGAIN return null, false;
    if r == AVERROR_EOF return null, true;
    media.last_error = av_check(r, tprint("decoding stream %", stream_index));
    return null, true;
}

codec_names :: (encoders: bool) -> [] string {
    push_allocator(temp);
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
    push_context new_context { memcpy(buffer, source.data.data + source.position, count); }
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

// va_list goes through as an opaque pointer to av_log_format_line2, FFmpeg's own formatter, so this needs no libc
// vsnprintf (which UCRT doesn't export) and no knowledge of va_list. See c_extra.jai for why that's portable.
log_trampoline :: (avcl: *void, level: s32, fmt: *u8, vl: *void) #c_call {
    if level > C.av_log_get_level() return;
    handler := log_handler;
    if !handler return;
    line: [1024] u8 = ---;
    print_prefix: s32;   // 0: only the message; the component comes separately
    C.av_log_format_line2(avcl, level, fmt, vl, line.data, line.count, *print_prefix);
    component: *u8;
    if avcl {
        class := (cast(**C.AVClass) avcl).*;
        if class && class.item_name component = class.item_name(avcl);
    }
    new_context: #Context;
    push_context new_context {
        message := to_string(line.data);
        while message.count && message[message.count - 1] == #char "\n" message.count -= 1;
        if message.count handler(cast(Ffmpeg_Log_Level) level, ifx component then to_string(component) else "", message);
    }
}

// ---- Writing internals ---------------------------------------------------------------------------------------------

find_encoder :: (id: AVCodecID, name: string) -> *C.AVCodec, Av_Error {
    codec: *C.AVCodec;
    if name {
        codec = C.avcodec_find_encoder_by_name(temp_c_string(name));
        if !codec return null, av_check(AVERROR_ENCODER_NOT_FOUND, tprint("finding encoder %", name));
        return codec, .{};
    }
    if id == .NONE return null, av_check(AVERROR_ENCODER_NOT_FOUND, "this container has no default codec of that kind");
    codec = C.avcodec_find_encoder(id);
    if !codec return null, av_check(AVERROR_ENCODER_NOT_FOUND, tprint("finding encoder for %, which this build doesn't include", codec_name(id)));
    return codec, .{};
}

add_encoded_stream :: (writer: *Media_Writer, encoder_in: *AVCodecContext, codec: *C.AVCodec, options: string) -> *Output_Stream, Av_Error {
    encoder := encoder_in;
    if writer.format.oformat.flags & C.AVFMT_GLOBALHEADER encoder.flags |= C.AV_CODEC_FLAG_GLOBAL_HEADER;
    dictionary: *C.AVDictionary;
    defer C.av_dict_free(*dictionary);
    r: s32;
    if options r = C.av_dict_parse_string(*dictionary, temp_c_string(options), "=", ":", 0);
    if r >= 0 r = C.avcodec_open2(encoder, codec, *dictionary);
    doing := tprint("opening encoder %", to_string(codec.name));
    if r < 0 { C.avcodec_free_context(*encoder); return null, av_check(r, doing); }

    raw := C.avformat_new_stream(writer.format, null);
    if !raw { C.avcodec_free_context(*encoder); return null, av_check(AVERROR_ENOMEM, doing); }
    r = C.avcodec_parameters_from_context(raw.codecpar, encoder);
    if r < 0 { C.avcodec_free_context(*encoder); return null, av_check(r, doing); }
    raw.time_base = encoder.time_base;
    raw.avg_frame_rate = encoder.framerate;

    stream := New(Output_Stream);
    stream.index = raw.index;
    stream.raw = raw;
    stream.encoder = encoder;
    if encoder.codec_type == .VIDEO stream.scaler = make_scaler(encoder.width, encoder.height, encoder.pix_fmt);
    array_add(*writer.streams, stream);
    return stream, .{};
}

// Sends one frame (or null to flush) and writes every packet the encoder gives back.
encode_and_write :: (writer: *Media_Writer, stream: *Output_Stream, frame: *AVFrame) -> Av_Error {
    r := C.avcodec_send_frame(stream.encoder, frame);
    if r < 0 return av_check(r, tprint("encoding stream %", stream.index));
    packet := writer.packet;
    while true {
        r = C.avcodec_receive_packet(stream.encoder, packet);
        if r == AVERROR_EAGAIN || r == AVERROR_EOF return .{};
        if r < 0 return av_check(r, tprint("encoding stream %", stream.index));
        C.av_packet_rescale_ts(packet, stream.encoder.time_base, stream.raw.time_base);
        packet.stream_index = stream.index;
        r = C.av_interleaved_write_frame(writer.format, packet);
        if r < 0 return av_check(r, tprint("writing stream %", stream.index));
    }
    return .{};
}

write_video_frame :: (writer: *Media_Writer, stream: *Output_Stream, frame_in: *AVFrame) -> Av_Error {
    frame := frame_in;
    encoder := stream.encoder;
    if frame.width != encoder.width || frame.height != encoder.height || frame_pixel_format(frame) != encoder.pix_fmt {
        scaled, err := scale_frame(*stream.scaler, frame);
        if err.code return err;
        frame = scaled;
    }

    pts := stream.next_pts;
    if frame.pts != AV_NOPTS_VALUE {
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
    frame.pict_type = .AV_PICTURE_TYPE_NONE;   // a decoder's frame types would force the encoder's hand
    err := encode_and_write(writer, stream, frame);
    frame.pts = saved_pts;
    frame.pict_type = saved_type;
    return err;
}

write_audio_frame :: (writer: *Media_Writer, stream: *Output_Stream, frame_in: *AVFrame) -> Av_Error {
    frame := frame_in;
    encoder := stream.encoder;
    needs_conversion := stream.resampler.context_ != null
        || frame_sample_format(frame) != encoder.sample_fmt
        || frame.sample_rate != encoder.sample_rate
        || frame.ch_layout.nb_channels != encoder.ch_layout.nb_channels;
    if needs_conversion {
        converted, err := resample_frame(*stream.resampler, frame);
        if err.code return err;
        frame = converted;
    }
    if frame.nb_samples {
        r := C.av_audio_fifo_write(stream.fifo, cast(**void) frame.extended_data, frame.nb_samples);
        if r < 0 return av_check(r, "buffering audio");
    }
    while C.av_audio_fifo_size(stream.fifo) >= stream.chunk.nb_samples {
        err := write_audio_chunk(writer, stream, stream.chunk.nb_samples);
        if err.code return err;
    }
    return .{};
}

// Encodes `samples` from the FIFO in one frame. The chunk is reset to its full size afterwards.
write_audio_chunk :: (writer: *Media_Writer, stream: *Output_Stream, samples: s32) -> Av_Error {
    chunk := stream.chunk;
    full_size := chunk.nb_samples;
    defer chunk.nb_samples = full_size;
    r := C.av_frame_make_writable(chunk);
    if r < 0 return av_check(r, "encoding audio");
    r = C.av_audio_fifo_read(stream.fifo, cast(**void) chunk.extended_data, samples);
    if r < 0 return av_check(r, "encoding audio");
    chunk.nb_samples = samples;
    // An encoder that can't take a short last frame gets the rest of it as silence.
    SMALL_LAST_FRAME :: 1 << 6;
    VARIABLE_FRAME_SIZE :: 1 << 16;
    capabilities := stream.encoder.codec.capabilities;
    if samples < full_size && !(capabilities & (SMALL_LAST_FRAME | VARIABLE_FRAME_SIZE)) {
        C.av_samples_set_silence(chunk.extended_data, samples, full_size - samples, chunk.ch_layout.nb_channels, frame_sample_format(chunk));
        chunk.nb_samples = full_size;
    }
    chunk.pts = stream.next_pts;
    stream.next_pts += chunk.nb_samples;
    return encode_and_write(writer, stream, chunk);
}

flush_audio :: (writer: *Media_Writer, stream: *Output_Stream) -> Av_Error {
    if stream.resampler.context_ {
        rest, err := resample_frame(*stream.resampler, null);
        if err.code return err;
        if rest.nb_samples {
            r := C.av_audio_fifo_write(stream.fifo, cast(**void) rest.extended_data, rest.nb_samples);
            if r < 0 return av_check(r, "buffering audio");
        }
    }
    while true {
        left := C.av_audio_fifo_size(stream.fifo);
        if left <= 0 break;
        err := write_audio_chunk(writer, stream, min(left, stream.chunk.nb_samples));
        if err.code return err;
    }
    return .{};
}
