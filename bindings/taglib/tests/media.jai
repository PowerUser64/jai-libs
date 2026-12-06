// Audio files for the tests, built here byte by byte from the format specifications, and readers that check what TagLib
// wrote against the same specifications. Nothing here calls TagLib, nothing is downloaded and no media is committed.
// All files in this folder see it.
//
//   MPEG audio   ISO/IEC 11172-3 frame headers, with a Xing header giving the frame count
//   ID3v2.4      id3v2.4.0-structure.txt and id3v2.4.0-frames.txt, from id3.org
//   WAV          Microsoft's RIFF and WAVE format notes, with a LIST/INFO chunk
//   FLAC         RFC 9639: STREAMINFO, VORBIS_COMMENT, PICTURE and one verbatim frame with its CRC-8 and CRC-16
#import "Basic";
#import "String";
#import "File";
#import "File_Utilities";
#import "Extensions/Testing";
#import "taglib";
#import "testkit"; // test_dir

// ---- Bytes --------------------------------------------------------------------------------------------------------

put_u8 :: (b: *[..] u8, value: int) { array_add(b, cast,no_check(u8) value); }
put_be16 :: (b: *[..] u8, value: int) { put_u8(b, value >> 8); put_u8(b, value); }
put_be24 :: (b: *[..] u8, value: int) { put_u8(b, value >> 16); put_u8(b, value >> 8); put_u8(b, value); }
put_be32 :: (b: *[..] u8, value: int) { put_u8(b, value >> 24); put_u8(b, value >> 16); put_u8(b, value >> 8); put_u8(b, value); }
put_le16 :: (b: *[..] u8, value: int) { put_u8(b, value); put_u8(b, value >> 8); }
put_le32 :: (b: *[..] u8, value: int) { put_u8(b, value); put_u8(b, value >> 8); put_u8(b, value >> 16); put_u8(b, value >> 24); }
put_text :: (b: *[..] u8, text: string) { array_add(b, ..cast([] u8) text); }
put_bytes :: (b: *[..] u8, data: [] u8) { array_add(b, ..data); }
put_zeros :: (b: *[..] u8, count: int) { for 1..count array_add(b, 0); }

get_be16 :: (b: [] u8, at: int) -> int { return ((cast(int) b[at]) << 8) | b[at + 1]; }
get_be24 :: (b: [] u8, at: int) -> int { return ((cast(int) b[at]) << 16) | ((cast(int) b[at + 1]) << 8) | b[at + 2]; }
get_be32 :: (b: [] u8, at: int) -> int { return ((cast(int) b[at]) << 24) | ((cast(int) b[at + 1]) << 16) | ((cast(int) b[at + 2]) << 8) | b[at + 3]; }
get_le16 :: (b: [] u8, at: int) -> int { return cast(int) b[at] | ((cast(int) b[at + 1]) << 8); }
get_le32 :: (b: [] u8, at: int) -> int { return cast(int) b[at] | ((cast(int) b[at + 1]) << 8) | ((cast(int) b[at + 2]) << 16) | ((cast(int) b[at + 3]) << 24); }

view :: (b: [] u8, at: int, count: int) -> [] u8 { return .{count, b.data + at}; }
text_at :: (b: [] u8, at: int, count: int) -> string { return .{count, b.data + at}; }

// Where `needle` starts in `hay` from `from` on, or -1.
find_bytes :: (hay: [] u8, needle: string, from := 0) -> int {
    for i: from..hay.count - needle.count {
        if memcmp(hay.data + i, needle.data, needle.count) == 0 return i;
    }
    return -1;
}

// A stand-in for an image: PNG's signature and IHDR chunk, then bytes that go through every value.
fake_png :: (size := 300) -> [] u8 {
    b: [..] u8;
    put_bytes(*b, u8.[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    while b.count < size put_u8(*b, b.count * 7);
    return b;
}

// ---- UTF-16, written and read here so that TagLib's own conversion is what's tested -------------------------------

utf16le :: (text: string) -> [] u8 {
    b: [..] u8;
    i := 0;
    while i < text.count {
        c := cast(int) text[i];
        code: int;
        n: int;
        if c < 0x80 { code = c; n = 1; }
        else if c < 0xE0 { code = c & 0x1F; n = 2; }
        else if c < 0xF0 { code = c & 0x0F; n = 3; }
        else { code = c & 0x07; n = 4; }
        for 1..n - 1 code = (code << 6) | (text[i + it] & 0x3F);
        i += n;
        if code >= 0x10000 {
            code -= 0x10000;
            put_le16(*b, 0xD800 | (code >> 10));
            put_le16(*b, 0xDC00 | (code & 0x3FF));
        } else {
            put_le16(*b, code);
        }
    }
    return b;
}

utf16_to_utf8 :: (data: [] u8, big_endian: bool) -> string {
    out: String_Builder;
    i := 0;
    while i + 1 < data.count {
        unit := ifx big_endian then get_be16(data, i) else get_le16(data, i);
        i += 2;
        code := unit;
        if unit >= 0xD800 && unit < 0xDC00 && i + 1 < data.count {
            low := ifx big_endian then get_be16(data, i) else get_le16(data, i);
            i += 2;
            code = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00);
        }
        append_code_point(*out, code);
    }
    return builder_to_string(*out);
}

latin1_to_utf8 :: (data: [] u8) -> string {
    out: String_Builder;
    for data append_code_point(*out, it);
    return builder_to_string(*out);
}

append_code_point :: (out: *String_Builder, code: int) {
    if code < 0x80 {
        append(out, cast(u8) code);
    } else if code < 0x800 {
        append(out, cast(u8) (0xC0 | (code >> 6)));
        append(out, cast(u8) (0x80 | (code & 0x3F)));
    } else if code < 0x10000 {
        append(out, cast(u8) (0xE0 | (code >> 12)));
        append(out, cast(u8) (0x80 | ((code >> 6) & 0x3F)));
        append(out, cast(u8) (0x80 | (code & 0x3F)));
    } else {
        append(out, cast(u8) (0xF0 | (code >> 18)));
        append(out, cast(u8) (0x80 | ((code >> 12) & 0x3F)));
        append(out, cast(u8) (0x80 | ((code >> 6) & 0x3F)));
        append(out, cast(u8) (0x80 | (code & 0x3F)));
    }
}

// ---- MPEG audio ---------------------------------------------------------------------------------------------------

// MPEG-1 Layer III at 128 kbit/s and 44100 Hz, mono, no CRC, no padding: 144 * 128000 / 44100 bytes per frame, rounded
// down, and 1152 samples in each.
MP3_HEADER :: u8.[0xFF, 0xFB, 0x90, 0xC0];
MP3_FRAME_BYTES :: 417;
MP3_FRAMES :: 32;
MP3_LENGTH_MS :: 836; // 32 * 1152 / 44100 s = 835.9 ms, rounded

// A Xing frame saying MP3_FRAMES frames follow, then that many frames of silence: side information of zero bits,
// which every decoder reads as silence.
mp3_audio :: () -> [] u8 {
    b: [..] u8;
    put_bytes(*b, MP3_HEADER);
    put_zeros(*b, 17); // Side information, for MPEG-1 mono
    put_text(*b, "Xing");
    put_be32(*b, 0x3); // Frame and byte counts present
    put_be32(*b, MP3_FRAMES);
    put_be32(*b, (MP3_FRAMES + 1) * MP3_FRAME_BYTES);
    put_zeros(*b, MP3_FRAME_BYTES - b.count);
    for 1..MP3_FRAMES {
        put_bytes(*b, MP3_HEADER);
        put_zeros(*b, MP3_FRAME_BYTES - 4);
    }
    return b;
}

// ---- ID3v2.4 ------------------------------------------------------------------------------------------------------

put_syncsafe :: (b: *[..] u8, value: int) {
    put_u8(b, (value >> 21) & 0x7F);
    put_u8(b, (value >> 14) & 0x7F);
    put_u8(b, (value >> 7) & 0x7F);
    put_u8(b, value & 0x7F);
}

// A frame: ID, syncsafe size, no flags, body.
id3_frame :: (b: *[..] u8, id: string, body: [] u8) {
    put_text(b, id);
    put_syncsafe(b, body.count);
    put_be16(b, 0);
    put_bytes(b, body);
}

// A text frame in UTF-8 (encoding 3), its values separated by a zero byte as ID3v2.4 allows.
id3_text_utf8 :: (b: *[..] u8, id: string, values: ..string) {
    body: [..] u8;
    put_u8(*body, 3);
    for values {
        if it_index put_u8(*body, 0);
        put_text(*body, it);
    }
    id3_frame(b, id, body);
}

// A text frame in UTF-16 with a byte order mark (encoding 1), little-endian.
id3_text_utf16 :: (b: *[..] u8, id: string, value: string) {
    body: [..] u8;
    put_u8(*body, 1);
    put_bytes(*body, u8.[0xFF, 0xFE]);
    put_bytes(*body, utf16le(value));
    id3_frame(b, id, body);
}

// A whole tag: header, frames, then `padding` zero bytes, its size syncsafe and excluding the header.
id3_tag :: (frames: [] u8, padding := 64) -> [] u8 {
    b: [..] u8;
    put_text(*b, "ID3");
    put_u8(*b, 4);
    put_u8(*b, 0);
    put_u8(*b, 0);
    put_syncsafe(*b, frames.count + padding);
    put_bytes(*b, frames);
    put_zeros(*b, padding);
    return b;
}

Id3_Frame :: struct {
    id: string;
    flags: int;
    body: [] u8;
}

// Reads an ID3v2.4 tag at the start of `b` as the specification describes it, checking as it goes. Returns its frames
// and where the tag ends, which is where the audio must start.
read_id3v24 :: (t: *Test, b: [] u8) -> [..] Id3_Frame, end: int, ok: bool {
    frames: [..] Id3_Frame;
    if !expect(b.count >= 10 && text_at(b, 0, 3) == "ID3", "no ID3v2 header") return frames, 0, false;
    expect_equal(b[3], 4, "ID3v2 major version");
    expect_equal(b[4], 0, "ID3v2 revision");
    expect_equal(b[5] & 0x0F, 0, "undefined header flags");
    for 6..9 if !expect(b[it] < 0x80, "tag size isn't syncsafe") return frames, 0, false;
    size := ((cast(int) b[6]) << 21) | ((cast(int) b[7]) << 14) | ((cast(int) b[8]) << 7) | b[9];
    end := 10 + size;
    if !expect(end <= b.count, "tag size runs past the file") return frames, 0, false;
    at := 10;
    while at + 10 <= end && b[at] != 0 {
        id := text_at(b, at, 4);
        for 0..3 {
            c := id[it];
            if !expect((c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9"), tprint("bad frame ID %", id)) return frames, 0, false;
        }
        for at + 4..at + 7 if !expect(b[it] < 0x80, tprint("% frame size isn't syncsafe", id)) return frames, 0, false;
        frame_size := ((cast(int) b[at + 4]) << 21) | ((cast(int) b[at + 5]) << 14) | ((cast(int) b[at + 6]) << 7) | b[at + 7];
        if !expect(at + 10 + frame_size <= end, tprint("% frame runs past the tag", id)) return frames, 0, false;
        array_add(*frames, .{id, get_be16(b, at + 8), view(b, at + 10, frame_size)});
        at += 10 + frame_size;
    }
    for at..end - 1 if !expect(b[it] == 0, "padding isn't zeros") return frames, 0, false;
    return frames, end, true;
}

find_frame :: (frames: [] Id3_Frame, id: string, nth := 0) -> *Id3_Frame {
    seen := 0;
    for * frames if it.id == id {
        if seen == nth return it;
        seen += 1;
    }
    return null;
}

// Splits text at a terminator of `width` zero bytes, aligned for UTF-16.
split_terminated :: (data: [] u8, width: int) -> before: [] u8, after: [] u8, found: bool {
    i := 0;
    while i + width <= data.count {
        zero := true;
        for 0..width - 1 if data[i + it] != 0 zero = false;
        if zero return view(data, 0, i), view(data, i + width, data.count - i - width), true;
        i += width;
    }
    return data, .{}, false;
}

// Decodes text in one of ID3v2.4's four encodings to UTF-8.
decode_id3_text :: (encoding: int, data: [] u8) -> string {
    if encoding == 0 return latin1_to_utf8(data);
    if encoding == 3 return copy_string(cast(string) data);
    if encoding == 2 return utf16_to_utf8(data, true);
    if data.count >= 2 && data[0] == 0xFF && data[1] == 0xFE return utf16_to_utf8(view(data, 2, data.count - 2), false);
    if data.count >= 2 && data[0] == 0xFE && data[1] == 0xFF return utf16_to_utf8(view(data, 2, data.count - 2), true);
    return "<UTF-16 without a byte order mark>";
}

// The values of a text frame, as the specification says to read them.
text_frame_values :: (frame: Id3_Frame) -> encoding: int, values: [..] string {
    values: [..] string;
    if !frame.body.count return -1, values;
    encoding := cast(int) frame.body[0];
    width := ifx encoding == 1 || encoding == 2 then 2 else 1;
    rest := view(frame.body, 1, frame.body.count - 1);
    while rest.count {
        part, after, found := split_terminated(rest, width);
        array_add(*values, decode_id3_text(encoding, part));
        if !found break;
        rest = after;
    }
    return encoding, values;
}

// ---- WAV ----------------------------------------------------------------------------------------------------------

WAV_RATE :: 22050;
WAV_CHANNELS :: 2;
WAV_BITS :: 16;
WAV_FRAMES :: 11025; // Half a second

// PCM silence in a RIFF WAVE file, with a LIST/INFO chunk after the audio when `info` has pairs of ID and text. Each
// text is stored with its terminating zero, and every chunk padded to an even size.
wav_file :: (info: [] string = .[]) -> [] u8 {
    body: [..] u8;
    put_text(*body, "WAVE");
    put_text(*body, "fmt ");
    put_le32(*body, 16);
    put_le16(*body, 1);
    put_le16(*body, WAV_CHANNELS);
    put_le32(*body, WAV_RATE);
    put_le32(*body, WAV_RATE * WAV_CHANNELS * WAV_BITS / 8);
    put_le16(*body, WAV_CHANNELS * WAV_BITS / 8);
    put_le16(*body, WAV_BITS);
    put_text(*body, "data");
    data_bytes := WAV_FRAMES * WAV_CHANNELS * WAV_BITS / 8;
    put_le32(*body, data_bytes);
    put_zeros(*body, data_bytes);
    if info.count {
        list: [..] u8;
        put_text(*list, "INFO");
        for i: 0..info.count / 2 - 1 {
            put_text(*list, info[i * 2]);
            text := info[i * 2 + 1];
            put_le32(*list, text.count + 1);
            put_text(*list, text);
            put_u8(*list, 0);
            if list.count & 1 put_u8(*list, 0);
        }
        put_text(*body, "LIST");
        put_le32(*body, list.count);
        put_bytes(*body, list);
    }
    b: [..] u8;
    put_text(*b, "RIFF");
    put_le32(*b, body.count);
    put_bytes(*b, body);
    return b;
}

Riff_Chunk :: struct {
    id: string;
    data: [] u8;
}

// The chunks of a RIFF WAVE file, checking sizes and padding as the format requires.
read_riff :: (t: *Test, b: [] u8) -> [..] Riff_Chunk, ok: bool {
    chunks: [..] Riff_Chunk;
    if !expect(b.count >= 12 && text_at(b, 0, 4) == "RIFF" && text_at(b, 8, 4) == "WAVE", "not RIFF WAVE") return chunks, false;
    if !expect_equal(get_le32(b, 4), b.count - 8, "RIFF size") return chunks, false;
    at := 12;
    while at + 8 <= b.count {
        size := get_le32(b, at + 4);
        if !expect(at + 8 + size <= b.count, "chunk runs past the file") return chunks, false;
        array_add(*chunks, .{text_at(b, at, 4), view(b, at + 8, size)});
        at += 8 + size + (size & 1);
    }
    expect_equal(at, b.count, "chunks end with the file");
    return chunks, true;
}

// The fields of a LIST/INFO chunk's data: ID, then text without its terminating zero. Each must have one.
read_info :: (t: *Test, list: [] u8) -> [..] Riff_Chunk {
    fields: [..] Riff_Chunk;
    if !expect(list.count >= 4 && text_at(list, 0, 4) == "INFO", "LIST isn't INFO") return fields;
    at := 4;
    while at + 8 <= list.count {
        id := text_at(list, at, 4);
        size := get_le32(list, at + 4);
        if !expect(size >= 1 && at + 8 + size <= list.count, tprint("% size", id)) return fields;
        expect_equal(list[at + 8 + size - 1], 0, tprint("% ends with a zero byte", id));
        array_add(*fields, .{id, view(list, at + 8, size - 1)});
        at += 8 + size + (size & 1);
    }
    return fields;
}

// ---- FLAC ---------------------------------------------------------------------------------------------------------

FLAC_RATE :: 48000;
FLAC_CHANNELS :: 2;
FLAC_BITS :: 16;
FLAC_SAMPLES :: 4800; // One frame of a tenth of a second

crc8 :: (data: [] u8) -> u8 {
    crc: u8 = 0;
    for data {
        crc ^= it;
        for 1..8 crc = ifx crc & 0x80 then cast,no_check(u8) ((crc << 1) ^ 0x07) else cast,no_check(u8) (crc << 1);
    }
    return crc;
}

crc16 :: (data: [] u8) -> int {
    crc := 0;
    for data {
        crc ^= (cast(int) it) << 8;
        for 1..8 {
            crc <<= 1;
            if crc & 0x10000 crc ^= 0x8005;
        }
        crc &= 0xFFFF;
    }
    return crc;
}

// One frame of silence: a fixed-blocksize header with the block size given at its end, two VERBATIM subframes and
// the CRCs. Verbatim subframes need no residual coding, so the samples are simply written out.
flac_frame :: () -> [] u8 {
    b: [..] u8;
    put_be16(*b, 0xFFF8); // Sync, fixed block size
    put_u8(*b, 0x7A); // Block size: 16 bits at the end of the header; sample rate 48 kHz
    put_u8(*b, 0x18); // Left and right, independent; 16 bits a sample
    put_u8(*b, 0); // Frame number 0, coded as UTF-8
    put_be16(*b, FLAC_SAMPLES - 1);
    put_u8(*b, crc8(b));
    for 1..FLAC_CHANNELS {
        put_u8(*b, 0x02); // VERBATIM, no wasted bits
        put_zeros(*b, FLAC_SAMPLES * FLAC_BITS / 8);
    }
    put_be16(*b, crc16(b));
    return b;
}

// fLaC, STREAMINFO, a VORBIS_COMMENT block holding `comments`, such as "TITLE=x", then one frame.
flac_file :: (comments: [] string, vendor := "jai-libs test") -> [] u8 {
    frame := flac_frame();
    defer array_free(frame);

    b: [..] u8;
    put_text(*b, "fLaC");
    put_u8(*b, 0); // STREAMINFO, not last
    put_be24(*b, 34);
    put_be16(*b, FLAC_SAMPLES); // Minimum block size
    put_be16(*b, FLAC_SAMPLES); // Maximum block size
    put_be24(*b, frame.count); // Minimum frame size
    put_be24(*b, frame.count); // Maximum frame size
    // 20 bits of sample rate, 3 of channels - 1, 5 of bits per sample - 1, 36 of total samples.
    packed := (FLAC_RATE << 44) | ((FLAC_CHANNELS - 1) << 41) | ((FLAC_BITS - 1) << 36) | FLAC_SAMPLES;
    for i: 0..7 put_u8(*b, packed >> ((7 - i) * 8));
    put_zeros(*b, 16); // MD5 of the audio: unknown

    block: [..] u8;
    defer array_free(block);
    put_le32(*block, vendor.count);
    put_text(*block, vendor);
    put_le32(*block, comments.count);
    for comments {
        put_le32(*block, it.count);
        put_text(*block, it);
    }
    put_u8(*b, 0x80 | 4); // VORBIS_COMMENT, last
    put_be24(*b, block.count);
    put_bytes(*b, block);
    put_bytes(*b, frame);
    return b;
}

Flac_Block :: struct {
    type: int;
    data: [] u8;
}

// The metadata blocks, and where the audio starts.
read_flac :: (t: *Test, b: [] u8) -> [..] Flac_Block, audio_start: int, ok: bool {
    blocks: [..] Flac_Block;
    if !expect(b.count > 8 && text_at(b, 0, 4) == "fLaC", "no fLaC marker") return blocks, 0, false;
    at := 4;
    while true {
        if !expect(at + 4 <= b.count, "metadata runs past the file") return blocks, 0, false;
        header := b[at];
        size := get_be24(b, at + 1);
        if !expect(at + 4 + size <= b.count, "block runs past the file") return blocks, 0, false;
        array_add(*blocks, .{header & 0x7F, view(b, at + 4, size)});
        at += 4 + size;
        if header & 0x80 break;
    }
    expect_equal(blocks[0].type, 0, "STREAMINFO comes first");
    expect_equal(blocks[0].data.count, 34, "STREAMINFO size");
    return blocks, at, true;
}

// A VORBIS_COMMENT block's vendor and comments.
read_vorbis_comment :: (t: *Test, data: [] u8) -> vendor: string, comments: [..] string {
    comments: [..] string;
    if !expect(data.count >= 8, "comment block too short") return "", comments;
    vendor_size := get_le32(data, 0);
    vendor := text_at(data, 4, vendor_size);
    at := 4 + vendor_size;
    count := get_le32(data, at);
    at += 4;
    for 1..count {
        if !expect(at + 4 <= data.count, "comment list runs past the block") break;
        size := get_le32(data, at);
        if !expect(at + 4 + size <= data.count, "comment runs past the block") break;
        array_add(*comments, text_at(data, at + 4, size));
        at += 4 + size;
    }
    return vendor, comments;
}

// ---- Files on disk ------------------------------------------------------------------------------------------------

write_bytes :: (path: string, data: [] u8) -> bool {
    return write_entire_file(path, data.data, data.count);
}

read_bytes :: (path: string) -> [] u8, bool {
    text, ok := read_entire_file(path);
    return cast([] u8) text, ok;
}

expect_kind :: (error: Taglib_Error, kind: Taglib_Error_Kind, loc := #caller_location) -> bool {
    return expect(error.kind == kind, tprint("expected %, got %", kind, error_text(error)), loc);
}

expect_ok :: (error: Taglib_Error, loc := #caller_location) -> bool {
    return expect(error.kind == .NONE, error_text(error), loc);
}
