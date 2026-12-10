// Ogg Opus files (.opus): RFC 7845 over Ogg, RFC 3533. Reading goes through opusfile, which handles seeking, chained
// streams, gaps and damage. Writing is here in Jai: an Ogg Opus file is a header packet, a comment packet and the
// audio packets, cut into checksummed pages, which is short and fully specified.

// ---- The header and tags --------------------------------------------------------------------------------------

// What an Ogg Opus file's identification header (OpusHead, RFC 7845 section 5.1) says.
Ogg_Opus_Head :: struct {
    channels: int;
    pre_skip: int;              // Samples at 48 kHz to drop from the start: the encoder's lookahead.
    input_sample_rate: int;     // The rate of the original audio, for information: playback is at 48 kHz. 0 if unknown.
    output_gain_db: float;      // Gain to apply on playback, in steps of 1/256 dB. opusfile applies it.
    mapping_family: int;        // 0: mono or stereo, one stream. 1: Vorbis-order surround, up to 8 channels. 255: no layout.
    streams := 1;
    coupled_streams: int;
    mapping: [255] u8;          // For each channel, the stream channel it comes from. Used only when mapping_family != 0.
}

// The comment header (OpusTags): who made the file, and `KEY=value` comments such as `TITLE=...` and `ARTIST=...`.
Ogg_Opus_Tags :: struct {
    vendor: string;
    comments: [] string;
}

// The vendor string this module writes unless told otherwise.
OPUS_JAI_VENDOR :: "jai-libs opus binding";

// ---- Writing packets ---------------------------------------------------------------------------------------------

// Writes Ogg Opus pages: [open_ogg_opus_writer] for a file, [make_ogg_opus_writer] for memory. Give it packets with
// [write_packet], end it with [finish], and release it with [close]. You choose the encoder; [Ogg_Opus_Encoder] does
// all of it for you.
Ogg_Opus_Writer :: struct {
    bytes: [..] u8;          // Everything written so far, when writing to memory. From the allocator it was made with.
    path: string;            // The file written, or "" for memory.
    serial: u32;
    sequence: u32;
    granule: s64;            // Samples at 48 kHz up to the end of the last packet, counting pre-skip.
    page_granule: s64 = -1;  // The granule position of the last packet completed on the page being built, or -1.
    last_page_granule: s64;  // The granule position of the last page written.
    pre_skip: int;
    page_body: [..] u8;
    page_lacing: [..] u8;
    continued: bool;         // The page being built begins with the rest of a packet.
    state: enum u8 { CLOSED; WRITING; FINISHED; };
    file: File;
    allocator: Allocator;
}

// Starts an Ogg Opus file at `path`, writing its two header pages straight away. Pair it with [close], which is safe
// even when this fails. `head.channels` and `head.pre_skip` must be right for the packets that follow; [Ogg_Opus_Head]
// says what the rest mean. `serial` picks the stream's serial number, or 0 for one made from the clock.
open_ogg_opus_writer :: (path: string, head: Ogg_Opus_Head, tags := Ogg_Opus_Tags.{}, serial: u32 = 0) -> Ogg_Opus_Writer, Opus_Error {
    w: Ogg_Opus_Writer;
    file, ok := file_open(path, for_writing = true);
    if !ok return .{}, .{kind = .IO, message = tprint("opus.open_ogg_opus_writer: can't create %", path)};
    w.file = file;
    w.path = copy_string(path);
    error := start_writer(*w, head, tags, serial);
    if error.kind { close(*w); return .{}, error; }
    return w, .{};
} @Opens

// Starts an Ogg Opus stream in memory, in `bytes`, writing its two header pages straight away. Pair it with [close],
// which frees `bytes` too: take them first with `array_copy(w.bytes)`, or set `w.bytes = .{}` to keep them.
make_ogg_opus_writer :: (head: Ogg_Opus_Head, tags := Ogg_Opus_Tags.{}, serial: u32 = 0) -> Ogg_Opus_Writer, Opus_Error {
    w: Ogg_Opus_Writer;
    error := start_writer(*w, head, tags, serial);
    if error.kind { close(*w); return .{}, error; }
    return w, .{};
} @Opens

// Adds one Opus packet that decodes to `samples` samples per channel at 48 kHz: 960 for 20 ms. [packet_info] gives it
// for any packet. Pages are written as they fill, up to about a second of audio each.
write_packet :: (w: *Ogg_Opus_Writer, packet: [] u8, samples: int) -> Opus_Error {
    if w.state != .WRITING return writer_state_error(w, "write_packet");
    if samples < 0 || samples > 5760 return bad_arg(tprint("opus.write_packet: % samples; an Opus packet holds at most 5760 (120 ms)", samples));
    if !packet.count return bad_arg("opus.write_packet: an empty packet");
    // About a second per page, as opusenc does, so a seek reads little.
    if w.page_lacing.count && w.page_granule >= 0 && w.granule - w.last_page_granule >= 48000 {
        error := flush_page(w, false);
        if error.kind return error;
    }
    w.granule += samples;
    return add_packet(w, packet, w.granule);
}

// Ends the stream: marks its last page and writes it, then closes the file if there is one. `total_samples`, if not
// negative, is how many samples per channel at 48 kHz the audio really has, without pre-skip: the end of the last
// packet past that is trimmed on playback, so the file decodes to exactly that length. It must fall within the last
// page's audio. Call [close] afterwards all the same.
finish :: (w: *Ogg_Opus_Writer, total_samples := -1) -> Opus_Error {
    if w.state != .WRITING return writer_state_error(w, "finish");
    w.state = .FINISHED;
    if total_samples >= 0 {
        end := total_samples + w.pre_skip;
        if end > w.granule return bad_arg(tprint("opus.finish: % samples asked for, but the packets only hold %", total_samples, w.granule - w.pre_skip));
        if end <= w.last_page_granule || (w.page_granule < 0 && w.page_lacing.count == 0 && end != w.granule)
            return bad_arg(tprint("opus.finish: % samples ends before the last page's audio, which begins after %", total_samples, w.last_page_granule - w.pre_skip));
        w.granule = end;
    }
    w.page_granule = w.granule;
    error := flush_page(w, true);
    if w.path && error.kind == .NONE {
        file_close(*w.file);
        w.file = .{};
    }
    return error;
}

// Frees a writer, closing its file, and zeroes it. A writer not finished leaves a file with no end: [finish] first.
// Safe twice, and on a zero or failed value.
close :: (w: *Ogg_Opus_Writer) {
    if !w.allocator.proc return;
    push_allocator(w.allocator);
    if w.file.handle file_close(*w.file);
    array_free(w.bytes);
    array_free(w.page_body);
    array_free(w.page_lacing);
    free(w.path);
    w.* = .{};
}

// ---- Encoding a whole file ---------------------------------------------------------------------------------------

// Settings for [open_ogg_opus_encoder], [write_ogg_opus] and [encode_ogg_opus].
Ogg_Opus_Options :: struct {
    application := Opus_Application.AUDIO;
    encoder: Opus_Encoder_Options;
    frame_ms := 20.0;           // 2.5, 5, 10, 20, 40 or 60; longer frames save a little rate, shorter ones cut delay.
    comments: [] string;        // `KEY=value`, such as "TITLE=Tune" and "ARTIST=Me".
    vendor := OPUS_JAI_VENDOR;
    output_gain_db: float;
    serial: u32;                // 0 for one made from the clock.
}

// Encodes audio straight to an Ogg Opus file or buffer: [open_ogg_opus_encoder] or [make_ogg_opus_encoder], any number
// of [write], then [finish] and [close]. One or two channels use a plain encoder; more use a surround one, in Vorbis
// channel order (mapping family 1) up to 8 channels, and unordered (family 255) above. The file decodes to exactly the
// samples written.
Ogg_Opus_Encoder :: struct {
    writer: Ogg_Opus_Writer;     // `writer.bytes` holds the result, for one made with make_ogg_opus_encoder.
    encoder: Opus_Encoder;       // In use for 1 or 2 channels.
    surround: Opus_Multistream_Encoder; // In use for more.
    sample_rate: int;
    channels: int;
    frame: int;                  // Samples per channel per packet.
    pending: [..] float32;       // Samples not yet making up a whole frame.
    written: int;                // Samples per channel given to `write`.
    allocator: Allocator;
}

// Starts encoding to an Ogg Opus file at `path`. Pair it with [close], which is safe even when this fails. Fails for a
// sample rate not in OPUS_SAMPLE_RATES, so resample first, or for a bad setting.
open_ogg_opus_encoder :: (path: string, sample_rate: int, channels: int, options := Ogg_Opus_Options.{}) -> Ogg_Opus_Encoder, Opus_Error {
    result, error := start_encoder(path, true, sample_rate, channels, options);
    return result, error;
} @Opens

// Starts encoding Ogg Opus into memory: the result is in `e.writer.bytes` once [finish]ed. [close] frees it, so copy it
// first or set `e.writer.bytes = .{}` to keep it.
make_ogg_opus_encoder :: (sample_rate: int, channels: int, options := Ogg_Opus_Options.{}) -> Ogg_Opus_Encoder, Opus_Error {
    result, error := start_encoder("", false, sample_rate, channels, options);
    return result, error;
} @Opens

// Adds interleaved samples, any number of them; they're encoded a frame at a time. Floats are nominally -1 to 1.
write :: (e: *Ogg_Opus_Encoder, pcm: [] float32) -> Opus_Error {
    if !e.channels return .{kind = .NOT_OPEN, message = "opus.write: this Ogg_Opus_Encoder isn't open; get one from open_ogg_opus_encoder"};
    if e.writer.state != .WRITING return writer_state_error(*e.writer, "write");
    if pcm.count % e.channels return bad_arg(tprint("opus.write: % samples don't divide into % channels", pcm.count, e.channels));
    push_allocator(e.allocator);
    array_add(*e.pending, ..pcm);
    e.written += pcm.count / e.channels;
    step := e.frame * e.channels;
    done := 0;
    while e.pending.count - done >= step {
        error := encode_frame(e, array_view(e.pending, done, step));
        if error.kind return error;
        done += step;
    }
    if done {
        memcpy(e.pending.data, e.pending.data + done, (e.pending.count - done) * size_of(float32));
        e.pending.count -= done;
    }
    return .{};
}

// Encodes what's left, padding with silence to push out the encoder's lookahead, writes the last page so that the
// file ends exactly where the audio did, and closes the file. Call [close] afterwards all the same.
finish :: (e: *Ogg_Opus_Encoder) -> Opus_Error {
    if !e.channels return .{kind = .NOT_OPEN, message = "opus.finish: this Ogg_Opus_Encoder isn't open; get one from open_ogg_opus_encoder"};
    if e.writer.state != .WRITING return writer_state_error(*e.writer, "finish");
    push_allocator(e.allocator);
    // Encode until the packets reach past the last real sample, which comes out `pre_skip` late.
    scale := 48000 / e.sample_rate;
    needed := e.written * scale + e.writer.pre_skip;
    while e.writer.granule < needed {
        target := e.frame * e.channels;
        while e.pending.count < target array_add(*e.pending, 0);
        error := encode_frame(e, array_view(e.pending, 0, target));
        if error.kind return error;
        e.pending.count = 0;
    }
    return finish(*e.writer, e.written * scale);
}

// Frees an encoder and its writer, and zeroes it. Safe twice, and on a zero or failed value.
close :: (e: *Ogg_Opus_Encoder) {
    if !e.allocator.proc return;
    push_allocator(e.allocator);
    close(*e.writer);
    close(*e.encoder);
    close(*e.surround);
    array_free(e.pending);
    e.* = .{};
}

// Encodes interleaved audio to an Ogg Opus file in one call.
//
// ```jai,no_run
// #import "Math";
// tone := NewArray(48000 * 2, float32);   // a second of stereo
// for * tone it.* = 0.25 * sin(TAU * 440 * (it_index / 2) / 48000.0);
// error := write_ogg_opus("tone.opus", tone, 48000, channels = 2, .{comments = .["TITLE=A"]});
// assert(!error.kind);
// ```
write_ogg_opus :: (path: string, pcm: [] float32, sample_rate: int, channels: int, options := Ogg_Opus_Options.{}) -> Opus_Error {
    e, error := open_ogg_opus_encoder(path, sample_rate, channels, options);
    defer close(*e);
    if error.kind return error;
    error = write(*e, pcm);
    if error.kind return error;
    return finish(*e);
}

// Encodes interleaved audio to Ogg Opus in memory, from `context.allocator`, which you free.
encode_ogg_opus :: (pcm: [] float32, sample_rate: int, channels: int, options := Ogg_Opus_Options.{}) -> [] u8, Opus_Error {
    e, error := make_ogg_opus_encoder(sample_rate, channels, options);
    defer close(*e);
    if error.kind return .{}, error;
    error = write(*e, pcm);
    if error.kind return .{}, error;
    error = finish(*e);
    if error.kind return .{}, error;
    return array_copy(e.writer.bytes), .{};
}

// ---- Reading -----------------------------------------------------------------------------------------------------

// An Ogg Opus file open for reading, at 48 kHz: [open_ogg_opus] or [open_ogg_opus_memory], then [read] until it gives
// 0 samples, with [seek] anywhere in between; release it with [close]. A chained file, several streams one after the
// other, reads as one.
Ogg_Opus_File :: struct {
    handle: *C.OggOpusFile;
    channels: int;       // Of every sample [read] gives: the first stream's count, or 2 when opened with `stereo`.
    stereo: bool;        // Downmixing everything to stereo, as asked.
    seekable: bool;
    head: Ogg_Opus_Head; // The first stream's header.
}

// Opens an Ogg Opus file. Pair it with [close], which is safe even when this fails. Fails with `.IO` for a file that
// can't be read, `.NOT_OPUS` for one that isn't Ogg Opus, or `.BAD_FILE` for a damaged one. With `stereo`, every
// stream is mixed to two channels, which also reads chained files whose streams have different channel counts.
open_ogg_opus :: (path: string, stereo := false) -> Ogg_Opus_File, Opus_Error {
    code: s32;
    handle := C.op_open_file(temp_c_string(path), *code);
    if !handle {
        error := op_error(code, tprint("opus.open_ogg_opus: %", path));
        if !file_exists(path) error = .{kind = .IO, code = code, message = tprint("opus.open_ogg_opus: % doesn't exist", path)};
        return .{}, error;
    }
    return finish_open(handle, stereo), .{};
} @Opens

// Opens Ogg Opus data in memory. `bytes` is read in place, not copied, so keep it unchanged until [close].
open_ogg_opus_memory :: (bytes: [] u8, stereo := false) -> Ogg_Opus_File, Opus_Error {
    code: s32;
    handle := C.op_open_memory(bytes.data, xx bytes.count, *code);
    if !handle return .{}, op_error(code, "opus.open_ogg_opus_memory");
    return finish_open(handle, stereo), .{};
} @Opens

// Frees a file and its decoder, and zeroes it. Safe twice, and on a zero or failed value.
close :: (f: *Ogg_Opus_File) {
    if f.handle C.op_free(f.handle);
    f.* = .{};
}

// Decodes the next samples into `out`, interleaved, `f.channels` values per moment at 48 kHz, with the header's gain
// applied, and returns how many per channel: at most one packet's worth, and 0 at the end. Pre-skip and the end
// trimming are done. Fails with `.HOLE` where data was missing, after which reading can go on, and with `.BAD_ARG` in
// a chained file whose streams change channel count, unless opened with `stereo`.
read :: (f: *Ogg_Opus_File, out: [] float32) -> samples: int, Opus_Error {
    if !f.handle return 0, .{kind = .NOT_OPEN, message = "opus.read: this Ogg_Opus_File isn't open; get one from open_ogg_opus"};
    if out.count < f.channels return 0, .{kind = .BUFFER_TOO_SMALL, message = tprint("opus.read: % values can't hold one sample of % channels", out.count, f.channels)};
    size := cast(s32) min(out.count, S32_MAX);
    if f.stereo {
        n := C.op_read_float_stereo(f.handle, out.data, size);
        if n < 0 return 0, op_error(n, "opus.read");
        return n, .{};
    }
    link: s32;
    n := C.op_read_float(f.handle, out.data, size, *link);
    if n < 0 return 0, op_error(n, "opus.read");
    if n && C.op_channel_count(f.handle, link) != f.channels
        return 0, bad_arg(tprint("opus.read: stream % of this chained file has % channels, not %; open it with stereo = true", link, C.op_channel_count(f.handle, link), f.channels));
    return n, .{};
}

// Moves to `sample`, counted per channel at 48 kHz from the start of the audio, so that [read] goes on from there.
// opusfile decodes the 80 ms before it as RFC 7845 asks, so the result is what reading from the start would give.
seek :: (f: *Ogg_Opus_File, sample: int) -> Opus_Error {
    if !f.handle return .{kind = .NOT_OPEN, message = "opus.seek: this Ogg_Opus_File isn't open; get one from open_ogg_opus"};
    return op_error(C.op_pcm_seek(f.handle, sample), tprint("opus.seek(%)", sample));
}

// Where [read] is, in samples per channel at 48 kHz. Asserts on a zero value, as do the other getters below.
tell :: (f: Ogg_Opus_File) -> int {
    assert(f.handle != null, "opus.tell: this Ogg_Opus_File isn't open");
    return C.op_pcm_tell(f.handle);
} @UseResult

// How long the audio is, in samples per channel at 48 kHz, all streams together; -1 if the source can't seek.
total_samples :: (f: Ogg_Opus_File) -> int {
    assert(f.handle != null, "opus.total_samples: this Ogg_Opus_File isn't open");
    n := C.op_pcm_total(f.handle, -1);
    return ifx n < 0 then -1 else n;
} @UseResult

// The average bitrate of the whole file in bits per second, or -1 if the source can't seek.
average_bitrate :: (f: Ogg_Opus_File) -> int {
    assert(f.handle != null, "opus.average_bitrate: this Ogg_Opus_File isn't open");
    n := C.op_bitrate(f.handle, -1);
    return ifx n < 0 then -1 else n;
} @UseResult

// The first stream's tags. Borrowed: the strings point into the file's memory until [close]; `comments` is in
// temporary storage.
tags :: (f: Ogg_Opus_File) -> Ogg_Opus_Tags {
    assert(f.handle != null, "opus.tags: this Ogg_Opus_File isn't open");
    raw := C.op_tags(f.handle, 0);
    result: Ogg_Opus_Tags;
    if !raw return result;
    result.vendor = to_string(raw.vendor);
    comments := NewArray(raw.comments, string,, temp);
    for 0..raw.comments - 1 comments[it] = .{count = raw.comment_lengths[it], data = raw.user_comments[it]};
    result.comments = comments;
    return result;
} @UseResult

// The value of the first comment named `name`, case-insensitively, such as `tag(f, "TITLE")`, or "" if none. Borrowed
// until [close].
tag :: (f: Ogg_Opus_File, name: string, index := 0) -> string {
    assert(f.handle != null, "opus.tag: this Ogg_Opus_File isn't open");
    raw := C.op_tags(f.handle, 0);
    if !raw return "";
    value := C.opus_tags_query(raw, temp_c_string(name), xx index);
    return ifx value then to_string(value) else "";
} @UseResult

// Decoded audio: interleaved samples at `sample_rate`. Release it with [free_audio].
Opus_Audio :: struct {
    samples: [] float32;
    channels: int;
    sample_rate := 48000;
    allocator: Allocator;
}

// Frees an [Opus_Audio] under the allocator it was made with, and zeroes it. Safe twice, and on a zero value.
free_audio :: (audio: *Opus_Audio) {
    if !audio.allocator.proc return;
    push_allocator(audio.allocator);
    array_free(audio.samples);
    audio.* = .{};
}

// Decodes a whole Ogg Opus file, at 48 kHz, into samples from `context.allocator`; release them with [free_audio].
read_ogg_opus :: (path: string, stereo := false) -> Opus_Audio, Opus_Error {
    f, error := open_ogg_opus(path, stereo);
    defer close(*f);
    if error.kind return .{}, error;
    result, the_error := read_all(*f);
    return result, the_error;
}

// Decodes Ogg Opus data in memory, as [read_ogg_opus] does.
decode_ogg_opus :: (bytes: [] u8, stereo := false) -> Opus_Audio, Opus_Error {
    f, error := open_ogg_opus_memory(bytes, stereo);
    defer close(*f);
    if error.kind return .{}, error;
    result, the_error := read_all(*f);
    return result, the_error;
}

// The Ogg CRC-32 of `data` (RFC 3533: polynomial 0x04C11DB7, not reflected, starting at 0), which every page carries.
//
// ```jai
// assert(ogg_crc(cast([] u8) "123456789") == 0x89A1897F);
// ```
ogg_crc :: (data: [] u8, crc: u32 = 0) -> u32 {
    c := crc;
    for data c = (c << 8) ^ OGG_CRC_TABLE[((c >> 24) ^ it) & 0xFF];
    return c;
} @UseResult

#scope_file

OGG_CRC_TABLE :: #run -> [256] u32 {
    table: [256] u32;
    for i: 0..255 {
        r := (cast(u32) i) << 24;
        for 1..8 r = ifx r & 0x8000_0000 then (r << 1) ^ 0x04C1_1DB7 else r << 1;
        table[i] = r;
    }
    return table;
};

writer_state_error :: (w: *Ogg_Opus_Writer, procedure: string) -> Opus_Error {
    if w.state == .FINISHED return .{kind = .INVALID_STATE, message = tprint("opus.%: the stream is already finished", procedure)};
    return .{kind = .NOT_OPEN, message = tprint("opus.%: this writer isn't open; get one from open_ogg_opus_writer or make_ogg_opus_writer", procedure)};
}

put_u16 :: (b: *[..] u8, v: int) { array_add(b, cast,no_check(u8) v, cast,no_check(u8) (v >> 8)); }
put_u32 :: (b: *[..] u8, v: int) { for 0..3 array_add(b, cast,no_check(u8) (v >> (8 * it))); }
put_string :: (b: *[..] u8, s: string) { put_u32(b, s.count); array_add(b, ..cast([] u8) s); }

start_writer :: (w: *Ogg_Opus_Writer, head: Ogg_Opus_Head, tags: Ogg_Opus_Tags, serial: u32) -> Opus_Error {
    w.allocator = context.allocator;
    if head.channels < 1 || head.channels > 255 return bad_arg(tprint("opus.open_ogg_opus_writer: % channels; Ogg Opus takes 1 to 255", head.channels));
    if head.pre_skip < 0 || head.pre_skip > 65535 return bad_arg(tprint("opus.open_ogg_opus_writer: a pre-skip of %; it must fit 16 bits", head.pre_skip));
    if head.mapping_family == 0 && head.channels > 2 return bad_arg("opus.open_ogg_opus_writer: mapping family 0 is for 1 or 2 channels");
    if head.mapping_family != 0 && (head.streams < 1 || head.coupled_streams < 0 || head.coupled_streams > head.streams || head.streams + head.coupled_streams > 255)
        return bad_arg(tprint("opus.open_ogg_opus_writer: % streams, % coupled", head.streams, head.coupled_streams));
    gain := round_to_int(head.output_gain_db * 256);
    if gain < -32768 || gain > 32767 return bad_arg(tprint("opus.open_ogg_opus_writer: an output gain of % dB is outside -128 to 128", head.output_gain_db));

    w.serial = ifx serial then serial else cast,no_check(u32) (current_time_monotonic().low ^ (current_time_monotonic().low >> 32));
    w.pre_skip = head.pre_skip;
    w.state = .WRITING;

    // OpusHead, RFC 7845 section 5.1, on a page of its own.
    packet: [..] u8;
    packet.allocator = temp;
    array_add(*packet, ..cast([] u8) "OpusHead");
    array_add(*packet, 1, cast(u8) head.channels);
    put_u16(*packet, head.pre_skip);
    put_u32(*packet, head.input_sample_rate);
    put_u16(*packet, gain);
    array_add(*packet, cast,no_check(u8) head.mapping_family);
    if head.mapping_family != 0 {
        array_add(*packet, cast(u8) head.streams, cast(u8) head.coupled_streams);
        for 0..head.channels - 1 array_add(*packet, head.mapping[it]);
    }
    error := add_packet(w, packet, 0);
    if !error.kind error = flush_page(w, false);
    if error.kind return error;

    // OpusTags, section 5.2, ending a page so that audio starts on a fresh one.
    packet.count = 0;
    array_add(*packet, ..cast([] u8) "OpusTags");
    put_string(*packet, ifx tags.vendor then tags.vendor else OPUS_JAI_VENDOR);
    put_u32(*packet, tags.comments.count);
    for tags.comments put_string(*packet, it);
    error = add_packet(w, packet, 0);
    if !error.kind error = flush_page(w, false);
    w.granule = 0;
    return error;
}

// Laces `packet` onto the page being built, writing pages as they fill up 255 segments.
add_packet :: (w: *Ogg_Opus_Writer, packet: [] u8, granule: s64) -> Opus_Error {
    push_allocator(w.allocator);
    segments := packet.count / 255 + 1;
    if w.page_lacing.count + segments > 255 && w.page_lacing.count {
        error := flush_page(w, false);
        if error.kind return error;
    }
    rest := packet;
    while true {
        room := 255 - w.page_lacing.count;
        if rest.count / 255 + 1 <= room {
            for 1..rest.count / 255 array_add(*w.page_lacing, 255);
            array_add(*w.page_lacing, cast(u8) (rest.count % 255));
            array_add(*w.page_body, ..rest);
            w.page_granule = granule;
            return .{};
        }
        // The packet goes on in the next page.
        for 1..room array_add(*w.page_lacing, 255);
        array_add(*w.page_body, ..array_view(rest, 0, room * 255));
        rest = array_view(rest, room * 255, rest.count - room * 255);
        error := flush_page(w, false);
        if error.kind return error;
        w.continued = true;
    }
    return .{};
}

flush_page :: (w: *Ogg_Opus_Writer, last: bool) -> Opus_Error {
    push_allocator(w.allocator);
    page: [..] u8;
    page.allocator = temp;
    array_add(*page, ..cast([] u8) "OggS");
    flags: u8 = 0;
    if w.continued flags |= 1;
    if w.sequence == 0 flags |= 2;
    if last flags |= 4;
    array_add(*page, 0, flags);
    for 0..7 array_add(*page, cast,no_check(u8) (w.page_granule >> (8 * it)));
    put_u32(*page, w.serial);
    put_u32(*page, w.sequence);
    put_u32(*page, 0); // the CRC, filled in below
    array_add(*page, cast(u8) w.page_lacing.count);
    array_add(*page, ..w.page_lacing);
    array_add(*page, ..w.page_body);
    crc := ogg_crc(page);
    for 0..3 page[22 + it] = cast,no_check(u8) (crc >> (8 * it));

    if w.path {
        if !file_write(*w.file, page.data, page.count) return .{kind = .IO, message = tprint("opus.write_packet: can't write to %", w.path)};
    } else {
        array_add(*w.bytes, ..page);
    }
    w.sequence += 1;
    if w.page_granule >= 0 w.last_page_granule = w.page_granule;
    w.page_granule = -1;
    w.page_lacing.count = 0;
    w.page_body.count = 0;
    w.continued = false;
    return .{};
}

start_encoder :: (path: string, to_file: bool, sample_rate: int, channels: int, options: Ogg_Opus_Options) -> Ogg_Opus_Encoder, Opus_Error {
    e: Ogg_Opus_Encoder;
    e.allocator = context.allocator;
    e.frame = frame_samples(options.frame_ms, sample_rate);
    if !e.frame || options.frame_ms > 60 return .{}, bad_arg(tprint("opus.open_ogg_opus_encoder: % ms frames; use 2.5, 5, 10, 20, 40 or 60", options.frame_ms));
    head: Ogg_Opus_Head;
    head.channels = channels;
    head.input_sample_rate = sample_rate;
    head.output_gain_db = options.output_gain_db;
    error: Opus_Error;
    lookahead_samples: int;
    if channels <= 2 {
        e.encoder, error = open_opus_encoder(sample_rate, channels, options.application, options.encoder);
        if error.kind return .{}, error;
        lookahead_samples = lookahead(e.encoder);
    } else {
        family := ifx channels <= 8 then 1 else 255;
        e.surround, error = open_surround_encoder(sample_rate, channels, family, options.application, options.encoder);
        if error.kind return .{}, error;
        lookahead_samples = lookahead(e.surround);
        head.mapping_family = family;
        head.streams = e.surround.streams;
        head.coupled_streams = e.surround.coupled_streams;
        head.mapping = e.surround.mapping;
    }
    e.sample_rate = sample_rate;
    e.channels = channels;
    head.pre_skip = lookahead_samples * (48000 / sample_rate);
    tags := Ogg_Opus_Tags.{vendor = options.vendor, comments = options.comments};
    if to_file e.writer, error = open_ogg_opus_writer(path, head, tags, options.serial);
    else       e.writer, error = make_ogg_opus_writer(head, tags, options.serial);
    if error.kind { close(*e); return .{}, error; }
    return e, .{};
}

encode_frame :: (e: *Ogg_Opus_Encoder, pcm: [] float32) -> Opus_Error {
    buffer: [MAX_PACKET * 8] u8 = ---;
    n: int;
    error: Opus_Error;
    if e.encoder.handle {
        n, error = encode(*e.encoder, pcm, buffer);
    } else {
        big := NewArray(MAX_PACKET * e.surround.streams, u8, false,, temp);
        n, error = encode(*e.surround, pcm, big);
        if !error.kind return write_packet(*e.writer, array_view(big, 0, n), e.frame * (48000 / e.sample_rate));
    }
    if error.kind return error;
    return write_packet(*e.writer, array_view(buffer, 0, n), e.frame * (48000 / e.sample_rate));
}

finish_open :: (handle: *C.OggOpusFile, stereo: bool) -> Ogg_Opus_File {
    f: Ogg_Opus_File;
    f.handle = handle;
    f.stereo = stereo;
    f.seekable = C.op_seekable(handle) != 0;
    raw := C.op_head(handle, 0);
    f.head.channels = raw.channel_count;
    f.head.pre_skip = raw.pre_skip;
    f.head.input_sample_rate = raw.input_sample_rate;
    f.head.output_gain_db = raw.output_gain / 256.0;
    f.head.mapping_family = raw.mapping_family;
    f.head.streams = raw.stream_count;
    f.head.coupled_streams = raw.coupled_count;
    f.head.mapping = raw.mapping;
    f.channels = ifx stereo then 2 else raw.channel_count;
    return f;
}

read_all :: (f: *Ogg_Opus_File) -> Opus_Audio, Opus_Error {
    samples: [..] float32;
    chunk: [5760 * 2] float32;
    buffer := NewArray(5760 * f.channels, float32, false,, temp);
    while true {
        n, error := read(f, buffer);
        if error.kind == .HOLE continue;
        if error.kind { array_free(samples); return .{}, error; }
        if n == 0 break;
        array_add(*samples, ..array_view(buffer, 0, n * f.channels));
    }
    return .{samples = samples, channels = f.channels, allocator = context.allocator}, .{};
}

op_error :: (code: s32, doing: string) -> Opus_Error {
    if code >= 0 return .{};
    kind: Opus_Error_Kind;
    what: string;
    if code == {
        case C.OP_HOLE;          kind = .HOLE;          what = "data is missing here";
        case C.OP_EREAD;         kind = .IO;            what = "reading failed";
        case C.OP_EFAULT;        kind = .INTERNAL;      what = "out of memory or an internal failure";
        case C.OP_EIMPL;         kind = .UNIMPLEMENTED; what = "uses a feature not supported";
        case C.OP_EINVAL;        kind = .BAD_ARG;       what = "an invalid argument or state";
        case C.OP_ENOTFORMAT;    kind = .NOT_OPUS;      what = "not Ogg Opus";
        case C.OP_EBADHEADER;    kind = .BAD_FILE;      what = "a damaged Opus header";
        case C.OP_EVERSION;      kind = .BAD_FILE;      what = "an unsupported Ogg Opus version";
        case C.OP_ENOTAUDIO;     kind = .NOT_OPUS;      what = "not audio";
        case C.OP_EBADPACKET;    kind = .INVALID_PACKET; what = "a damaged packet";
        case C.OP_EBADLINK;      kind = .BAD_FILE;      what = "a damaged or missing stream link";
        case C.OP_ENOSEEK;       kind = .NOT_SEEKABLE;  what = "the source can't seek";
        case C.OP_EBADTIMESTAMP; kind = .BAD_FILE;      what = "a bad timestamp";
        case;                    kind = .INTERNAL;      what = "failed";
    }
    return .{kind = kind, code = code, message = tprint("%: %", doing, what)};
}
