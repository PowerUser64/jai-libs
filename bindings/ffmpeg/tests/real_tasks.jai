// What media servers, editors and transcoders do most, each checked against values worked out by hand. No committed media:
// each test writes what it reads, and hand-written text for subtitles.

SRT_TEXT :: #string END
1
00:00:01,000 --> 00:00:02,500
Hello world

2
00:00:05,000 --> 00:00:06,000
<i>Second</i> line
with a break

3
00:00:10,250 --> 00:00:12,000
Third

END

write_text :: (name: string, text: string) -> string {
    path := temp_path(name);
    write_entire_file(path, text);
    return path;
}

// A flat gray YUV frame of luma `value`, which survives lossy encoding well enough to identify it.
flat_frame :: (width: int, height: int, value: u8) -> Media_Frame {
    frame, _ := alloc_video_frame(width, height, .YUV420P);
    y_plane, u_plane, v_plane := video_plane(frame, 0), video_plane(frame, 1), video_plane(frame, 2);
    for y: 0..y_plane.height - 1 for * plane_row(y_plane, y) it.* = value;
    for y: 0..u_plane.height - 1 {
        for * plane_row(u_plane, y) it.* = 128;
        for * plane_row(v_plane, y) it.* = 128;
    }
    frame.raw.pts = MEDIA_NO_TIMESTAMP;
    return frame;
}

center_luma :: (frame: Media_Frame) -> int {
    plane := video_plane(frame, 0);
    return plane_row(plane, plane.height / 2)[plane.row_bytes / 2];
}

// Luma that tells frames apart, in the range video codecs keep.
LUMA_STEP :: 4;
luma_of_frame :: (n: int) -> u8 {
    return cast(u8) (20 + (n * LUMA_STEP) % 200);
}

// The encoder would see each change of flat gray as a new scene, and make them all keyframes.
KEYFRAMES_BY_GOP :: "sc_threshold=1000000000";

// `frames` flat frames at 25 fps, with a keyframe every `gop`, each of luma_of_frame(n).
write_numbered_video :: (path: string, frames: int, gop: int, first_tick := 0, options := KEYFRAMES_BY_GOP) -> bool {
    writer, err := create_media(path);
    if !expect_equal(err.code, 0, err.message) return false;
    defer close(*writer);
    stream, stream_error := add_video_stream(*writer, .{ codec = .MPEG4, width = 64, height = 48, frame_rate = .{ num = 25, den = 1 }, gop_size = gop, quality = 2, pixel_format = .YUV420P, options = options });
    if !expect_equal(stream_error.code, 0, stream_error.message) return false;
    err = begin_writing(*writer);
    if !expect_equal(err.code, 0, err.message) return false;
    for n: 0..frames - 1 {
        frame := flat_frame(64, 48, luma_of_frame(n));
        defer close(*frame);
        frame.raw.pts = first_tick + n;
        err = write_frame(*writer, stream, frame);
        if !expect_equal(err.code, 0, err.message) return false;
    }
    err = finish_writing(*writer);
    return expect_equal(err.code, 0, err.message);
}

// ---- Subtitle streams --------------------------------------------------------------------------------------------------

// avcodec_send_packet aborts the process on a subtitle decoder, so these must not reach it.
subtitle_stream_through_frame_iterators_is_an_error :: (t: *Test) {
    path := write_text("frames.srt", SRT_TEXT);
    defer file_delete(path);
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    count := 0;
    for frames(*media, 0) count += 1;
    expect_equal(count, 0);
    expect(media.last_error.kind == .INVALID_ARGUMENT, error_text(media.last_error));
    _, frame_error := frame_at(*media, 0, 1);
    expect(frame_error.kind == .INVALID_ARGUMENT, error_text(frame_error));

    // A loop over every stream is the natural way to write it, and a stream that has no frames isn't a failure.
    media.last_error = .{};
    seek(*media, 0);
    packet_count := 0;
    for packet: packets(*media) {
        packet_count += 1;
        for decoded_frames(*media, packet) count += 1;
    }
    expect_equal(packet_count, 3);
    expect_equal(count, 0);
    expect(media.last_error.kind == .NONE, error_text(media.last_error));
} @test

subtitles_give_times_and_plain_text :: (t: *Test) {
    path := write_text("cues.srt", SRT_TEXT);
    defer file_delete(path);
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    require(media.streams[0].kind == .SUBTITLE);

    Expected :: struct { start: float64; end: float64; text: string; }
    EXPECTED :: Expected.[
        .{ 1, 2.5, "Hello world" },
        .{ 5, 6, "Second line\nwith a break" },
        .{ 10.25, 12, "Third" },
    ];
    count := 0;
    for cue: subtitles(*media, 0) {
        require(count < EXPECTED.count, "too many cues");
        expect(abs(cue.start_seconds - EXPECTED[count].start) < 0.001, tprint("start of % is %", count, cue.start_seconds));
        expect(abs(cue.end_seconds - EXPECTED[count].end) < 0.001, tprint("end of % is %", count, cue.end_seconds));
        expect_equal(cue.text, EXPECTED[count].text);
        count += 1;
    }
    expect_equal(count, 3);
    expect(media.last_error.kind == .NONE, error_text(media.last_error));
} @test

subtitles_write_srt_vtt_and_mov_text :: (t: *Test) {
    srt_path, vtt_path, mp4_path := temp_path("out.srt"), temp_path("out.vtt"), temp_path("subs.mp4");
    defer file_delete(srt_path);
    defer file_delete(vtt_path);
    defer file_delete(mp4_path);
    {
        srt, srt_error := create_media(srt_path);
        vtt, vtt_error := create_media(vtt_path);
        mp4, mp4_error := create_media(mp4_path);
        defer close(*srt);
        defer close(*vtt);
        defer close(*mp4);
        require_equal(srt_error.code + vtt_error.code + mp4_error.code, 0);
        a, a_error := add_subtitle_stream(*srt, .SUBRIP);
        b, b_error := add_subtitle_stream(*vtt, .WEBVTT);
        c, c_error := add_subtitle_stream(*mp4, .MOV_TEXT, "fra");
        require(a_error.code == 0, a_error.message);
        require(b_error.code == 0, b_error.message);
        require(c_error.code == 0, c_error.message);
        require(begin_writing(*srt).kind == .NONE);
        require(begin_writing(*vtt).kind == .NONE);
        require(begin_writing(*mp4).kind == .NONE);
        CUES :: Media_Subtitle.[.{ 1, 2.5, "Hello" }, .{ 3, 4.25, "Two\nlines" }];
        for CUES {
            expect(write_subtitle(*srt, a, it).kind == .NONE);
            expect(write_subtitle(*vtt, b, it).kind == .NONE);
            expect(write_subtitle(*mp4, c, it).kind == .NONE);
        }
        bad := write_subtitle(*srt, a, .{ 5, 4, "ends before it starts" });
        expect(bad.kind == .INVALID_ARGUMENT);
        require(finish_writing(*srt).kind == .NONE);
        require(finish_writing(*vtt).kind == .NONE);
        require(finish_writing(*mp4).kind == .NONE);
    }
    expect_equal(read_entire_file(srt_path,, temp), "1\n00:00:01,000 --> 00:00:02,500\nHello\n\n2\n00:00:03,000 --> 00:00:04,250\nTwo\nlines\n\n");
    expect_equal(read_entire_file(vtt_path,, temp), "WEBVTT\n\n00:01.000 --> 00:02.500\nHello\n\n00:03.000 --> 00:04.250\nTwo\nlines\n");

    media, err := open_media(mp4_path);
    require(err.code == 0, err.message);
    defer close(*media);
    expect_equal(media.streams[0].language, "fra");
    expect(media.streams[0].codec_id == .MOV_TEXT);
    texts: [..] string;
    texts.allocator = temp;
    for cue: subtitles(*media, 0) array_add(*texts, copy_temporary_string(cue.text));
    // mov_text has no gaps: the muxer fills them with empty cues.
    filled: [..] string;
    filled.allocator = temp;
    for texts if it array_add(*filled, it);
    require_equal(filled.count, 2);
    expect_equal(filled[0], "Hello");
    expect_equal(filled[1], "Two\nlines");
} @test

// ---- Decoding -----------------------------------------------------------------------------------------------------------

// Ogg gives an empty packet for a repeated Theora frame. One with a buffer used to be refused, setting last_error, and
// one without would have ended the decoder early, as that is how a decoder is told to finish.
empty_packets_change_nothing :: (t: *Test) {
    path := temp_path("empty_packets.mkv");
    defer file_delete(path);
    require(write_ffv1_file(path));
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);

    no_buffer := C.av_packet_alloc();
    defer C.av_packet_free(*no_buffer);
    with_buffer := C.av_packet_alloc();
    defer C.av_packet_free(*with_buffer);
    require_equal(C.av_new_packet(with_buffer, 0), 0);
    no_buffer.stream_index = 0;
    with_buffer.stream_index = 0;

    count := 0;
    for packet: packets(*media) {
        for decoded_frames(*media, packet) {
            expect_equal(wrong_pixels(it, count), 0);
            count += 1;
        }
        for decoded_frames(*media, .{ no_buffer }) count += 1;
        for decoded_frames(*media, .{ with_buffer }) count += 1;
    }
    for drain_decoder(*media, 0) {
        expect_equal(wrong_pixels(it, count), 0);
        count += 1;
    }
    expect_equal(count, FRAMES);
    expect(media.last_error.kind == .NONE, error_text(media.last_error));
} @test

packets_and_frames_say_whether_they_are_keyframes :: (t: *Test) {
    path := temp_path("keyframes.mp4");
    defer file_delete(path);
    require(write_numbered_video(path, 25, gop = 5));
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    keyframes := 0;
    frame_keyframes := 0;
    for packet: packets(*media) {
        if is_keyframe(packet) keyframes += 1;
        for frame: decoded_frames(*media, packet) if is_keyframe(frame) frame_keyframes += 1;
    }
    for frame: drain_decoder(*media, 0) if is_keyframe(frame) frame_keyframes += 1;
    expect_equal(keyframes, 5);
    expect_equal(frame_keyframes, 5);
    zero_packet: Media_Packet;
    zero_frame: Media_Frame;
    expect(!is_keyframe(zero_packet));
    expect(!is_keyframe(zero_frame));
} @test

// ---- Finding a frame ----------------------------------------------------------------------------------------------------

frame_at_finds_the_exact_frame_between_keyframes :: (t: *Test) {
    path := temp_path("frame_at.mp4");
    defer file_delete(path);
    require(write_numbered_video(path, 50, gop = 20));
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    stream := best_stream(*media, .VIDEO);

    // Not found by a seek alone, which only gets to the keyframe before it.
    require(seek(*media, 33 / 25.0).kind == .NONE);
    after_seek := next_frame(*media, stream);
    require(after_seek.raw != null);
    expect(abs(center_luma(after_seek) - luma_of_frame(20)) <= 2, tprint("the seek got to luma %", center_luma(after_seek)));

    // In any order, and each away from a keyframe.
    for n: int.[33, 7, 47, 21, 1, 39] {
        frame, frame_error := frame_at(*media, stream, n / 25.0);
        require(frame_error.code == 0, frame_error.message);
        expect(abs(center_luma(frame) - luma_of_frame(n)) <= 2, tprint("frame % has luma %, not %", n, center_luma(frame), luma_of_frame(n)));
        expect(abs(frame_seconds(frame) - n / 25.0) < 0.001, tprint("frame % is at %", n, frame_seconds(frame)));
    }

    // Between two frames it's the later one, as `ffmpeg -ss` gives.
    between := frame_at(*media, stream, 10.5 / 25);
    expect(abs(center_luma(between) - luma_of_frame(11)) <= 2);

    // Reading goes on from there.
    next := next_frame(*media, stream);
    require(next.raw != null);
    expect(abs(center_luma(next) - luma_of_frame(12)) <= 2);

    // Past the end it's the last frame, as durations overstate.
    last, last_error := frame_at(*media, stream, 1000);
    require(last_error.code == 0, last_error.message);
    expect(abs(center_luma(last) - luma_of_frame(49)) <= 2, tprint("got luma %", center_luma(last)));

    _, bad_stream := frame_at(*media, 99, 1);
    expect(bad_stream.kind == .NOT_FOUND);
} @test

// Most MPEG-TS files start at 1.4 s or so, or anywhere when cut from a broadcast, which frame_seconds shows.
times_count_from_the_start_of_the_file :: (t: *Test) {
    path := temp_path("offset.ts");
    defer file_delete(path);
    require(write_numbered_video(path, 50, gop = 12, first_tick = 125, options = "bf=2:sc_threshold=1000000000"));
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    expect(abs(media.start_seconds - 5) < 0.1, tprint("start is %", media.start_seconds));
    stream := best_stream(*media, .VIDEO);

    for frame: frames(*media, stream) {
        expect(abs(frame_seconds(frame) - 5) < 0.1, tprint("first frame is at %", frame_seconds(frame)));
        expect(abs(position_seconds(*media, frame)) < 0.001, tprint("first frame is at %", position_seconds(*media, frame)));
        break;
    }

    for n: int.[0, 30, 5, 40] {
        frame, frame_error := frame_at(*media, stream, n / 25.0);
        require(frame_error.code == 0, frame_error.message);
        expect(abs(center_luma(frame) - luma_of_frame(n)) <= 2, tprint("frame % has luma %, not %", n, center_luma(frame), luma_of_frame(n)));
    }

    // Back to the very start, with nothing skipped.
    require(seek(*media, 0).kind == .NONE);
    frame := next_frame(*media, stream);
    require(frame.raw != null);
    expect(abs(center_luma(frame) - luma_of_frame(0)) <= 2, tprint("rewound to luma %", center_luma(frame)));
} @test

// ---- Timing when writing ------------------------------------------------------------------------------------------------

frame_rate_of :: (frame: Media_Frame) -> float64 {
    return ifx frame.sample_format != .NONE then cast(float64) frame.sample_rate / frame.nb_samples else 25;
}

first_times :: (path: string) -> video: float64, audio: float64 {
    media, err := open_media(path);
    if !expect(err.code == 0, err.message) return -1, -1;
    defer close(*media);
    video_time: float64 = -1;
    audio_time: float64 = -1;
    for packet: packets(*media) {
        seconds := to_seconds(packet.pts, media.streams[packet.stream_index].time_base);
        if packet.stream_index == best_stream(*media, .VIDEO) && video_time < 0 video_time = seconds;
        if packet.stream_index == best_stream(*media, .AUDIO) && audio_time < 0 audio_time = seconds;
    }
    return video_time, audio_time;
}

copy_from :: (path: string, output: string, cut: float64, clip: bool) {
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    writer, write_error := create_media(output);
    require(write_error.code == 0, write_error.message);
    defer close(*writer);
    if clip writer.start_seconds = media.start_seconds + cut;
    video_index, audio_index := best_stream(*media, .VIDEO), best_stream(*media, .AUDIO);
    video := add_video_stream(*writer, .{ codec = .MPEG4, width = 64, height = 48, quality = 2 });
    audio := add_audio_stream(*writer, .{ codec = .FLAC, sample_rate = 8000, channels = 1, sample_format = .S16 });
    require(begin_writing(*writer).kind == .NONE);
    require(seek(*media, cut).kind == .NONE);
    for packet: packets(*media) {
        stream := ifx packet.stream_index == video_index then video else audio;
        for frame: decoded_frames(*media, packet) {
            if position_seconds(*media, frame) + 1.0 / frame_rate_of(frame) <= cut continue;
            expect(write_frame(*writer, stream, frame).kind == .NONE);
        }
    }
    for frame: drain_decoder(*media, video_index) expect(write_frame(*writer, video, frame).kind == .NONE);
    for frame: drain_decoder(*media, audio_index) expect(write_frame(*writer, audio, frame).kind == .NONE);
    require(finish_writing(*writer).kind == .NONE);
}


// Seeking and then transcoding used to put the audio at 0, however far along the video was.
audio_keeps_in_step_with_video_after_a_seek :: (t: *Test) {
    source_path, whole_path, clip_path := temp_path("av_source.mkv"), temp_path("av_whole.mkv"), temp_path("av_clip.mkv");
    defer file_delete(source_path);
    defer file_delete(whole_path);
    defer file_delete(clip_path);
    SECONDS :: 8;
    {
        writer, err := create_media(source_path);
        require(err.code == 0, err.message);
        defer close(*writer);
        video := add_video_stream(*writer, .{ codec = .MPEG4, width = 64, height = 48, gop_size = 25, quality = 2, options = KEYFRAMES_BY_GOP });
        audio := add_audio_stream(*writer, .{ codec = .FLAC, sample_rate = 8000, channels = 1, sample_format = .S16 });
        require(begin_writing(*writer).kind == .NONE);
        for n: 0..SECONDS * 25 - 1 {
            frame := flat_frame(64, 48, luma_of_frame(n));
            defer close(*frame);
            expect(write_frame(*writer, video, frame).kind == .NONE);
        }
        tone := alloc_audio_frame(8000, 8000, 1, .S16);
        defer close(*tone);
        for 1..SECONDS expect(write_frame(*writer, audio, tone).kind == .NONE);
        require(finish_writing(*writer).kind == .NONE);
    }

    copy_from(source_path, whole_path, 4, false);
    video_at, audio_at := first_times(whole_path);
    expect(abs(video_at - 4) < 0.1, tprint("video at %", video_at));
    expect(abs(audio_at - 4) < 0.6, tprint("audio at %, video at %", audio_at, video_at));

    // A clip starts at zero, and has the time after the cut in it.
    copy_from(source_path, clip_path, 4, true);
    video_at, audio_at = first_times(clip_path);
    expect(abs(video_at) < 0.1, tprint("video at %", video_at));
    expect(abs(audio_at) < 0.6, tprint("audio at %", audio_at));
    clip, clip_error := open_media(clip_path);
    require(clip_error.code == 0, clip_error.message);
    defer close(*clip);
    expect(abs(clip.duration_seconds - 4) < 0.2, tprint("clip is % s", clip.duration_seconds));
    first := next_frame(*clip, best_stream(*clip, .VIDEO));
    require(first.raw != null);
    expect(abs(center_luma(first) - luma_of_frame(100)) <= 2, tprint("clip starts with luma %", center_luma(first)));
} @test

// 30 fps into the default 25 used to give every frame its own tick, so it ran 20% slow and left the audio behind.
faster_video_than_the_stream_keeps_its_timing :: (t: *Test) {
    path := temp_path("faster.mp4");
    defer file_delete(path);
    {
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close(*writer);
        stream := add_video_stream(*writer, .{ codec = .MPEG4, width = 64, height = 48, quality = 2 });
        require(begin_writing(*writer).kind == .NONE);
        for n: 0..89 { // 3 s at 30 fps
            frame := flat_frame(64, 48, 100);
            defer close(*frame);
            frame.raw.pts = n;
            frame.raw.time_base = .{ num = 1, den = 30 };
            expect(write_frame(*writer, stream, frame).kind == .NONE);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    expect(abs(media.duration_seconds - 3) < 0.05, tprint("% s long", media.duration_seconds));
    count := 0;
    for video_frames(*media) count += 1;
    expect_equal(count, 75);
} @test

// With a time base of its own, a stream keeps irregular timestamps, whatever its nominal frame rate.
variable_frame_rate_survives_with_a_time_base :: (t: *Test) {
    path := temp_path("vfr.mkv");
    defer file_delete(path);
    TIMES :: s64.[0, 10, 40, 100, 400, 410, 2000];
    {
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close(*writer);
        stream, stream_error := add_video_stream(*writer, .{ codec = .FFV1, width = 64, height = 48, time_base = .{ num = 1, den = 1000 } });
        require(stream_error.code == 0, stream_error.message);
        require(begin_writing(*writer).kind == .NONE);
        for TIMES {
            frame := flat_frame(64, 48, 100);
            defer close(*frame);
            frame.raw.pts = it;
            frame.raw.time_base = .{ num = 1, den = 1000 };
            expect(write_frame(*writer, stream, frame).kind == .NONE);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    count := 0;
    for frame: video_frames(*media) {
        require(count < TIMES.count);
        expect(abs(frame_seconds(frame) - TIMES[count] / 1000.0) < 0.0015, tprint("frame % at %", count, frame_seconds(frame)));
        count += 1;
    }
    expect_equal(count, TIMES.count);
} @test

// ---- Encoder and muxer settings -----------------------------------------------------------------------------------------

// Fills a frame with something detailed, where quality decides the size.
noisy_frame :: (width: int, height: int) -> Media_Frame {
    frame := flat_frame(width, height, 128);
    plane := video_plane(frame, 0);
    seed: u32 = 12345;
    for y: 0..plane.height - 1 for * plane_row(plane, y) {
        seed = seed * 1664525 + 1013904223;
        it.* = cast,trunc(u8) (seed >> 24);
    }
    return frame;
}

jpeg_size :: (name: string, settings: Media_Video_Settings) -> int {
    path := temp_path(name);
    defer file_delete(path);
    writer, err := create_media(path);
    if !expect(err.code == 0, err.message) return 0;
    defer close(*writer);
    stream, stream_error := add_video_stream(*writer, settings);
    if !expect(stream_error.code == 0, stream_error.message) return 0;
    if !expect(begin_writing(*writer).kind == .NONE) return 0;
    frame := noisy_frame(settings.width, settings.height);
    defer close(*frame);
    expect(write_frame(*writer, stream, frame).kind == .NONE);
    if !expect(finish_writing(*writer).kind == .NONE) return 0;
    return read_entire_file(path,, temp).count;
}

// Encoders read a fixed quantizer from each frame: without that, it was the same file at every setting.
quality_decides_the_size_of_a_jpeg :: (t: *Test) {
    best := jpeg_size("best.jpg", .{ codec = .MJPEG, width = 128, height = 96, quality = 2 });
    worst := jpeg_size("worst.jpg", .{ codec = .MJPEG, width = 128, height = 96, quality = 31 });
    expect(best > worst * 2, tprint("q2 is % bytes and q31 is %", best, worst));

    // The same thing spelled in FFmpeg's terms: 2 * FF_QP2LAMBDA, 118.
    by_options := jpeg_size("by_options.jpg", .{ codec = .MJPEG, width = 128, height = 96, options = "flags=+qscale:global_quality=236" });
    expect_equal(by_options, best);
} @test

// The image muxer's default is JPEG, which used to go into a file called .png.
image_with_no_encoder_says_so :: (t: *Test) {
    writer, err := create_media(temp_path("thumb.png"));
    require(err.code == 0, err.message);
    defer close(*writer);
    _, stream_error := add_video_stream(*writer, .{ width = 16, height = 16 });
    expect(stream_error.kind == .NOT_FOUND, error_text(stream_error));
    expect(contains(stream_error.message, "png"), stream_error.message);
} @test

unknown_options_are_errors :: (t: *Test) {
    defer file_delete(temp_path("options.mp4"));
    writer, err := create_media(temp_path("options.mp4"), options = "no_such_muxer_option=1");
    require(err.code == 0, err.message);
    defer close(*writer);
    _, encoder_error := add_video_stream(*writer, .{ width = 16, height = 16, options = "no_such_encoder_option=1" });
    expect(encoder_error.kind == .NOT_FOUND, error_text(encoder_error));
    expect(contains(encoder_error.message, "no_such_encoder_option"), encoder_error.message);
    _, stream_error := add_video_stream(*writer, .{ width = 16, height = 16 });
    require(stream_error.code == 0, stream_error.message);
    muxer_error := begin_writing(*writer);
    expect(muxer_error.kind == .NOT_FOUND, error_text(muxer_error));
    expect(contains(muxer_error.message, "no_such_muxer_option"), muxer_error.message);
} @test

faststart_moves_the_index_to_the_front :: (t: *Test) {
    index_is_first :: (options: string) -> bool {
        path := temp_path("faststart.mp4");
        defer file_delete(path);
        writer, err := create_media(path, options = options);
        if !expect(err.code == 0, err.message) return false;
        defer close(*writer);
        stream := add_video_stream(*writer, .{ codec = .MPEG4, width = 64, height = 48, quality = 2 });
        if !expect(begin_writing(*writer).kind == .NONE) return false;
        frame := flat_frame(64, 48, 100);
        defer close(*frame);
        for 1..3 expect(write_frame(*writer, stream, frame).kind == .NONE);
        if !expect(finish_writing(*writer).kind == .NONE) return false;
        close(*writer);
        bytes := read_entire_file(path,, temp);
        moov, mdat := find_index_from_left(bytes, "moov"), find_index_from_left(bytes, "mdat");
        if !expect(moov >= 0 && mdat >= 0) return false;
        return moov < mdat;
    }
    expect(!index_is_first(""));
    expect(index_is_first("movflags=faststart"));
} @test

// ---- Metadata -----------------------------------------------------------------------------------------------------------

add_chapter :: (writer: *Media_Writer, id: int, start_seconds: int, end_seconds: int, title: string) {
    chapter := cast(*C.AVChapter) C.av_mallocz(size_of(C.AVChapter));
    chapter.* = .{ id = id, time_base = .{ num = 1, den = 1 }, start = start_seconds, end = end_seconds };
    C.av_dict_set(*chapter.metadata, "title", temp_c_string(title), 0);
    C.av_dynarray_add_nofree(*writer.format.chapters, *writer.chapter_count, chapter);
    writer.format.nb_chapters = cast(u32) writer.chapter_count;
}

// Remuxing with defaults used to lose the language of every track, the title of each, and the file's tags and chapters.
remuxing_keeps_metadata :: (t: *Test) {
    source_path, copy_path := temp_path("meta_source.mkv"), temp_path("meta_copy.mkv");
    defer file_delete(source_path);
    defer file_delete(copy_path);
    {
        writer, err := create_media(source_path);
        require(err.code == 0, err.message);
        defer close(*writer);
        video := add_video_stream(*writer, .{ codec = .MPEG4, width = 64, height = 48, quality = 2, frame_rate = .{ num = 10, den = 1 } });
        audio := add_audio_stream(*writer, .{ codec = .FLAC, sample_rate = 8000, channels = 2, sample_format = .S16 });
        expect(set_metadata(*writer, "title", "Movie").kind == .NONE);
        expect(set_metadata(video, "title", "Main video").kind == .NONE);
        expect(set_metadata(audio, "language", "fra").kind == .NONE);
        expect(set_metadata(audio, "title", "Commentary").kind == .NONE);
        audio.raw.disposition = C.AV_DISPOSITION_FORCED | C.AV_DISPOSITION_COMMENT;
        video.raw.sample_aspect_ratio = .{ num = 4, den = 3 };
        video.raw.codecpar.sample_aspect_ratio = video.raw.sample_aspect_ratio;
        add_chapter(*writer, 1, 0, 1, "One");
        add_chapter(*writer, 2, 1, 2, "Two");
        require(begin_writing(*writer).kind == .NONE);
        frame := flat_frame(64, 48, 100);
        defer close(*frame);
        for 1..20 expect(write_frame(*writer, video, frame).kind == .NONE);
        tone := alloc_audio_frame(16000, 8000, 2, .S16);
        defer close(*tone);
        expect(write_frame(*writer, audio, tone).kind == .NONE);
        require(finish_writing(*writer).kind == .NONE);
    }
    {
        media, err := open_media(source_path);
        require(err.code == 0, err.message);
        defer close(*media);
        writer, write_error := create_media(copy_path);
        require(write_error.code == 0, write_error.message);
        defer close(*writer);
        streams: [..] *Media_Output_Stream;
        streams.allocator = temp;
        for media.streams {
            stream, stream_error := add_copy_stream(*writer, it);
            require(stream_error.code == 0, stream_error.message);
            array_add(*streams, stream);
        }
        expect(copy_metadata(*writer, *media).kind == .NONE);
        require(begin_writing(*writer).kind == .NONE);
        for packet: packets(*media) expect(write_packet(*writer, streams[packet.stream_index], packet).kind == .NONE);
        require(finish_writing(*writer).kind == .NONE);
    }
    media, err := open_media(copy_path);
    require(err.code == 0, err.message);
    defer close(*media);
    expect_equal(metadata(*media, "title"), "Movie");
    found_title := false;
    for tag: metadata_tags(*media) if tag.key == "title" && tag.value == "Movie" found_title = true;
    expect(found_title);

    require_equal(media.streams.count, 2);
    video, audio := media.streams[best_stream(*media, .VIDEO)], media.streams[best_stream(*media, .AUDIO)];
    expect_equal(video.title, "Main video");
    expect_equal(video.sample_aspect_ratio.num, 4);
    expect_equal(video.sample_aspect_ratio.den, 3);
    expect_equal(audio.language, "fra");
    expect_equal(audio.title, "Commentary");
    expect_equal(metadata(audio, "language"), "fra");
    expect((audio.disposition & .FORCED) != 0);
    expect((audio.disposition & .COMMENT) != 0);
    expect((audio.disposition & .DEFAULT) == 0);
    expect_equal(channel_layout_name(audio), "stereo");
    expect_equal(channel_layout_name(video), "");
    tag_count := 0;
    for tag: metadata_tags(audio) if tag.key == "title" tag_count += 1;
    expect_equal(tag_count, 1);

    require_equal(media.chapters.count, 2);
    expect_equal(media.chapters[1].title, "Two");
    expect(abs(media.chapters[1].start_seconds - 1) < 0.001);
    expect(abs(media.chapters[1].end_seconds - 2) < 0.001);
} @test

// The flags are FFmpeg's numbers, so that the cast from its int works.
disposition_flags_match_ffmpeg :: (t: *Test) {
    expect_equal(cast(s32) Media_Disposition.FORCED, C.AV_DISPOSITION_FORCED);
    expect_equal(cast(s32) Media_Disposition.ATTACHED_PICTURE, C.AV_DISPOSITION_ATTACHED_PIC);
    expect_equal(cast(s32) Media_Disposition.HEARING_IMPAIRED, C.AV_DISPOSITION_HEARING_IMPAIRED);
    expect_equal(cast(s32) Media_Disposition.COMMENT, C.AV_DISPOSITION_COMMENT);
} @test

// The matrix for a turn of `degrees` counterclockwise, as FFmpeg's av_display_rotation_set defines it.
rotation_matrix :: (degrees: int) -> [9] s32 {
    sine, cosine: s32;
    if degrees == {
        case 0;   cosine = 65536;
        case 90;  sine = 65536;
        case 180; cosine = -65536;
        case 270; sine = -65536;
    }
    return .[cosine, -sine, 0, sine, cosine, 0, 0, 0, 1 << 30];
}

// A phone held upright records this way. ffprobe reports `rotation=90` for the first file, which shows turned 270 clockwise.
rotation_comes_from_the_display_matrix :: (t: *Test) {
    Case :: struct { counterclockwise: int; clockwise: int; }
    CASES :: Case.[.{ 90, 270 }, .{ 270, 90 }, .{ 180, 180 }];
    for CASES {
        path := temp_path("rotated.mp4");
        defer file_delete(path);
        {
            writer, err := create_media(path);
            require(err.code == 0, err.message);
            defer close(*writer);
            stream := add_video_stream(*writer, .{ codec = .MPEG4, width = 64, height = 48, quality = 2 });
            data := C.av_packet_side_data_new(*stream.raw.codecpar.coded_side_data, *stream.raw.codecpar.nb_coded_side_data, .AV_PKT_DATA_DISPLAYMATRIX, 36, 0);
            require(data != null);
            matrix := rotation_matrix(it.counterclockwise);
            memcpy(data.data, matrix.data, 36);
            require(begin_writing(*writer).kind == .NONE);
            frame := flat_frame(64, 48, 100);
            defer close(*frame);
            expect(write_frame(*writer, stream, frame).kind == .NONE);
            require(finish_writing(*writer).kind == .NONE);
        }
        media, err := open_media(path);
        require(err.code == 0, err.message);
        defer close(*media);
        expect_equal(media.streams[0].rotation_degrees, it.clockwise);
    }
} @test

// ---- Callbacks ----------------------------------------------------------------------------------------------------------

Fake_Source :: struct {
    bytes: string;
    position: int;
    reads: int;
    stop_after := -1;
    wrong_context: int;
}

CALLBACK_MARK: u8;

source_read :: (user_data: *void, into: [] u8) -> int {
    source := cast(*Fake_Source) user_data;
    if context.logger_data != *CALLBACK_MARK source.wrong_context += 1;
    if source.stop_after >= 0 && source.reads >= source.stop_after return -1;
    count := min(into.count, source.bytes.count - source.position);
    memcpy(into.data, source.bytes.data + source.position, count);
    source.position += count;
    source.reads += 1;
    return count;
}

source_seek :: (user_data: *void, offset: s64, from: Media_Seek_From) -> s64 {
    source := cast(*Fake_Source) user_data;
    base := 0;
    if from == .CURRENT base = source.position;
    else if from == .END base = source.bytes.count;
    if base + offset < 0 || base + offset > source.bytes.count return -1;
    source.position = base + offset;
    return source.position;
}

sink_write :: (user_data: *void, data: [] u8) -> int {
    out := cast(*[..] u8) user_data;
    for data array_add(out, it);
    return data.count;
}

sink_refuse :: (user_data: *void, data: [] u8) -> int {
    return -1;
}

callbacks_read_and_write_media :: (t: *Test) {
    context.logger_data = *CALLBACK_MARK;
    path := temp_path("callback_source.mkv");
    defer file_delete(path);
    require(write_ffv1_file(path));
    bytes := read_entire_file(path);
    defer free(bytes);

    // Forward only, through a callback, to a callback.
    source := Fake_Source.{ bytes = bytes };
    media, err := open_media_stream(source_read, null, *source);
    require(err.code == 0, err.message);
    defer close(*media);
    expect_equal(media.streams.count, 1);
    expect(media.streams[0].codec_id == .FFV1);

    out: [..] u8;
    defer array_free(out);
    writer, write_error := create_media_stream("matroska", sink_write, null, *out);
    require(write_error.code == 0, write_error.message);
    defer close(*writer);
    stream, stream_error := add_copy_stream(*writer, media.streams[0]);
    require(stream_error.code == 0, stream_error.message);
    require(begin_writing(*writer).kind == .NONE);
    for packet: packets(*media) expect(write_packet(*writer, stream, packet).kind == .NONE);
    require(finish_writing(*writer).kind == .NONE);
    expect(source.reads > 0);
    expect(out.count > 0);
    expect_equal(source.wrong_context, 0);

    // What came out decodes to what went in, this time with seeking.
    written := Fake_Source.{ bytes = to_string(out.data, out.count) };
    again, again_error := open_media_stream(source_read, source_seek, *written);
    require(again_error.code == 0, again_error.message);
    defer close(*again);
    count := 0;
    for frame: video_frames(*again) {
        expect_equal(wrong_pixels(frame, count), 0);
        count += 1;
    }
    expect_equal(count, FRAMES);
    frame, frame_error := frame_at(*again, 0, 0.5);
    require(frame_error.code == 0, frame_error.message);
    expect_equal(wrong_pixels(frame, 15), 0);
} @test

callbacks_cancel_by_failing :: (t: *Test) {
    context.logger_data = *CALLBACK_MARK;
    path := temp_path("callback_cancel.mkv");
    defer file_delete(path);
    require(write_ffv1_file(path));
    bytes := read_entire_file(path);
    defer free(bytes);

    at_once := Fake_Source.{ bytes = bytes, stop_after = 0 };
    failed, open_error := open_media_stream(source_read, null, *at_once);
    defer close(*failed);
    expect(open_error.kind == .CANCELLED, error_text(open_error));
    expect(failed.format == null);

    // A small buffer's worth at a time, so that it stops in the middle.
    slow_read :: (user_data: *void, into: [] u8) -> int {
        smaller := into;
        smaller.count = min(into.count, 512);
        return source_read(user_data, smaller);
    }
    midway := Fake_Source.{ bytes = bytes };
    media, err := open_media_stream(slow_read, null, *midway);
    require(err.code == 0, err.message);
    defer close(*media);
    midway.stop_after = midway.reads + 1;
    count := 0;
    for video_frames(*media) count += 1;
    expect(count < FRAMES, tprint("% frames", count));
    expect(media.last_error.kind == .CANCELLED, error_text(media.last_error));

    writer, write_error := create_media_stream("matroska", sink_refuse);
    require(write_error.code == 0, write_error.message);
    defer close(*writer);
    stream := add_video_stream(*writer, .{ codec = .FFV1, width = 16, height = 16 });
    begin_error := begin_writing(*writer);
    frame := flat_frame(16, 16, 100);
    defer close(*frame);
    // Output is buffered, so the failure comes at the first write that needs room.
    write_result := begin_error;
    for 1..200 {
        if write_result.kind break;
        write_result = write_frame(*writer, stream, frame);
    }
    if !write_result.kind write_result = finish_writing(*writer);
    expect(write_result.kind == .CANCELLED, error_text(write_result));

    _, no_read := open_media_stream(null);
    expect(no_read.kind == .INVALID_ARGUMENT);
    _, no_write := create_media_stream("matroska", null);
    expect(no_write.kind == .INVALID_ARGUMENT);
    _, no_demuxer := open_media_stream(source_read, format_name = "no_such_format");
    expect(no_demuxer.kind == .NOT_FOUND);
} @test

// ---- Resampling and filtering -------------------------------------------------------------------------------------------

audio_frame_of_sine :: (samples: int, rate: int, channels: int, frequency: float64, first: int) -> Media_Frame {
    frame, _ := alloc_audio_frame(samples, rate, channels, .FLTP);
    for channel: 0..channels - 1 {
        values := audio_samples(frame, float32, channel);
        for * values it.* = cast(float32) sine_sample(first + it_index, frequency, cast(float64) rate, 0.5);
    }
    return frame;
}

// Broadcast recordings change format as they go. The new frames used to go through the old setup, at the wrong pitch.
resampler_follows_a_change_of_format :: (t: *Test) {
    OUT_RATE :: 16000;
    FREQUENCY :: 1000.0;
    resampler := make_resampler(OUT_RATE, 1, .FLT);
    defer close(*resampler);
    collected: [..] float32;
    defer array_free(collected);
    run :: (resampler: *Ffmpeg_Resampler, collected: *[..] float32, rate: int, channels: int) {
        for block: 0..19 {
            source := audio_frame_of_sine(rate / 20, rate, channels, FREQUENCY, block * (rate / 20));
            defer close(*source);
            out, err := resample_frame(resampler, source);
            require(err.code == 0, err.message);
            for audio_samples(out, float32) array_add(collected, it);
        }
    }
    run(*resampler, *collected, 48000, 2);
    split := collected.count;
    run(*resampler, *collected, 22050, 1);
    run(*resampler, *collected, 44100, 2);
    last, last_error := flush_resampler(*resampler);
    require(last_error.code == 0, last_error.message);
    for audio_samples(last, float32) array_add(*collected, it);

    // Three seconds of input is three seconds of output, give or take the filter's delay at each change.
    expect(abs(collected.count - 3 * OUT_RATE) < 200, tprint("% samples", collected.count));

    // 1 kHz crosses zero 2000 times a second in each part, which a wrong rate would not. Away from the joins.
    MIDDLE :: OUT_RATE / 2;
    part :: (from: int) -> [] float32 #expand {
        out: [] float32;
        out.data = collected.data + from;
        out.count = MIDDLE;
        return out;
    }
    expect(abs(zero_crossings(part(OUT_RATE / 4)) - 1000) < 20, tprint("first part %", zero_crossings(part(OUT_RATE / 4))));
    expect(abs(zero_crossings(part(OUT_RATE + OUT_RATE / 4)) - 1000) < 20, tprint("second part %", zero_crossings(part(OUT_RATE + OUT_RATE / 4))));
    expect(abs(zero_crossings(part(2 * OUT_RATE + OUT_RATE / 4)) - 1000) < 20, tprint("third part %", zero_crossings(part(2 * OUT_RATE + OUT_RATE / 4))));
    _ = split;
} @test

// Common filter expressions need the input's rate, which a frame doesn't carry.
filter_graph_knows_the_frame_rate :: (t: *Test) {
    source := flat_frame(16, 16, 100);
    defer close(*source);
    source.raw.time_base = .{ num = 1, den = 1000 };
    graph, err := make_filter_graph("setpts=N/FRAME_RATE/TB", source, frame_rate = .{ num = 10, den = 1 });
    require(err.code == 0, err.message);
    defer close(*graph);
    times: [..] float64;
    times.allocator = temp;
    for n: 0..3 {
        source.raw.pts = n * 777;
        for output: filtered_frames(*graph, source) array_add(*times, frame_seconds(output));
    }
    for output: drain_filter(*graph) array_add(*times, frame_seconds(output));
    require_equal(times.count, 4);
    for times expect(abs(it - it_index * 0.1) < 0.001, tprint("frame % at %", it_index, it));

    // A decoded frame's duration is enough.
    timed := flat_frame(16, 16, 100);
    defer close(*timed);
    timed.raw.time_base = .{ num = 1, den = 1000 };
    timed.raw.duration = 40;
    timed.raw.pts = 0;
    guessing, guess_error := make_filter_graph("fps=source_fps", timed);
    require(guess_error.code == 0, guess_error.message);
    defer close(*guessing);
    outputs := 0;
    for n: 0..24 {
        timed.raw.pts = n * 40;
        for filtered_frames(*guessing, timed) outputs += 1;
    }
    for drain_filter(*guessing) outputs += 1;
    expect_equal(outputs, 25);
} @test

// overlay and hstack are in the build, and need a graph with two inputs.
overlay_takes_two_video_inputs :: (t: *Test) {
    background := flat_frame(32, 32, 50);
    logo := flat_frame(8, 8, 200);
    defer close(*background);
    defer close(*logo);
    background.raw.pts = 0;
    logo.raw.pts = 0;
    background.raw.time_base = .{ num = 1, den = 25 };
    logo.raw.time_base = .{ num = 1, den = 25 };
    graph, err := make_filter_graph_inputs("[in0][in1]overlay=16:16:format=yuv420", Media_Frame.[background, logo]);
    require(err.code == 0, err.message);
    defer close(*graph);

    count := 0;
    check :: (output: Media_Frame) #expand {
        plane := video_plane(output, 0);
        expect_equal(plane.height, 32);
        expect_equal(plane_row(plane, 4)[4], 50);
        expect_equal(plane_row(plane, 20)[20], 200);
        `count += 1;
    }
    for output: filtered_frames(*graph, background, 0) check(output);
    for output: filtered_frames(*graph, logo, 1) check(output);
    for output: drain_filter(*graph) check(output);
    expect_equal(count, 1);
    expect(graph.last_error.kind == .NONE, error_text(graph.last_error));

    no_such_input := push_filter_frame(*graph, logo, 2);
    expect(no_such_input.kind == .INVALID_ARGUMENT, error_text(no_such_input));
    _, too_few := make_filter_graph_inputs("anull", .[]);
    expect(too_few.kind == .INVALID_ARGUMENT);
} @test

amix_adds_two_audio_inputs :: (t: *Test) {
    a, _ := alloc_audio_frame(1024, 8000, 1, .FLTP);
    b, _ := alloc_audio_frame(1024, 8000, 1, .FLTP);
    defer close(*a);
    defer close(*b);
    for * audio_samples(a, float32) it.* = 0.25;
    for * audio_samples(b, float32) it.* = 0.125;
    a.raw.pts = 0;
    b.raw.pts = 0;
    a.raw.time_base = .{ num = 1, den = 8000 };
    b.raw.time_base = .{ num = 1, den = 8000 };
    graph, err := make_filter_graph_inputs("[in0][in1]amix=inputs=2:normalize=0,aformat=sample_fmts=fltp", Media_Frame.[a, b]);
    require(err.code == 0, err.message);
    defer close(*graph);
    mixed: [..] float32;
    mixed.allocator = temp;
    collect :: (output: Media_Frame) #expand {
        for audio_samples(output, float32) array_add(*mixed, it);
    }
    for output: filtered_frames(*graph, a, 0) collect(output);
    for output: filtered_frames(*graph, b, 1) collect(output);
    for output: drain_filter(*graph) collect(output);
    expect_equal(mixed.count, 1024);
    for mixed expect(abs(it - 0.375) < 0.001, tprint("sample % is %", it_index, it));
    expect(graph.last_error.kind == .NONE, error_text(graph.last_error));
} @test
