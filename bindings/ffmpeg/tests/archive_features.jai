// What zlib, the hls muxer and dav1d added to the archive. Each is checked against something other than FFmpeg: PNG files are
// read and made here with the standard library's own DEFLATE, playlists are read by hand and, where it's installed, by
// ffprobe, and AV1 frames against hashes from libaom and libdav1d outside this build: see data/README.md.

Deflate :: #import "Extensions/Deflate";
Md5 :: #import "md5";
#import "Process";
#import "Sort";

// ---- What was built ------------------------------------------------------------------------------------------------------

has_option :: (configuration: string, option: string) -> bool {
    return contains(tprint(" % ", configuration), tprint(" % ", option));
}

the_build_is_lgpl_with_only_what_was_asked_for :: (t: *Test) {
    configuration := ffmpeg_configuration();
    expect(has_option(configuration, "--enable-zlib"), configuration);
    expect(has_option(configuration, "--enable-libdav1d"), configuration);
    expect(has_option(configuration, "--enable-muxer=hls"), configuration);
    expect(has_option(configuration, "--disable-network"), configuration);
    for string.["--enable-gpl", "--enable-nonfree", "--enable-version3", "--enable-network", "--enable-demuxer=hls", "--enable-muxer=dash", "--enable-filter=drawtext", "--enable-filter=tonemap", "--enable-hwaccels"] {
        expect(!has_option(configuration, it), it);
    }
    expect_equal(ffmpeg_license(), "LGPL version 2.1 or later");
    // AV1 is dav1d's, by name; FFmpeg's own av1 decoder only drives hardware, and isn't built. The README says so.
    expect(ffmpeg_has_decoder("libdav1d"), "no libdav1d decoder");
    expect(!ffmpeg_has_decoder("av1"), "an av1 decoder that isn't dav1d");
} @test

// HLS is file paths only: this list is what stops the muxer reaching anything else.
only_local_protocols_are_built :: (t: *Test) {
    for output: s32.[0, 1] {
        push_allocator(temp);
        names: [..] string;
        names.allocator = temp;
        opaque: *void;
        while true {
            name := C.avio_enum_protocols(*opaque, output);
            if !name break;
            array_add(*names, to_string(name));
        }
        quick_sort(names, compare);
        expect_equal(join(..names, ","), ifx output then "file,pipe" else "data,file,pipe");
    }
} @test

// ---- PNG ---------------------------------------------------------------------------------------------------------------

PNG_WIDTH :: 40;
PNG_HEIGHT :: 24;
PNG_SIGNATURE :: u8.[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

// The defined value of channel `c` at (x, y).
png_value :: (x: int, y: int, c: int) -> u8 {
    if c == 0 return cast,no_check(u8) (x * 6);
    if c == 1 return cast,no_check(u8) (y * 10);
    if c == 2 return cast,no_check(u8) ((x / 8) * 50);
    return cast,no_check(u8) (255 - x - y);
}

be32 :: (bytes: *u8) -> int {
    return ((cast(int) bytes[0]) << 24) | ((cast(int) bytes[1]) << 16) | ((cast(int) bytes[2]) << 8) | bytes[3];
}

Read_Png :: struct {
    width: int;
    height: int;
    depth: int;
    color_type: int;
    pixels: [] u8;  // rows with no filter bytes
    compressed: int;
    has_phys: bool; // pHYs: pixels per unit across and down, and whether the unit is the metre
    phys_x: int;
    phys_y: int;
    phys_unit: int;
}

paeth :: (a: int, b: int, c: int) -> int {
    p := a + b - c;
    pa, pb, pc := abs(p - a), abs(p - b), abs(p - c);
    if pa <= pb && pa <= pc return a;
    if pb <= pc return b;
    return c;
}

// Reads an 8-bit PNG with no help from FFmpeg, following the PNG specification: chunks, their CRCs, IDAT through the standard
// library's inflate, then the five row filters.
read_png_by_hand :: (bytes: string, channels: int) -> Read_Png, bool {
    png: Read_Png;
    if !expect(bytes.count > 8 && memcmp(bytes.data, PNG_SIGNATURE.data, 8) == 0, "no PNG signature") return png, false;
    idat: [..] u8;
    idat.allocator = temp;
    position := 8;
    ended := false;
    while position + 12 <= bytes.count {
        size := be32(bytes.data + position);
        kind := string.{4, bytes.data + position + 4};
        checked: [] u8;
        checked.data = bytes.data + position + 4;
        checked.count = size + 4;
        if !expect(position + 12 + size <= bytes.count, "chunk runs off the end") return png, false;
        if !expect_equal(cast(int) Deflate.crc32(checked), be32(bytes.data + position + 8 + size), tprint("% CRC", kind)) return png, false;
        data := bytes.data + position + 8;
        if kind == "IHDR" {
            png.width, png.height = be32(data), be32(data + 4);
            png.depth, png.color_type = data[8], data[9];
        } else if kind == "pHYs" {
            if !expect_equal(size, 9, "pHYs size") return png, false;
            png.has_phys = true;
            png.phys_x, png.phys_y, png.phys_unit = be32(data), be32(data + 4), data[8];
        } else if kind == "IDAT" {
            for 0..size - 1 array_add(*idat, data[it]);
        } else if kind == "IEND" {
            ended = true;
        }
        position += 12 + size;
    }
    if !expect(ended, "no IEND") return png, false;
    png.compressed = idat.count;
    raw, ok, inflate_error := Deflate.inflate(idat,, temp);
    if !expect(ok, inflate_error) return png, false;
    row_bytes := png.width * channels;
    if !expect_equal(raw.count, (row_bytes + 1) * png.height) return png, false;
    png.pixels = NewArray(row_bytes * png.height, u8,, temp);
    for y: 0..png.height - 1 {
        filter := raw[y * (row_bytes + 1)];
        source := raw.data + y * (row_bytes + 1) + 1;
        out := png.pixels.data + y * row_bytes;
        for x: 0..row_bytes - 1 {
            a := ifx x >= channels then cast(int) out[x - channels] else 0;
            b := ifx y > 0 then cast(int) out[x - row_bytes] else 0;
            c := ifx y > 0 && x >= channels then cast(int) out[x - row_bytes - channels] else 0;
            predicted := 0;
            if filter == {
                case 1; predicted = a;
                case 2; predicted = b;
                case 3; predicted = (a + b) / 2;
                case 4; predicted = paeth(a, b, c);
            }
            out[x] = cast,no_check(u8) (source[x] + predicted);
        }
    }
    return png, true;
}

write_png_with_ffmpeg :: (name: string, format: Ffmpeg_Pixel_Format, channels: int) -> string, bool {
    path := temp_path(name);
    writer, err := create_media(path, options = "update=1");
    if !expect(err.code == 0, err.message) return "", false;
    defer close(*writer);
    stream, stream_error := add_video_stream(*writer, .{ width = PNG_WIDTH, height = PNG_HEIGHT, pixel_format = format });
    if !expect(stream_error.code == 0, stream_error.message) return "", false;
    err = begin_writing(*writer);
    if !expect(err.code == 0, err.message) return "", false;
    frame, frame_error := alloc_video_frame(PNG_WIDTH, PNG_HEIGHT, format);
    if !expect(frame_error.code == 0, frame_error.message) return "", false;
    defer close(*frame);
    plane := video_plane(frame, 0);
    for y: 0..PNG_HEIGHT - 1 for x: 0..PNG_WIDTH - 1 for c: 0..channels - 1 plane_row(plane, y)[x * channels + c] = png_value(x, y, c);
    frame.pts = 0;
    err = write_frame(*writer, stream, frame);
    if !expect(err.code == 0, err.message) return "", false;
    err = finish_writing(*writer);
    if !expect(err.code == 0, err.message) return "", false;
    return path, true;
}

wrong_png_values :: (pixels: *u8, stride: int, channels: int) -> int {
    wrong := 0;
    for y: 0..PNG_HEIGHT - 1 for x: 0..PNG_WIDTH - 1 for c: 0..channels - 1 if pixels[y * stride + x * channels + c] != png_value(x, y, c) wrong += 1;
    return wrong;
}

// With no codec, the path picks PNG: this used to fail for want of the encoder.
png_written_here_holds_the_exact_pixels :: (t: *Test) {
    Expected :: struct { format: Ffmpeg_Pixel_Format; channels: int; color_type: int; name: string; }
    for expected: Expected.[
        .{ .RGB24, 3, 2, "thumb_rgb.png" },
        .{ .RGBA, 4, 6, "thumb_rgba.png" },
    ] {
        path, ok := write_png_with_ffmpeg(expected.name, expected.format, expected.channels);
        if !ok continue;
        defer file_delete(path);
        bytes := read_entire_file(path,, temp);
        png, read_ok := read_png_by_hand(bytes, expected.channels);
        if !read_ok continue;
        expect_equal(png.width, PNG_WIDTH);
        expect_equal(png.height, PNG_HEIGHT);
        expect_equal(png.depth, 8);
        expect_equal(png.color_type, expected.color_type);
        expect_equal(wrong_png_values(png.pixels.data, PNG_WIDTH * expected.channels, expected.channels), 0);
        // Square pixels, as the ffmpeg CLI writes from a square-pixel source: 1:1 with no unit. Left unset, FFmpeg's PNG
        // encoder writes 0:1, a width of zero, which readers such as PIL take as aspect (0, 1).
        if expect(png.has_phys, "no pHYs chunk") {
            expect(png.phys_x == 1 && png.phys_y == 1 && png.phys_unit == 0, tprint("pHYs %:% unit %, expected 1:1 unit 0", png.phys_x, png.phys_y, png.phys_unit));
        }
        // Really compressed by zlib, not only wrapped: blue and much of the rest repeats.
        expect(png.compressed < png.pixels.count * 3 / 4, tprint("% bytes of IDAT for % of pixels", png.compressed, png.pixels.count));
    }
} @test

// A PNG made with no FFmpeg code, using all five row filters, as encoders choose them. Returns the file's bytes.
make_png_by_hand :: () -> string {
    channels := 3;
    row_bytes := PNG_WIDTH * channels;
    raw := NewArray((row_bytes + 1) * PNG_HEIGHT, u8,, temp);
    value :: (x: int, y: int, channels: int) -> int {
        if x < 0 || y < 0 return 0;
        return png_value(x / channels, y, x % channels);
    }
    for y: 0..PNG_HEIGHT - 1 {
        filter := y % 5;
        row := raw.data + y * (row_bytes + 1);
        row[0] = cast(u8) filter;
        for x: 0..row_bytes - 1 {
            a := value(x - channels, y, channels);
            b := value(x, y - 1, channels);
            c := ifx x >= channels then value(x - channels, y - 1, channels) else 0;
            predicted := 0;
            if filter == {
                case 1; predicted = a;
                case 2; predicted = b;
                case 3; predicted = (a + b) / 2;
                case 4; predicted = paeth(a, b, c);
            }
            row[x + 1] = cast,no_check(u8) (value(x, y, channels) - predicted);
        }
    }
    b: String_Builder;
    b.allocator = temp;
    append(*b, cast(string) PNG_SIGNATURE);
    put_chunk :: (b: *String_Builder, kind: string, data: [] u8) {
        put_be32 :: (b: *String_Builder, value: int) {
            for shift: int.[24, 16, 8, 0] append(b, cast(u8) ((value >> shift) & 0xFF));
        }
        put_be32(b, data.count);
        checked := NewArray(data.count + 4, u8,, temp);
        memcpy(checked.data, kind.data, 4);
        memcpy(checked.data + 4, data.data, data.count);
        append(b, cast(string) checked);
        put_be32(b, cast(int) Deflate.crc32(checked));
    }
    header := u8.[0, 0, 0, cast(u8) PNG_WIDTH, 0, 0, 0, cast(u8) PNG_HEIGHT, 8, 2, 0, 0, 0];
    put_chunk(*b, "IHDR", header);
    put_chunk(*b, "IDAT", Deflate.deflate(raw, .ZLIB,, temp));
    put_chunk(*b, "IEND", .[]);
    return builder_to_string(*b,, temp);
}

decode_one_png :: (path: string) -> wrong: int, frames: int, codec: string {
    media, err := open_media(path);
    if !expect(err.code == 0, err.message) return -1, 0, "";
    defer close(*media);
    wrong, count := 0, 0;
    codec := copy_string(media.streams[0].codec_name,, temp);
    for frame: video_frames(*media) {
        count += 1;
        expect_equal(frame.width, PNG_WIDTH);
        expect_equal(frame.height, PNG_HEIGHT);
        expect(frame.pixel_format == .RGB24, tprint("%", frame.pixel_format));
        plane := video_plane(frame, 0);
        wrong += wrong_png_values(plane.data, plane.stride, 3);
    }
    expect(media.last_error.kind == .NONE, error_text(media.last_error));
    return wrong, count, codec;
}

png_made_by_hand_decodes_to_the_exact_pixels :: (t: *Test) {
    bytes := make_png_by_hand();
    // By its name, through image2, and by its content, through the pipe demuxer.
    for name: string.["by_hand.png", "by_hand.not_an_extension"] {
        path := temp_path(name);
        defer file_delete(path);
        require(write_entire_file(path, bytes), path);
        wrong, frames, codec := decode_one_png(path);
        expect_equal(wrong, 0);
        expect_equal(frames, 1);
        expect_equal(codec, "png");
    }
} @test

png_with_damaged_compressed_data_gives_no_picture :: (t: *Test) {
    bytes := copy_string(make_png_by_hand(),, temp);
    // The zlib stream's first byte, after the signature, IHDR's 25 bytes, and IDAT's length and name. Not a zlib header now.
    bytes.data[8 + 25 + 8] = 0;
    path := temp_path("damaged.png");
    defer file_delete(path);
    require(write_entire_file(path, bytes), path);
    set_ffmpeg_log_level(.QUIET);
    defer set_ffmpeg_log_level(.INFO);
    media, err := open_media(path);
    if err.kind return;
    defer close(*media);
    count := 0;
    for frame: video_frames(*media) count += 1;
    expect_equal(count, 0);
    expect(media.last_error.kind != .NONE, "no error for a PNG that can't inflate");
} @test

// ---- HLS ---------------------------------------------------------------------------------------------------------------

HLS_RATE :: 25;
HLS_FRAMES :: 150;      // 6 s
HLS_KEYFRAMES :: 25;    // one a second, so that cuts can be at exactly 2 s
HLS_SAMPLE_RATE :: 48000;

hls_folder :: (name: string) -> string {
    folder := temp_path(name);
    delete_directory_tree(folder);
    make_directory_if_it_does_not_exist(folder, recursive = true);
    return folder;
}

// Luma at the middle of the picture says which frame this is, so that segments out of order or repeated show. The slope is so
// that an encoder has something to predict: flat pictures come out all keyframes, and then no cut would have to wait for one.
hls_luma :: (n: int) -> int { return 30 + n; }

write_hls :: (path: string, options: string, with_audio := false) -> Ffmpeg_Error {
    set_ffmpeg_log_level(.ERROR);
    defer set_ffmpeg_log_level(.INFO);
    writer, err := create_media(path, "hls", options);
    if err.kind return err;
    defer close(*writer);
    stream, stream_error := add_video_stream(*writer, .{ codec = .MPEG4, width = WIDTH, height = HEIGHT, pixel_format = .YUV420P, frame_rate = .{ num = HLS_RATE, den = 1 }, gop_size = HLS_KEYFRAMES, quality = 2, options = "sc_threshold=1000000000" });
    if stream_error.kind return stream_error;
    audio: *Media_Output_Stream;
    if with_audio {
        audio_error: Ffmpeg_Error;
        audio, audio_error = add_audio_stream(*writer, .{ codec = .AAC, sample_rate = HLS_SAMPLE_RATE, channels = 1, bit_rate = 64000 });
        if audio_error.kind return audio_error;
    }
    err = begin_writing(*writer);
    if err.kind return err;
    frame, frame_error := alloc_video_frame(WIDTH, HEIGHT, .YUV420P);
    if frame_error.kind return frame_error;
    defer close(*frame);
    for n: 0..HLS_FRAMES - 1 {
        C.av_frame_make_writable(frame.raw);
        for p: 0..2 {
            plane := video_plane(frame, p);
            for y: 0..plane.height - 1 {
                row := plane_row(plane, y);
                if p == 0 for x: 0..row.count - 1 row[x] = cast(u8) (hls_luma(n) + (x - WIDTH / 2) / 2 + (y - HEIGHT / 2) / 2);
                else memset(row.data, 128, row.count);
            }
        }
        frame.pts = n;
        err = write_frame(*writer, stream, frame);
        if err.kind return err;
        if audio {
            samples, samples_error := alloc_audio_frame(HLS_SAMPLE_RATE / HLS_RATE, HLS_SAMPLE_RATE, 1, .FLT);
            if samples_error.kind return samples_error;
            defer close(*samples);
            values := audio_samples(samples, float32);
            for values values[it_index] = cast(float32) sine_sample(n * values.count + it_index, 440, cast(float64) HLS_SAMPLE_RATE, 0.5);
            err = write_frame(*writer, audio, samples);
            if err.kind return err;
        }
    }
    return finish_writing(*writer);
}

Hls_Segment :: struct {
    seconds: float64;
    name: string;
}

Hls_Playlist :: struct {
    target_duration: int;
    tags: [..] string;      // every line starting #EXT-X-
    segments: [..] Hls_Segment;
}

// Reads a playlist as RFC 8216 lays it out.
read_playlist :: (path: string) -> Hls_Playlist, bool {
    playlist: Hls_Playlist;
    playlist.tags.allocator = temp;
    playlist.segments.allocator = temp;
    text := read_entire_file(path,, temp);
    lines := split(replace(text, "\r\n", "\n",, temp), "\n",, temp);
    if !expect(lines.count > 2 && lines[0] == "#EXTM3U", tprint("playlist starts: %", lines[0])) return playlist, false;
    pending: float64 = -1;
    for line: lines {
        if !line || line == "#EXTM3U" continue;
        if begins_with(line, "#EXTINF:") {
            number := slice(line, 8, line.count - 8);
            found, before := split_from_left(number, #char ",");
            if !expect(found, line) return playlist, false;
            pending = string_to_float64(before);
        } else if begins_with(line, "#EXT-X-TARGETDURATION:") {
            playlist.target_duration = string_to_int(slice(line, 22, line.count - 22));
        } else if begins_with(line, "#EXT-X-") {
            array_add(*playlist.tags, line);
        } else if begins_with(line, "#") {
            expect(false, tprint("unknown line: %", line));
        } else {
            if !assert_that(pending, at_least(0)) { print("no EXTINF before %\n", line); return playlist, false; }
            array_add(*playlist.segments, .{ pending, line });
            pending = -1;
        }
    }
    return playlist, true;
}

has_tag :: (playlist: Hls_Playlist, tag: string) -> bool {
    for playlist.tags if begins_with(it, tag) return true;
    return false;
}

// What ffprobe says, if it's installed. It's the independent reader, on machines with one.
Probe_Result :: struct {
    available: bool;
    accepted: bool;
    frames: int;
    seconds: float64;
    errors: string;
}

ffprobe_playlist :: (path: string) -> Probe_Result {
    push_allocator(temp);
    out: Probe_Result;
    version := run_command("ffprobe", "-version", capture_and_return_output = true);
    if version.type != .EXITED || version.exit_code != 0 return out;
    out.available = true;
    result, text, errors := run_command("ffprobe", "-v", "error", "-allowed_extensions", "ALL", "-count_frames", "-select_streams", "v:0", "-show_entries", "stream=nb_read_frames:format=duration", "-of", "default=nw=1", path, capture_and_return_output = true);
    out.errors = errors;
    out.accepted = result.type == .EXITED && result.exit_code == 0 && !errors;
    for line: split(text, "\n",, temp) {
        trimmed := trim(line);
        if begins_with(trimmed, "nb_read_frames=") out.frames = string_to_int(slice(trimmed, 15, trimmed.count - 15));
        if begins_with(trimmed, "duration=") out.seconds = string_to_float64(slice(trimmed, 9, trimmed.count - 9));
    }
    return out;
}

check_with_ffprobe :: (path: string) {
    probe := ffprobe_playlist(path);
    if !probe.available {
        print("ffprobe isn't installed, so only this test's own reading of the playlist ran\n");
        return;
    }
    expect(probe.accepted, tprint("ffprobe: %", probe.errors));
    expect_equal(probe.frames, HLS_FRAMES);
    if !assert_that(abs(probe.seconds - 6.0), less_than(0.05)) print("ffprobe's duration: %\n", probe.seconds);
}

hls_writes_a_playlist_with_the_right_segments_and_timing :: (t: *Test) {
    folder := hls_folder("hls_ts");
    defer delete_directory_tree(folder);
    path := tprint("%/live.m3u8", folder);
    err := write_hls(path, "hls_time=2:hls_list_size=0:hls_playlist_type=vod");
    require(err.code == 0, error_text(err));

    playlist, ok := read_playlist(path);
    require(ok);
    expect_equal(playlist.target_duration, 2);
    expect(has_tag(playlist, "#EXT-X-VERSION:"), "no version");
    expect(has_tag(playlist, "#EXT-X-MEDIA-SEQUENCE:0"), "no media sequence");
    expect(has_tag(playlist, "#EXT-X-PLAYLIST-TYPE:VOD"), "not VOD");
    expect(has_tag(playlist, "#EXT-X-ENDLIST"), "no end");
    require(playlist.segments.count == 3, tprint("% segments", playlist.segments.count));

    frames_seen := 0;
    first_seconds: float64 = 0;
    for segment, i: playlist.segments {
        if !assert_that(abs(segment.seconds - 2.0), less_than(0.001)) print("segment % is % s\n", i, segment.seconds);
        expect_equal(segment.name, tprint("live%.ts", i));
        media, open_error := open_media(tprint("%/%", folder, segment.name));
        if !expect(open_error.code == 0, open_error.message) continue;
        defer close(*media);
        expect_equal(media.container_name, "mpegts");
        at_start := true;
        keyframes := 0;
        for frame: video_frames(*media) {
            if is_keyframe(frame) keyframes += 1;
            if at_start {
                at_start = false;
                expect(is_keyframe(frame), tprint("segment % doesn't start on a keyframe", i));
                // Timestamps run on across segments, as RFC 8216 asks, and each picks up where the playlist says.
                if i == 0 first_seconds = frame_seconds(frame);
                if !assert_that(abs(frame_seconds(frame) - first_seconds - 2.0 * i), less_than(0.001)) print("segment % starts at %\n", i, frame_seconds(frame) - first_seconds);
                // The frame number that time should be, in the picture. Lossy, so near enough, and well apart from the next segment's.
                luma := cast(int) plane_row(video_plane(frame, 0), HEIGHT / 2)[WIDTH / 2];
                expect(abs(luma - hls_luma(frames_seen)) <= 3, tprint("segment % starts with luma %, expected about %", i, luma, hls_luma(frames_seen)));
            }
            frames_seen += 1;
        }
        expect(media.last_error.kind == .NONE, error_text(media.last_error));
        // One a second: the cuts had to wait for these, and none is missing or added.
        expect_equal(keyframes, 2);
    }
    expect_equal(frames_seen, HLS_FRAMES);
    check_with_ffprobe(path);
} @test

hls_carries_audio_beside_video :: (t: *Test) {
    folder := hls_folder("hls_audio");
    defer delete_directory_tree(folder);
    path := tprint("%/live.m3u8", folder);
    err := write_hls(path, "hls_time=2:hls_list_size=0", with_audio = true);
    require(err.code == 0, error_text(err));
    playlist, ok := read_playlist(path);
    require(ok);
    require(playlist.segments.count == 3, tprint("% segments", playlist.segments.count));
    frames_seen, samples_seen, crossings := 0, 0, 0;
    for playlist.segments {
        media, open_error := open_media(tprint("%/%", folder, it.name));
        if !expect(open_error.code == 0, open_error.message) continue;
        defer close(*media);
        expect_equal(media.streams.count, 2);
        for frame: video_frames(*media) frames_seen += 1;
        seek(*media, 0);
        for frame: audio_frames(*media) {
            values := audio_samples(frame, float32);
            samples_seen += values.count;
            crossings += zero_crossings(values);
        }
    }
    expect_equal(frames_seen, HLS_FRAMES);
    // AAC adds a frame of priming, and the last can be padded.
    expect(abs(samples_seen - 6 * HLS_SAMPLE_RATE) <= 3 * 1024, tprint("% samples", samples_seen));
    // 440 Hz crosses zero 880 times a second. AAC is lossy, and each frame's first sample isn't compared with the last's.
    expect(abs(crossings - 6 * 880) <= 6 * 880 / 20, tprint("% crossings", crossings));
    check_with_ffprobe(path);
} @test

hls_can_write_fragmented_mp4_segments :: (t: *Test) {
    folder := hls_folder("hls_fmp4");
    defer delete_directory_tree(folder);
    path := tprint("%/live.m3u8", folder);
    err := write_hls(path, "hls_time=2:hls_list_size=0:hls_segment_type=fmp4");
    require(err.code == 0, error_text(err));
    playlist, ok := read_playlist(path);
    require(ok);
    expect(has_tag(playlist, "#EXT-X-MAP:URI=\"init.mp4\""), "no init segment named");
    expect(file_exists(tprint("%/init.mp4", folder)), "no init segment");
    require(playlist.segments.count == 3, tprint("% segments", playlist.segments.count));
    for playlist.segments {
        if !assert_that(abs(it.seconds - 2.0), less_than(0.001)) print("% s\n", it.seconds);
        expect(ends_with(it.name, ".m4s"), it.name);
        expect(file_exists(tprint("%/%", folder, it.name)), it.name);
    }
    check_with_ffprobe(path);
} @test

// An init segment holds no pictures, so the MPEG-4 headers every segment needs must be in its sample description: the esds
// box's decoder-specific info, which starts with a visual object sequence (00 00 01 B0) and holds a video object layer
// (00 00 01 2x). Without them no fragment decodes. FFmpeg takes the segment type by name or by number, and both must do.
hls_fmp4_init_segment_holds_the_video_headers :: (t: *Test) {
    for spelling: string.["fmp4", "1"] {
        folder := hls_folder(tprint("hls_init_%", spelling));
        defer delete_directory_tree(folder);
        path := tprint("%/live.m3u8", folder);
        err := write_hls(path, tprint("hls_time=2:hls_list_size=0:hls_segment_type=%", spelling));
        require(err.code == 0, error_text(err));
        playlist, ok := read_playlist(path);
        require(ok);
        expect(has_tag(playlist, "#EXT-X-MAP:URI=\"init.mp4\""), tprint("hls_segment_type=%: no init segment named", spelling));
        init := read_entire_file(tprint("%/init.mp4", folder),, temp);
        require(init.count > 0, tprint("hls_segment_type=%: no init segment", spelling));
        esds := find_index_from_left(init, "esds");
        require(esds >= 0, tprint("hls_segment_type=%: init.mp4 has no esds box", spelling));
        after := slice(init, esds, init.count - esds);
        vos := find_index_from_left(after, "\x00\x00\x01\xB0");
        expect(vos >= 0, tprint("hls_segment_type=%: init.mp4's video stream has no MPEG-4 headers (no visual object sequence after esds)", spelling));
        vol := -1;
        for i: 0..after.count - 4 {
            if after[i] == 0 && after[i + 1] == 0 && after[i + 2] == 1 && (after[i + 3] & 0xF0) == 0x20 { vol = i; break; }
        }
        expect(vol >= 0, tprint("hls_segment_type=%: init.mp4's video stream has no video object layer header", spelling));
    }
} @test

hls_refuses_to_write_anywhere_but_a_file :: (t: *Test) {
    set_ffmpeg_log_level(.QUIET);
    defer set_ffmpeg_log_level(.INFO);
    // Port 9 is discard, on localhost: nothing leaves this machine even if this were wrong.
    for url: string.["http://127.0.0.1:9/live.m3u8", "tcp://127.0.0.1:9/live.m3u8"] {
        err := write_hls(url, "hls_time=2");
        expect(err.kind != .NONE, tprint("wrote to %", url));
    }
} @test

// ---- AV1 ---------------------------------------------------------------------------------------------------------------

// data/README.md says where these come from: libaom and libdav1d outside this build, with the same answer.
AV1_8BIT_MD5 :: string.[
    "cfe796a85f184b8c178ce05ffe09cadb", "1cff811c5f0ed29591549f9eef65841a", "564fd39f5c02a16a116f3b37892efc24", "66ee418b12ba71f23184c38939c7d63c", "293b92dbd63c1c70843ae8f710207ebc",
    "9653ed64f054fb256b34eee11a4be625", "44ba4e80633633c7208957317ee33b9a", "73501db1352fd073242f291a0869a2ad", "167ffd27e485709f3b30909c8ab1a3b8", "0d8af9e17add53c7dea65e4e7923d8b1",
];
AV1_10BIT_MD5 :: string.[
    "741d16acc820d30a03152badff17cf69", "ed384b6904a50154d600f71238b3b837", "53f31ac3c95aad3e9c0c5d0eef0dca1a", "c4b5cc673db68be5b5ade26c73fb4fd9", "017b45f8736ba640256b11f067b8dc50",
    "4bad7502dddc17f1e976705a19f66fc6", "b1c3283a3bf48d168a951d8a87715293", "f057ae90104fdd2fd92fe3264015002d", "a3433d38ade16e6c519a6fbef31ae770", "01f52b6141bbe77846f4893d165d054b",
];

av1_clip :: (name: string) -> string { return tprint("%data/%", #filepath, name); }

// As ffmpeg's framemd5 muxer hashes a raw frame: the planes, row by row, with no padding.
frame_md5 :: (frame: Media_Frame) -> string {
    b: String_Builder;
    b.allocator = temp;
    for p: 0..2 {
        plane := video_plane(frame, p);
        for y: 0..plane.height - 1 append(*b, cast(string) plane_row(plane, y));
    }
    return Md5.md5(builder_to_string(*b,, temp),, temp);
}

av1_frames_match_two_other_decoders :: (t: *Test) {
    Expected :: struct { name: string; format: Ffmpeg_Pixel_Format; hashes: [] string; }
    for expected: Expected.[
        .{ "av1_8bit.ivf", .YUV420P, AV1_8BIT_MD5 },
        .{ "av1_10bit.ivf", .YUV420P10LE, AV1_10BIT_MD5 },
    ] {
        media, err := open_media(av1_clip(expected.name));
        if !expect(err.code == 0, err.message) continue;
        defer close(*media);
        expect_equal(media.streams[0].codec_name, "av1");
        count := 0;
        for frame: video_frames(*media) {
            if !expect(count < expected.hashes.count, "too many frames") break;
            expect_equal(frame.width, 96);
            expect_equal(frame.height, 64);
            expect(frame.pixel_format == expected.format, tprint("%", frame.pixel_format));
            expect_equal(frame_md5(frame), expected.hashes[count]);
            if !assert_that(abs(frame_seconds(frame) - count * 0.1), less_than(0.0001)) print("frame % at %\n", count, frame_seconds(frame));
            count += 1;
        }
        expect_equal(count, expected.hashes.count);
        expect(media.last_error.kind == .NONE, error_text(media.last_error));
    }
} @test

// Seeking flushes dav1d's frame queue, and a stale frame would give the wrong hash. Keyframes are every 5 frames.
av1_seeks_to_the_exact_frame :: (t: *Test) {
    media, err := open_media(av1_clip("av1_8bit.ivf"));
    require(err.code == 0, err.message);
    defer close(*media);
    stream := best_stream(*media, .VIDEO);
    for n: int.[7, 2, 5, 9, 0] {
        frame, frame_error := frame_at(*media, stream, n * 0.1);
        if !expect(frame_error.code == 0, error_text(frame_error)) continue;
        defer close(*frame);
        expect_equal(frame_md5(frame), AV1_8BIT_MD5[n]);
    }
} @test
