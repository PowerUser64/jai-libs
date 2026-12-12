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
        if !assert_that(abs(cue.start_seconds - EXPECTED[count].start), less_than(0.001)) print("start of % is %\n", count, cue.start_seconds);
        if !assert_that(abs(cue.end_seconds - EXPECTED[count].end), less_than(0.001)) print("end of % is %\n", count, cue.end_seconds);
        expect_equal(cue.text, EXPECTED[count].text);
        count += 1;
    }
    expect_equal(count, 3);
    expect(media.last_error.kind == .NONE, error_text(media.last_error));
} @test

// A float32 holds steps of 1/256 s there: 36000.123 would be 36000.125.
subtitle_times_are_exact_after_ten_hours :: (t: *Test) {
    path := write_text("late.srt", "1\n10:00:00,123 --> 10:00:01,457\nLate\n\n");
    defer file_delete(path);
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    count := 0;
    for cue: subtitles(*media, 0) {
        if !assert_that(abs(cue.start_seconds - 36000.123), less_than(0.00001)) print("start of % is %\n", count, cue.start_seconds);
        if !assert_that(abs(cue.end_seconds - 36001.457), less_than(0.00001)) print("end of % is %\n", count, cue.end_seconds);
        count += 1;
    }
    expect_equal(count, 1);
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
    for n: 0..49 {
        frame, frame_error := frame_at(*media, stream, n / 25.0);
        require(frame_error.code == 0, frame_error.message);
        expect(abs(center_luma(frame) - luma_of_frame(n)) <= 2, tprint("frame % has luma %, not %", n, center_luma(frame), luma_of_frame(n)));
        if !assert_that(abs(frame_seconds(frame) - n / 25.0), less_than(0.001)) print("frame % is at %\n", n, frame_seconds(frame));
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
    if !assert_that(abs(media.start_seconds - 5), less_than(0.1)) print("start is %\n", media.start_seconds);
    stream := best_stream(*media, .VIDEO);

    for frame: frames(*media, stream) {
        if !assert_that(abs(frame_seconds(frame) - 5), less_than(0.1)) print("first frame is at %\n", frame_seconds(frame));
        if !assert_that(abs(position_seconds(*media, frame)), less_than(0.001)) print("first frame is at %\n", position_seconds(*media, frame));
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
    return ifx frame.sample_format != .NONE then cast(float64) frame.sample_rate / frame.nb_samples else 25.0;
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
    // A little before the cut, as the audio around it can be stored ahead of the keyframe there, and is otherwise missed.
    require(seek(*media, ifx clip then cut - 1 else cut).kind == .NONE);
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
    if !assert_that(abs(video_at - 4), less_than(0.1)) print("video at %\n", video_at);
    // Within the block FLAC cut the source into, of 1024 samples at 8 kHz, as this is whole frames from the source.
    if !assert_that(abs(audio_at - 4), less_than(0.13)) print("audio at %, video at %\n", audio_at, video_at);

    // A clip starts at zero, and has the time after the cut in it.
    copy_from(source_path, clip_path, 4, true);
    video_at, audio_at = first_times(clip_path);
    if !assert_that(abs(video_at), less_than(0.1)) print("video at %\n", video_at);
    if !assert_that(abs(audio_at), less_than(0.001)) print("audio at %\n", audio_at);
    clip, clip_error := open_media(clip_path);
    require(clip_error.code == 0, clip_error.message);
    defer close(*clip);
    if !assert_that(abs(clip.duration_seconds - 4), less_than(0.2)) print("clip is % s\n", clip.duration_seconds);
    first := next_frame(*clip, best_stream(*clip, .VIDEO));
    require(first.raw != null);
    expect(abs(center_luma(first) - luma_of_frame(100)) <= 2, tprint("clip starts with luma %", center_luma(first)));
} @test

// 3 s of 30 fps, into a stream at the default 25.
write_faster_video :: (path: string, late_frames: Media_Late_Frames) -> Ffmpeg_Error, dropped: int {
    writer, err := create_media(path);
    if err.kind return err, 0;
    defer close(*writer);
    stream, stream_error := add_video_stream(*writer, .{ codec = .MPEG4, width = 64, height = 48, quality = 2, late_frames = late_frames });
    if stream_error.kind return stream_error, 0;
    err = begin_writing(*writer);
    if err.kind return err, 0;
    for n: 0..89 {
        frame := flat_frame(64, 48, 100);
        defer close(*frame);
        frame.raw.pts = n;
        frame.raw.time_base = .{ num = 1, den = 30 };
        err = write_frame(*writer, stream, frame);
        if err.kind return err, stream.dropped_frames;
    }
    return finish_writing(*writer), stream.dropped_frames;
}

// Input faster than the stream used to run slow, then was dropped without a word: neither by default now.
faster_video_than_the_stream_is_an_error_unless_told :: (t: *Test) {
    path := temp_path("faster.mp4");
    defer file_delete(path);
    err, dropped := write_faster_video(path, .ERROR);
    expect(err.kind == .INVALID_ARGUMENT, error_text(err));
    expect(contains(err.message, "late_frames"), err.message);
    expect_equal(dropped, 0);

    // 25 of each 30 fit, as `ffmpeg -r 25` keeps, and the time stays right.
    err, dropped = write_faster_video(path, .DROP);
    require(err.kind == .NONE, error_text(err));
    expect_equal(dropped, 15);
    {
        media, open_error := open_media(path);
        require(open_error.code == 0, open_error.message);
        defer close(*media);
        if !assert_that(abs(media.duration_seconds - 3), less_than(0.05)) print("% s long\n", media.duration_seconds);
        count := 0;
        for video_frames(*media) count += 1;
        expect_equal(count, 75);
    }

    // Every frame is kept, and it runs long.
    err, dropped = write_faster_video(path, .NEXT_TICK);
    require(err.kind == .NONE, error_text(err));
    expect_equal(dropped, 0);
    media, open_error := open_media(path);
    require(open_error.code == 0, open_error.message);
    defer close(*media);
    if !assert_that(abs(media.duration_seconds - 90.0 / 25), less_than(0.05)) print("% s long\n", media.duration_seconds);
    count := 0;
    for video_frames(*media) count += 1;
    expect_equal(count, 90);
} @test

// The file twice, one frame held, and frames without timestamps: what a caller gets for each, losing nothing silently.
repeated_timestamps_never_lose_frames_silently :: (t: *Test) {
    source_path, path := temp_path("repeat_source.mkv"), temp_path("repeat.mkv");
    defer file_delete(source_path);
    defer file_delete(path);
    require(write_ffv1_file(source_path));

    feed_twice :: (source_path: string, path: string, late_frames: Media_Late_Frames) -> written: int, failure: Ffmpeg_Error {
        writer, err := create_media(path);
        if err.kind return 0, err;
        defer close(*writer);
        stream, stream_error := add_video_stream(*writer, .{ codec = .FFV1, width = WIDTH, height = HEIGHT, pixel_format = .YUV420P, frame_rate = .{ num = 30, den = 1 }, late_frames = late_frames });
        if stream_error.kind return 0, stream_error;
        err = begin_writing(*writer);
        if err.kind return 0, err;
        written := 0;
        for 1..2 {
            media, open_error := open_media(source_path);
            if open_error.kind return written, open_error;
            defer close(*media);
            for frame: video_frames(*media) {
                err = write_frame(*writer, stream, frame);
                if err.kind return written, err;
                written += 1;
            }
        }
        return written, finish_writing(*writer);
    }
    written, failure := feed_twice(source_path, path, .ERROR);
    expect_equal(written, FRAMES);
    expect(failure.kind == .INVALID_ARGUMENT, error_text(failure));

    written, failure = feed_twice(source_path, path, .NEXT_TICK);
    expect_equal(written, 2 * FRAMES);
    expect(failure.kind == .NONE, error_text(failure));
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    count := 0;
    for frame: video_frames(*media) {
        expect_equal(wrong_pixels(frame, count % FRAMES), 0);
        count += 1;
    }
    expect_equal(count, 2 * FRAMES);

    // No timestamps: each is the next, however often it's the same frame.
    {
        writer, write_error := create_media(path);
        require(write_error.code == 0, write_error.message);
        defer close(*writer);
        stream := add_video_stream(*writer, .{ codec = .FFV1, width = 16, height = 16 });
        require(begin_writing(*writer).kind == .NONE);
        frame := flat_frame(16, 16, 100);
        defer close(*frame);
        for 1..50 expect(write_frame(*writer, stream, frame).kind == .NONE);
        require(finish_writing(*writer).kind == .NONE);
    }
    held, held_error := open_media(path);
    require(held_error.code == 0, held_error.message);
    defer close(*held);
    count = 0;
    for video_frames(*held) count += 1;
    expect_equal(count, 50);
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
        if !assert_that(abs(frame_seconds(frame) - TIMES[count] / 1000.0), less_than(0.0015)) print("frame % at %\n", count, frame_seconds(frame));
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

// The image muxer's default is JPEG, which used to go into a file called .png. PNG is built now: see archive_features.jai.
image_with_no_encoder_says_so :: (t: *Test) {
    writer, err := create_media(temp_path("thumb.exr"));
    require(err.code == 0, err.message);
    defer close(*writer);
    _, stream_error := add_video_stream(*writer, .{ width = 16, height = 16 });
    expect(stream_error.kind == .NOT_FOUND, error_text(stream_error));
    expect(contains(stream_error.message, "exr"), stream_error.message);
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
    assert_that(abs(media.chapters[1].start_seconds - 1), less_than(0.001));
    assert_that(abs(media.chapters[1].end_seconds - 2), less_than(0.001));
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
    for times { if !assert_that(abs(it - it_index * 0.1), less_than(0.001)) print("frame % at %\n", it_index, it); }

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
    check :: (output: Media_Frame, count: *int) {
        plane := video_plane(output, 0);
        expect_equal(plane.height, 32);
        expect_equal(plane_row(plane, 4)[4], 50);
        expect_equal(plane_row(plane, 20)[20], 200);
        count.* += 1;
    }
    for output: filtered_frames(*graph, background, 0) check(output, *count);
    for output: filtered_frames(*graph, logo, 1) check(output, *count);
    for output: drain_filter(*graph) check(output, *count);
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
    for mixed { if !assert_that(abs(it - 0.375), less_than(0.001)) print("sample % is %\n", it_index, it); }
    expect(graph.last_error.kind == .NONE, error_text(graph.last_error));
} @test

// ---- What the verification of this file found ---------------------------------------------------------------------------

signature_of :: (frame: Media_Frame) -> u64 {
    hash: u64 = 14695981039346656037;
    add :: (hash: *u64, bytes: [] u8) {
        for bytes hash.* = (hash.* ^ it) * 1099511628211;
    }
    if frame.pixel_format != .NONE {
        for index: 0..3 {
            plane := video_plane(frame, index);
            if !plane.data continue;
            for y: 0..plane.height - 1 add(*hash, plane_row(plane, y));
        }
    } else {
        for channel: 0..frame.ch_layout.nb_channels - 1 {
            values := audio_samples(frame, float32, channel);
            add(*hash, .{ values.count * 4, cast(*u8) values.data });
        }
    }
    return hash;
}

// Every frame of a stream and what frame_at gives at its time should be the same.
expect_frame_at_matches_linear_decoding :: (path: string, stream_kind: Media_Kind, last_frames_to_skip := 0, first_frames_to_skip := 0) {
    Seen :: struct { seconds: float64; signature: u64; }
    seen: [..] Seen;
    seen.allocator = temp;
    media, err := open_media(path);
    if !expect(err.code == 0, err.message) return;
    defer close(*media);
    stream := best_stream(*media, stream_kind);
    if !expect(stream >= 0) return;
    last_signature: u64;
    for frame: frames(*media, stream) {
        // An MPEG decoder can give its last frame without a time.
        last_signature = signature_of(frame);
        if frame.pts != MEDIA_NO_TIMESTAMP array_add(*seen, .{ position_seconds(*media, frame), last_signature });
    }
    expect(seen.count > 10, tprint("% frames", seen.count));
    wrong := 0;
    for index: first_frames_to_skip..seen.count - 1 - last_frames_to_skip {
        frame, frame_error := frame_at(*media, stream, seen[index].seconds);
        if !expect(frame_error.code == 0, frame_error.message) return;
        if signature_of(frame) != seen[index].signature wrong += 1;
    }
    expect_equal(wrong, 0, tprint("frames of % that differ from decoding from the start", path));
    // Past the end is the last frame, settled the same.
    past_the_end, past_error := frame_at(*media, stream, seen[seen.count - 1].seconds + 1000);
    if !expect(past_error.code == 0, past_error.message) return;
    expect_equal(signature_of(past_the_end), last_signature);
    // In a different order, for what a previous query leaves behind.
    for index: 0..seen.count - 1 {
        at := seen[(index * 37) % seen.count];
        if ((index * 37) % seen.count) < first_frames_to_skip || ((index * 37) % seen.count) > seen.count - 1 - last_frames_to_skip continue;
        frame := frame_at(*media, stream, at.seconds);
        expect_equal(signature_of(frame), at.signature);
    }
}

// Picture content that a missing reference would show: it moves, so predicted frames are all different from each other.
moving_frame :: (n: int) -> Media_Frame {
    frame := flat_frame(64, 48, 100);
    plane := video_plane(frame, 0);
    for y: 0..plane.height - 1 {
        row := plane_row(plane, y);
        for x: 0..row.count - 1 row[x] = cast,trunc(u8) (40 + ((x + n) % 32) * 4 + ((y + n / 2) % 16) * 2);
    }
    frame.raw.pts = n;
    return frame;
}

// `-g 50` in MPEG-TS: a seek there lands by timestamps, usually not on a keyframe, and decoding from there is garbage.
frame_at_matches_linear_decoding_in_transport_streams :: (t: *Test) {
    path := temp_path("long_gop.ts");
    defer file_delete(path);
    {
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close(*writer);
        stream, stream_error := add_video_stream(*writer, .{ codec = .MPEG4, width = 64, height = 48, gop_size = 50, bit_rate = 400000, options = "bf=2:sc_threshold=1000000000" });
        require(stream_error.code == 0, stream_error.message);
        require(begin_writing(*writer).kind == .NONE);
        for n: 0..299 {
            frame := moving_frame(n);
            defer close(*frame);
            expect(write_frame(*writer, stream, frame).kind == .NONE);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    expect_frame_at_matches_linear_decoding(path, .VIDEO);
} @test

// AAC, starting on its own at a time, is a block off the file's: frame_at gets there from further back.
frame_at_matches_linear_decoding_for_lossy_audio :: (t: *Test) {
    path := temp_path("settling.m4a");
    defer file_delete(path);
    {
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close(*writer);
        stream, stream_error := add_audio_stream(*writer, .{ codec = .AAC, sample_rate = 44100, channels = 1 });
        require(stream_error.code == 0, stream_error.message);
        require(begin_writing(*writer).kind == .NONE);
        for block: 0..99 {
            frame := audio_frame_of_sine(1024, 44100, 1, 440 + block * 5.0, block * 1024);
            defer close(*frame);
            expect(write_frame(*writer, stream, frame).kind == .NONE);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    expect_frame_at_matches_linear_decoding(path, .AUDIO);
} @test

// FLAC's demuxer can't seek near its end, which is no reason to fail.
frame_at_goes_around_a_seek_that_fails :: (t: *Test) {
    path := temp_path("near_end.flac");
    defer file_delete(path);
    {
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close(*writer);
        stream, stream_error := add_audio_stream(*writer, .{ codec = .FLAC, sample_rate = 44100, channels = 1, sample_format = .S16 });
        require(stream_error.code == 0, stream_error.message);
        require(begin_writing(*writer).kind == .NONE);
        for block: 0..199 {
            frame, _ := alloc_audio_frame(4096, 44100, 1, .S16);
            defer close(*frame);
            for * audio_samples(frame, s16) it.* = cast,trunc(s16) (block * 100 + it_index);
            expect(write_frame(*writer, stream, frame).kind == .NONE);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    end := media.duration_seconds;
    last := frame_at(*media, 0, end + 1);
    require(last.raw != null);
    last_position := position_seconds(*media, last);
    wanted := end;
    while wanted > end - 1.0 {
        wanted -= 0.003;
        frame, frame_error := frame_at(*media, 0, wanted);
        require(frame_error.code == 0, tprint("at %: %", wanted, error_text(frame_error)));
        if wanted <= last_position assert_that(position_seconds(*media, frame), at_least(wanted - 0.001));
        if !assert_that(position_seconds(*media, frame), less_than(wanted + 4608.0 / 44100 + 0.001)) print("% for %\n", position_seconds(*media, frame), wanted);
    }
    _, not_a_time := frame_at(*media, 0, 0.0 / zero_for_nan);
    expect(not_a_time.kind == .INVALID_ARGUMENT, error_text(not_a_time));
} @test

zero_for_nan: float64 = 0;

frame_at_fails_clearly_when_an_input_cannot_go_back :: (t: *Test) {
    path := temp_path("unseekable.mkv");
    defer file_delete(path);
    {
        // Well beyond what the reader's buffer can go back over.
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close(*writer);
        stream := add_video_stream(*writer, .{ codec = .FFV1, width = 320, height = 240 });
        require(begin_writing(*writer).kind == .NONE);
        for 1..20 {
            frame := noisy_frame(320, 240);
            defer close(*frame);
            expect(write_frame(*writer, stream, frame).kind == .NONE);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    source := Fake_Source.{ bytes = read_entire_file(path,, temp) };
    context.logger_data = *CALLBACK_MARK;
    media, err := open_media_stream(source_read, null, *source);
    require(err.code == 0, err.message);
    defer close(*media);
    for frames(*media, 0) {}
    _, frame_error := frame_at(*media, 0, 0.1);
    expect(frame_error.kind != .NONE);
    expect(frame_error.kind == .END_OF_FILE, error_text(frame_error));
} @test

// The first sample of a clip is the one at the cut, by a ramp of known values, and video starts with the same offset. Against
// `ffmpeg -ss 3.01 -c:a flac`, 0.17 ms out, this is exact here. Matroska's timestamps are whole milliseconds, so other cuts
// can be out by up to 0.5 ms: 0.33 ms was measured on a file made by the CLI.
clip_audio_is_cut_to_the_sample :: (t: *Test) {
    source_path, clip_path := temp_path("ramp.mkv"), temp_path("ramp_clip.mkv");
    defer file_delete(source_path);
    defer file_delete(clip_path);
    RATE :: 48000;
    value_at :: (sample: int) -> s16 { return cast,no_check(s16) (sample % 30011); }
    {
        writer, err := create_media(source_path);
        require(err.code == 0, err.message);
        defer close(*writer);
        video := add_video_stream(*writer, .{ codec = .FFV1, width = 16, height = 16 });
        audio := add_audio_stream(*writer, .{ codec = .FLAC, sample_rate = RATE, channels = 2, sample_format = .S16 });
        require(begin_writing(*writer).kind == .NONE);
        for n: 0..149 {
            frame := flat_frame(16, 16, luma_of_frame(n));
            defer close(*frame);
            expect(write_frame(*writer, video, frame).kind == .NONE);
        }
        ramp, _ := alloc_audio_frame(RATE, RATE, 2, .S16);
        defer close(*ramp);
        for second: 0..5 {
            values := audio_samples(ramp, s16);
            for index: 0..RATE - 1 {
                values[index * 2] = value_at(second * RATE + index);
                values[index * 2 + 1] = value_at(second * RATE + index);
            }
            expect(make_writable(ramp).kind == .NONE);
            expect(write_frame(*writer, audio, ramp).kind == .NONE);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    for cut: float64.[3.01, 2.0] {
        {
            media, err := open_media(source_path);
            require(err.code == 0, err.message);
            defer close(*media);
            writer, write_error := create_media(clip_path);
            require(write_error.code == 0, write_error.message);
            defer close(*writer);
            writer.start_seconds = media.start_seconds + cut;
            video := add_video_stream(*writer, .{ codec = .FFV1, width = 16, height = 16 });
            audio := add_audio_stream(*writer, .{ codec = .FLAC, sample_rate = RATE, channels = 2, sample_format = .S16 });
            require(begin_writing(*writer).kind == .NONE);
            require(seek(*media, cut - 1).kind == .NONE);
            video_index := best_stream(*media, .VIDEO);
            audio_index := best_stream(*media, .AUDIO);
            for packet: packets(*media) {
                stream := ifx packet.stream_index == video_index then video else audio;
                for frame: decoded_frames(*media, packet) expect(write_frame(*writer, stream, frame).kind == .NONE);
            }
            for frame: drain_decoder(*media, video_index) expect(write_frame(*writer, video, frame).kind == .NONE);
            for frame: drain_decoder(*media, audio_index) expect(write_frame(*writer, audio, frame).kind == .NONE);
            require(finish_writing(*writer).kind == .NONE);
        }
        clip, err := open_media(clip_path);
        require(err.code == 0, err.message);
        defer close(*clip);
        for frame: audio_frames(*clip) {
            if !assert_that(abs(frame_seconds(frame)), less_than(0.001)) print("audio starts at %\n", frame_seconds(frame));
            first_sample := audio_samples(frame, s16)[0];
            wanted := cast(int) floor(cut * RATE + 0.5);
            expect(abs(cast(int) first_sample - value_at(wanted)) <= 1, tprint("first sample % at cut %, wanted %", first_sample, cut, value_at(wanted)));
            break;
        }
        samples := 0;
        {
            whole, whole_error := open_media(clip_path);
            require(whole_error.code == 0, whole_error.message);
            defer close(*whole);
            for frame: audio_frames(*whole) samples += frame.nb_samples;
        }
        expect(abs(samples - (6 * RATE - cast(int) floor(cut * RATE + 0.5))) <= 24, tprint("% samples after a cut at %", samples, cut));
        // The first frame at or after the cut, at its own distance from it.
        require(seek(*clip, 0).kind == .NONE);
        for frame: video_frames(*clip) {
            first_frame := cast(int) ceil(cut * 25 - 0.001);
            if !assert_that(abs(frame_seconds(frame) - (first_frame / 25.0 - cut)), less_than(0.021)) print("video starts at % for cut %\n", frame_seconds(frame), cut);
            break;
        }
        close(*clip);
    }
} @test

// Without this the README's copy loop runs off the end of its array on broadcast recordings.
streams_that_appear_later_are_left_out :: (t: *Test) {
    // Over 5 MB of noise, which is as far as opening a file reads to find its streams.
    FIRST_PART_FRAMES :: 200;
    first_path, second_path := temp_path("first.ts"), temp_path("second.ts");
    defer file_delete(first_path);
    defer file_delete(second_path);
    {
        writer, err := create_media(first_path);
        require(err.code == 0, err.message);
        defer close(*writer);
        video := add_video_stream(*writer, .{ codec = .MPEG4, width = 320, height = 240, quality = 1, gop_size = 1 });
        require(begin_writing(*writer).kind == .NONE);
        for n: 0..FIRST_PART_FRAMES - 1 {
            frame := noisy_frame(320, 240);
            defer close(*frame);
            frame.raw.pts = n;
            expect(write_frame(*writer, video, frame).kind == .NONE);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    {
        // A new version of the table of streams, with audio in it.
        writer, err := create_media(second_path, options = "tables_version=1");
        require(err.code == 0, err.message);
        defer close(*writer);
        video := add_video_stream(*writer, .{ codec = .MPEG4, width = 320, height = 240, quality = 1, gop_size = 1 });
        audio := add_audio_stream(*writer, .{ codec = .MP2, sample_rate = 48000, channels = 2 });
        begin_error := begin_writing(*writer);
        require(begin_error.kind == .NONE, error_text(begin_error));
        for n: 0..49 {
            frame := noisy_frame(320, 240);
            defer close(*frame);
            frame.raw.pts = FIRST_PART_FRAMES + n;
            expect(write_frame(*writer, video, frame).kind == .NONE);
        }
        tone := audio_frame_of_sine(48000, 48000, 2, 440, 0);
        defer close(*tone);
        expect(write_frame(*writer, audio, tone).kind == .NONE);
        require(finish_writing(*writer).kind == .NONE);
    }
    builder: String_Builder;
    append(*builder, read_entire_file(first_path,, temp));
    append(*builder, read_entire_file(second_path,, temp));
    joined := builder_to_string(*builder,, temp);

    // Forward only, as opening a file with seeking also reads its end, to find the duration, and would see the audio then.
    context.logger_data = *CALLBACK_MARK;
    source := Fake_Source.{ bytes = joined };
    media, err := open_media_stream(source_read, null, *source);
    require(err.code == 0, err.message);
    defer close(*media);
    expect_equal(media.streams.count, 1);
    packet_count := 0;
    for packet: packets(*media) {
        expect(packet.stream_index < media.streams.count, tprint("packet of stream %", packet.stream_index));
        packet_count += 1;
    }
    expect(media.format.nb_streams > 1, tprint("the second part's audio never appeared: % streams", media.format.nb_streams));
    expect(packet_count >= FIRST_PART_FRAMES, tprint("% packets", packet_count));
} @test

// JPEG is full range and most video limited: black at 16 has to become 0, as `ffmpeg` writes it, whatever the pixel format.
limited_range_video_into_jpeg_is_converted :: (t: *Test) {
    Case :: struct { limited: u8; full: int; }
    CASES :: Case.[.{ 16, 0 }, .{ 235, 255 }, .{ 126, 128 }];
    Format :: struct { format: Ffmpeg_Pixel_Format; tagged: bool; }
    FORMATS :: Format.[.{ .YUV420P, true }, .{ .YUV420P, false }, .{ .NONE, true }];
    for setup: FORMATS for CASES {
        path := temp_path("range.jpg");
        defer file_delete(path);
        {
            writer, err := create_media(path);
            require(err.code == 0, err.message);
            defer close(*writer);
            stream, stream_error := add_video_stream(*writer, .{ codec = .MJPEG, width = 32, height = 32, quality = 2, pixel_format = setup.format });
            require(stream_error.code == 0, stream_error.message);
            require(begin_writing(*writer).kind == .NONE);
            frame := flat_frame(32, 32, it.limited);
            defer close(*frame);
            if setup.tagged frame.raw.color_range = .MPEG;
            expect(write_frame(*writer, stream, frame).kind == .NONE);
            require(finish_writing(*writer).kind == .NONE);
        }
        media, err := open_media(path);
        require(err.code == 0, err.message);
        defer close(*media);
        for frame: video_frames(*media) {
            expect(frame.color_range == .JPEG || frame.pixel_format == .YUVJ420P, tprint("%", frame.color_range));
            expect(abs(center_luma(frame) - it.full) <= 1, tprint("% became % for %", it.limited, center_luma(frame), setup));
        }
    }

    // RGB has no range question on the way in, and the output still has to be full.
    for value: u8.[0, 255] {
        path := temp_path("rgb_range.jpg");
        defer file_delete(path);
        {
            writer, err := create_media(path);
            require(err.code == 0, err.message);
            defer close(*writer);
            stream := add_video_stream(*writer, .{ codec = .MJPEG, width = 32, height = 32, quality = 2, pixel_format = .YUV420P });
            require(begin_writing(*writer).kind == .NONE);
            frame := solid_rgb(32, 32, value, value, value);
            defer close(*frame);
            expect(write_frame(*writer, stream, frame).kind == .NONE);
            require(finish_writing(*writer).kind == .NONE);
        }
        media, err := open_media(path);
        require(err.code == 0, err.message);
        defer close(*media);
        for frame: video_frames(*media) expect(abs(center_luma(frame) - value) <= 1, tprint("% became %", value, center_luma(frame)));
    }

    // Full range into an encoder that's untagged, so read as limited, is the other way round.
    path := temp_path("range.mkv");
    defer file_delete(path);
    {
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close(*writer);
        stream := add_video_stream(*writer, .{ codec = .FFV1, width = 32, height = 32, pixel_format = .YUV420P });
        require(begin_writing(*writer).kind == .NONE);
        frame := flat_frame(32, 32, 255);
        defer close(*frame);
        frame.raw.color_range = .JPEG;
        expect(write_frame(*writer, stream, frame).kind == .NONE);
        require(finish_writing(*writer).kind == .NONE);
    }
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    for frame: video_frames(*media) expect(abs(center_luma(frame) - 235) <= 1, tprint("255 became %", center_luma(frame)));
} @test

// FFmpeg writes a literal brace in text as `\{` in ASS, and `{...}` is only an override when it isn't.
subtitles_keep_literal_braces :: (t: *Test) {
    path := write_text("braces.srt", "1\n00:00:01,000 --> 00:00:02,000\nHello {b}x\n\n");
    out_path := temp_path("braces_out.vtt");
    defer file_delete(path);
    defer file_delete(out_path);
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    writer, write_error := create_media(out_path);
    require(write_error.code == 0, write_error.message);
    defer close(*writer);
    stream := add_subtitle_stream(*writer, .WEBVTT);
    require(begin_writing(*writer).kind == .NONE);
    count := 0;
    for cue: subtitles(*media, 0) {
        expect_equal(cue.text, "Hello {b}x");
        expect(write_subtitle(*writer, stream, cue).kind == .NONE);
        count += 1;
    }
    expect_equal(count, 1);
    require(finish_writing(*writer).kind == .NONE);
    close(*writer);
    expect_equal(read_entire_file(out_path,, temp), "WEBVTT\n\n00:01.000 --> 00:02.000\nHello {b}x\n");
} @test

// A demuxer that buffers hands the cut-off end to the decoder, which complains. The reason is still the cancelling.
cancelling_flac_says_cancelled :: (t: *Test) {
    context.logger_data = *CALLBACK_MARK;
    path := temp_path("cancel.flac");
    defer file_delete(path);
    {
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close(*writer);
        stream := add_audio_stream(*writer, .{ codec = .FLAC, sample_rate = 44100, channels = 1, sample_format = .S16 });
        require(begin_writing(*writer).kind == .NONE);
        seed: u32 = 1;
        for block: 0..99 {
            frame, _ := alloc_audio_frame(4096, 44100, 1, .S16);
            defer close(*frame);
            for * audio_samples(frame, s16) {
                seed = seed * 1664525 + 1013904223;
                it.* = cast,trunc(s16) (seed >> 16);
            }
            expect(write_frame(*writer, stream, frame).kind == .NONE);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    bytes := read_entire_file(path,, temp);
    source := Fake_Source.{ bytes = bytes };
    reader :: (user_data: *void, into: [] u8) -> int {
        smaller := into;
        smaller.count = min(into.count, 4000);
        return source_read(user_data, smaller);
    }
    media, err := open_media_stream(reader, null, *source);
    require(err.code == 0, err.message);
    defer close(*media);
    source.stop_after = source.reads + 3;
    count := 0;
    for audio_frames(*media) count += 1;
    expect(count < 100, tprint("% frames", count));
    expect(media.last_error.kind == .CANCELLED, error_text(media.last_error));
} @test

// ---- Corners of the above --------------------------------------------------------------------------------------------

times_near_zero_and_before_it_give_the_first_frame :: (t: *Test) {
    path := temp_path("start.mp4");
    defer file_delete(path);
    require(write_numbered_video(path, 20, gop = 5));
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    for float64.[-5, 0, 0.0000001] {
        frame := frame_at(*media, 0, it);
        require(frame.raw != null);
        expect(abs(center_luma(frame) - luma_of_frame(0)) <= 2, tprint("at % got luma %", it, center_luma(frame)));
    }
} @test

// A cover is one picture, whatever time is asked for.
attached_picture_is_the_frame_at_any_time :: (t: *Test) {
    picture_path, path := temp_path("cover.jpg"), temp_path("song.m4a");
    defer file_delete(picture_path);
    defer file_delete(path);
    {
        writer, err := create_media(picture_path);
        require(err.code == 0, err.message);
        defer close(*writer);
        stream := add_video_stream(*writer, .{ codec = .MJPEG, width = 32, height = 32, quality = 2 });
        require(begin_writing(*writer).kind == .NONE);
        frame := flat_frame(32, 32, 200);
        defer close(*frame);
        expect(write_frame(*writer, stream, frame).kind == .NONE);
        require(finish_writing(*writer).kind == .NONE);
    }
    {
        picture, err := open_media(picture_path);
        require(err.code == 0, err.message);
        defer close(*picture);
        writer, write_error := create_media(path);
        require(write_error.code == 0, write_error.message);
        defer close(*writer);
        audio := add_audio_stream(*writer, .{ codec = .AAC, sample_rate = 8000, channels = 1 });
        cover, cover_error := add_copy_stream(*writer, picture.streams[0]);
        require(cover_error.code == 0, cover_error.message);
        cover.raw.disposition = C.AV_DISPOSITION_ATTACHED_PIC;
        require(begin_writing(*writer).kind == .NONE);
        for packet: packets(*picture) expect(write_packet(*writer, cover, packet).kind == .NONE);
        tone := audio_frame_of_sine(16000, 8000, 1, 440, 0);
        defer close(*tone);
        expect(write_frame(*writer, audio, tone).kind == .NONE);
        require(finish_writing(*writer).kind == .NONE);
    }
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    stream := best_stream(*media, .VIDEO);
    require(stream >= 0);
    expect((media.streams[stream].disposition & .ATTACHED_PICTURE) != 0);
    for float64.[0, 1, 1000] {
        frame, frame_error := frame_at(*media, stream, it);
        require(frame_error.code == 0, frame_error.message);
        expect_equal(frame.width, 32);
        expect(abs(center_luma(frame) - (200 - 16) * 255 / 219) <= 3, tprint("luma %", center_luma(frame)));
    }
} @test

// All frames undecodable: the decoder's complaint is the reason, not the end of the file.
frame_at_reports_why_nothing_decoded :: (t: *Test) {
    good_path, bad_path := temp_path("good.mkv"), temp_path("bad.mkv");
    defer file_delete(good_path);
    defer file_delete(bad_path);
    require(write_ffv1_file(good_path));
    {
        good, err := open_media(good_path);
        require(err.code == 0, err.message);
        defer close(*good);
        writer, write_error := create_media(bad_path);
        require(write_error.code == 0, write_error.message);
        defer close(*writer);
        stream := add_copy_stream(*writer, good.streams[0]);
        require(begin_writing(*writer).kind == .NONE);
        for packet: packets(*good) {
            memset(packet.data, 0xff, packet.size);
            expect(write_packet(*writer, stream, packet).kind == .NONE);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    media, err := open_media(bad_path);
    require(err.code == 0, err.message);
    defer close(*media);
    frame, frame_error := frame_at(*media, 0, 0.1);
    expect(frame.raw == null);
    expect(frame_error.kind == .INVALID_DATA, error_text(frame_error));
} @test

seek_counts_from_the_start_of_the_file :: (t: *Test) {
    path := temp_path("offset.mkv");
    defer file_delete(path);
    require(write_numbered_video(path, 100, gop = 10, first_tick = 125));
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    if !assert_that(abs(media.start_seconds - 5), less_than(0.05)) print("start %\n", media.start_seconds);
    require(seek(*media, 2).kind == .NONE);
    frame := next_frame(*media, 0);
    require(frame.raw != null);
    position := position_seconds(*media, frame);
    if !assert_that(position, greater_than(1.5)) || !assert_that(position, at_most(2.001)) print("landed at %\n", position);
} @test

// The encoder chooses its keyframes, whatever the source's frames were, and the caller's frame is left as it was.
write_frame_leaves_frame_types_to_the_encoder :: (t: *Test) {
    source_path, path := temp_path("gop5.mkv"), temp_path("gop_long.mkv");
    defer file_delete(source_path);
    defer file_delete(path);
    require(write_numbered_video(source_path, 40, gop = 5));
    {
        source, err := open_media(source_path);
        require(err.code == 0, err.message);
        defer close(*source);
        writer, write_error := create_media(path);
        require(write_error.code == 0, write_error.message);
        defer close(*writer);
        stream := add_video_stream(*writer, .{ codec = .MPEG4, width = 64, height = 48, gop_size = 1000, quality = 3, options = KEYFRAMES_BY_GOP });
        require(begin_writing(*writer).kind == .NONE);
        for frame: video_frames(*source) {
            frame.raw.quality = 7;
            type_before, pts_before := frame.pict_type, frame.pts;
            expect(write_frame(*writer, stream, frame).kind == .NONE);
            expect_equal(frame.raw.quality, 7);
            expect_equal(frame.pts, pts_before);
            expect(frame.pict_type == type_before);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    keyframes := 0;
    for packet: packets(*media) if is_keyframe(packet) keyframes += 1;
    expect_equal(keyframes, 1);
} @test

// A timestamp below zero is an encoder's priming, and mustn't drag the other streams later.
negative_audio_time_starts_at_zero :: (t: *Test) {
    path := temp_path("negative.mp4");
    defer file_delete(path);
    {
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close(*writer);
        video := add_video_stream(*writer, .{ codec = .MPEG4, width = 64, height = 48, quality = 2 });
        audio := add_audio_stream(*writer, .{ codec = .ALAC, sample_rate = 8000, channels = 1, sample_format = .S16P });
        require(begin_writing(*writer).kind == .NONE);
        tone, _ := alloc_audio_frame(8000, 8000, 1, .S16P);
        defer close(*tone);
        tone.raw.pts = -4000;
        tone.raw.time_base = .{ num = 1, den = 8000 };
        expect(write_frame(*writer, audio, tone).kind == .NONE);
        for n: 0..24 {
            frame := flat_frame(64, 48, 100);
            defer close(*frame);
            expect(write_frame(*writer, video, frame).kind == .NONE);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    if !assert_that(abs(media.start_seconds), less_than(0.001)) print("starts at %\n", media.start_seconds);
    samples := 0;
    for frame: audio_frames(*media) samples += frame.nb_samples;
    expect_equal(samples, 8000);
    require(seek(*media, 0).kind == .NONE);
    for frame: frames(*media, best_stream(*media, .VIDEO)) {
        if !assert_that(abs(frame_seconds(frame)), less_than(0.001)) print("video at %\n", frame_seconds(frame));
        break;
    }
} @test

// AC-3 only takes whole blocks of 1536, so what's short at the end is filled.
short_last_block_is_padded_for_encoders_that_need_it :: (t: *Test) {
    path := temp_path("short.ac3");
    defer file_delete(path);
    {
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close(*writer);
        stream, stream_error := add_audio_stream(*writer, .{ codec = .AC3, sample_rate = 48000, channels = 2 });
        require(stream_error.code == 0, stream_error.message);
        require(begin_writing(*writer).kind == .NONE);
        tone := audio_frame_of_sine(2000, 48000, 2, 440, 0);
        defer close(*tone);
        expect(write_frame(*writer, stream, tone).kind == .NONE);
        finish_error := finish_writing(*writer);
        expect(finish_error.kind == .NONE, error_text(finish_error));
    }
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    samples := 0;
    for frame: audio_frames(*media) samples += frame.nb_samples;
    expect_equal(samples, 2 * 1536);
} @test

// Copying a clip moves packets back by the cut, with their display and decode order kept to the tick.
copied_clip_moves_timestamps_back :: (t: *Test) {
    source_path, clip_path := temp_path("clip_source.mp4"), temp_path("clip.mp4");
    defer file_delete(source_path);
    defer file_delete(clip_path);
    require(write_numbered_video(source_path, 100, gop = 25, options = "bf=2:sc_threshold=1000000000"));
    CUT :: 2.0;
    Stamp :: struct { pts: s64; dts: s64; }
    original: [..] Stamp;
    original.allocator = temp;
    {
        media, err := open_media(source_path);
        require(err.code == 0, err.message);
        defer close(*media);
        writer, write_error := create_media(clip_path);
        require(write_error.code == 0, write_error.message);
        defer close(*writer);
        writer.start_seconds = media.start_seconds + CUT;
        stream := add_copy_stream(*writer, media.streams[0]);
        require(begin_writing(*writer).kind == .NONE);
        require(seek(*media, CUT).kind == .NONE);
        for packet: packets(*media) {
            array_add(*original, .{ packet.pts, packet.dts });
            result := write_packet(*writer, stream, packet);
            expect(result.kind == .NONE, error_text(result));
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    media, err := open_media(clip_path);
    require(err.code == 0, err.message);
    defer close(*media);
    if !assert_that(abs(media.duration_seconds - 2), less_than(0.1)) print("% s\n", media.duration_seconds);
    time_base := media.streams[0].time_base;
    index := 0;
    for packet: packets(*media) {
        require(index < original.count);
        // The source and the clip are both this muxer's, at this time base.
        if !assert_that(abs(to_seconds(packet.pts, time_base) - (to_seconds(original[index].pts, time_base) - CUT)), less_than(0.1)) print("pts of %\n", index);
        expect_equal(packet.pts - packet.dts, original[index].pts - original[index].dts);
        index += 1;
    }
    expect_equal(index, original.count);
} @test

// Chapters move with a clip, and those wholly before it go.
copied_chapters_follow_the_cut :: (t: *Test) {
    source_path, clip_path := temp_path("chapters.mkv"), temp_path("chapters_clip.mkv");
    defer file_delete(source_path);
    defer file_delete(clip_path);
    {
        writer, err := create_media(source_path);
        require(err.code == 0, err.message);
        defer close(*writer);
        stream := add_video_stream(*writer, .{ codec = .FFV1, width = 16, height = 16 });
        add_chapter(*writer, 1, 0, 1, "Gone");
        add_chapter(*writer, 2, 1, 2, "Straddles");
        add_chapter(*writer, 3, 2, 3, "Moves");
        require(begin_writing(*writer).kind == .NONE);
        frame := flat_frame(16, 16, 100);
        defer close(*frame);
        for 1..75 expect(write_frame(*writer, stream, frame).kind == .NONE);
        require(finish_writing(*writer).kind == .NONE);
    }
    {
        media, err := open_media(source_path);
        require(err.code == 0, err.message);
        defer close(*media);
        writer, write_error := create_media(clip_path);
        require(write_error.code == 0, write_error.message);
        defer close(*writer);
        stream := add_copy_stream(*writer, media.streams[0]);
        writer.start_seconds = 1.5;
        expect(copy_metadata(*writer, *media).kind == .NONE);
        require(begin_writing(*writer).kind == .NONE);
        require(seek(*media, 1.5).kind == .NONE);
        for packet: packets(*media) expect(write_packet(*writer, stream, packet).kind == .NONE);
        require(finish_writing(*writer).kind == .NONE);
    }
    media, err := open_media(clip_path);
    require(err.code == 0, err.message);
    defer close(*media);
    require(media.chapters.count == 2, tprint("% chapters", media.chapters.count));
    expect_equal(media.chapters[0].title, "Straddles");
    if !assert_that(abs(media.chapters[0].start_seconds), less_than(0.001)) print("%\n", media.chapters[0].start_seconds);
    if !assert_that(abs(media.chapters[0].end_seconds - 0.5), less_than(0.001)) print("%\n", media.chapters[0].end_seconds);
    expect_equal(media.chapters[1].title, "Moves");
    if !assert_that(abs(media.chapters[1].start_seconds - 0.5), less_than(0.001)) print("%\n", media.chapters[1].start_seconds);
    if !assert_that(abs(media.chapters[1].end_seconds - 1.5), less_than(0.001)) print("%\n", media.chapters[1].end_seconds);
} @test

ASS_TEXT :: #string END
[Script Info]
ScriptType: v4.00+

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,Arial,16,&Hffffff,&Hffffff,&H0,&H0,0,0,0,0,100,100,0,0,1,1,0,2,10,10,10,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,{\i1}One{\i0},\hcomma\Nnext
END

ass_styling_comes_out_of_the_text :: (t: *Test) {
    path := write_text("styled.ass", ASS_TEXT);
    defer file_delete(path);
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    count := 0;
    for cue: subtitles(*media, 0) {
        expect_equal(cue.text, "One, comma\nnext");
        count += 1;
    }
    expect_equal(count, 1);
} @test

// As FFmpeg's WebVTT decoder spells a brace in the text: an escape, then an empty override to keep it from being one.
webvtt_literal_braces_stay :: (t: *Test) {
    path := write_text("braces.vtt", "WEBVTT\n\n00:01.000 --> 00:02.000\nHello {b}x\n\n");
    defer file_delete(path);
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    count := 0;
    for cue: subtitles(*media, 0) {
        expect_equal(cue.text, "Hello {b}x");
        count += 1;
    }
    expect_equal(count, 1);
} @test

written_subtitles_follow_the_cut :: (t: *Test) {
    path := temp_path("cut.srt");
    defer file_delete(path);
    {
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close(*writer);
        stream := add_subtitle_stream(*writer, .SUBRIP);
        writer.start_seconds = 2;
        require(begin_writing(*writer).kind == .NONE);
        expect(write_subtitle(*writer, stream, .{ 0.5, 1, "Before" }).kind == .NONE);
        expect(write_subtitle(*writer, stream, .{ 1.5, 2.5, "Across" }).kind == .NONE);
        expect(write_subtitle(*writer, stream, .{ 3, 4, "After" }).kind == .NONE);
        require(finish_writing(*writer).kind == .NONE);
    }
    expect_equal(read_entire_file(path,, temp), "1\n00:00:00,000 --> 00:00:00,500\nAcross\n\n2\n00:00:01,000 --> 00:00:02,000\nAfter\n\n");
} @test

subtitles_iterator_takes_only_its_stream :: (t: *Test) {
    path := temp_path("mixed.mkv");
    defer file_delete(path);
    {
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close(*writer);
        video := add_video_stream(*writer, .{ codec = .FFV1, width = 16, height = 16 });
        text, text_error := add_subtitle_stream(*writer, .SUBRIP, "deu");
        require(text_error.code == 0, text_error.message);
        require(begin_writing(*writer).kind == .NONE);
        for n: 0..49 {
            frame := flat_frame(16, 16, 100);
            defer close(*frame);
            expect(write_frame(*writer, video, frame).kind == .NONE);
            if n == 10 expect(write_subtitle(*writer, text, .{ 0.4, 0.8, "Only one" }).kind == .NONE);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    for cue: subtitles(*media, best_stream(*media, .VIDEO)) expect(false, "a cue from a video stream");
    expect(media.last_error.kind == .INVALID_ARGUMENT, error_text(media.last_error));
    expect(contains(media.last_error.message, "ffmpeg.subtitles"), media.last_error.message);
    expect(seek(*media, 0).kind == .NONE);
    count := 0;
    for cue: subtitles(*media, best_stream(*media, .SUBTITLE)) {
        expect_equal(cue.text, "Only one");
        count += 1;
    }
    expect_equal(count, 1);
    expect(media.last_error.kind == .NONE, error_text(media.last_error));
} @test

// Opening an MP4 asks its size and goes on reading from where it was.
callback_seek_keeps_its_place_when_asked_the_size :: (t: *Test) {
    context.logger_data = *CALLBACK_MARK;
    path := temp_path("size.mkv");
    defer file_delete(path);
    {
        // Well beyond what the reader's buffer holds.
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close(*writer);
        stream := add_video_stream(*writer, .{ codec = .FFV1, width = 320, height = 240 });
        require(begin_writing(*writer).kind == .NONE);
        for 1..20 {
            frame := noisy_frame(320, 240);
            defer close(*frame);
            expect(write_frame(*writer, stream, frame).kind == .NONE);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    source := Fake_Source.{ bytes = read_entire_file(path,, temp) };
    media, err := open_media_stream(source_read, source_seek, *source);
    require(err.code == 0, err.message);
    defer close(*media);
    count := 0;
    for video_frames(*media) count += 1;
    expect_equal(count, 20);
    expect(media.last_error.kind == .NONE, error_text(media.last_error));

    // With `seek` given, going back works, far beyond what a forward-only reader could.
    frame, frame_error := frame_at(*media, 0, 0.1);
    require(frame_error.code == 0, frame_error.message);
    expect_equal(frame.width, 320);
} @test

Memory_Sink :: struct {
    bytes: [..] u8;
    position: int;
    wrong_context: int;
}

memory_sink_write :: (user_data: *void, data: [] u8) -> int {
    sink := cast(*Memory_Sink) user_data;
    if context.logger_data != *CALLBACK_MARK sink.wrong_context += 1;
    if sink.position + data.count > sink.bytes.count array_resize(*sink.bytes, sink.position + data.count);
    memcpy(sink.bytes.data + sink.position, data.data, data.count);
    sink.position += data.count;
    return data.count;
}

memory_sink_seek :: (user_data: *void, offset: s64, from: Media_Seek_From) -> s64 {
    sink := cast(*Memory_Sink) user_data;
    if context.logger_data != *CALLBACK_MARK sink.wrong_context += 1;
    base := 0;
    if from == .CURRENT base = sink.position;
    else if from == .END base = sink.bytes.count;
    if base + offset < 0 return -1;
    sink.position = base + offset;
    return sink.position;
}

callback_write_and_seek_run_under_the_callers_context :: (t: *Test) {
    context.logger_data = *CALLBACK_MARK;
    sink: Memory_Sink;
    defer array_free(sink.bytes);
    {
        writer, err := create_media_stream("mp4", memory_sink_write, memory_sink_seek, *sink);
        require(err.code == 0, err.message);
        defer close(*writer);
        stream := add_video_stream(*writer, .{ codec = .MPEG4, width = 64, height = 48, quality = 2 });
        require(begin_writing(*writer).kind == .NONE);
        for n: 0..9 {
            frame := flat_frame(64, 48, luma_of_frame(n));
            defer close(*frame);
            expect(write_frame(*writer, stream, frame).kind == .NONE);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    expect_equal(sink.wrong_context, 0);
    media, err := open_media_memory(sink.bytes);
    require(err.code == 0, err.message);
    defer close(*media);
    count := 0;
    for video_frames(*media) count += 1;
    expect_equal(count, 10);
} @test

quality_out_of_range_is_refused :: (t: *Test) {
    writer, err := create_media(temp_path("bad_quality.mp4"));
    require(err.code == 0, err.message);
    defer close(*writer);
    for int.[-1, 256] {
        _, stream_error := add_video_stream(*writer, .{ codec = .MPEG4, width = 16, height = 16, quality = it });
        expect(stream_error.kind == .INVALID_ARGUMENT, error_text(stream_error));
    }
} @test

// One input of a graph can end, and the others go on.
finishing_one_filter_input_leaves_the_others :: (t: *Test) {
    a, _ := alloc_audio_frame(256, 8000, 1, .FLTP);
    defer close(*a);
    a.raw.pts = 0;
    a.raw.time_base = .{ num = 1, den = 8000 };
    graph, err := make_filter_graph_inputs("[in0][in1]amix=inputs=2", Media_Frame.[a, a]);
    require(err.code == 0, err.message);
    defer close(*graph);
    expect(finish_filter_input(*graph, 0).kind == .NONE);
    expect(push_filter_frame(*graph, a, 0).kind != .NONE);
    second := push_filter_frame(*graph, a, 1);
    expect(second.kind == .NONE, error_text(second));
    expect(finish_filter_input(*graph, 5).kind == .INVALID_ARGUMENT);
} @test

// The same rate and format, but fewer channels: the change is in the layout alone.
resampler_follows_a_change_of_channels_alone :: (t: *Test) {
    resampler := make_resampler(8000, 1, .FLT);
    defer close(*resampler);
    stereo, _ := alloc_audio_frame(4000, 8000, 2, .FLTP);
    defer close(*stereo);
    for * audio_samples(stereo, float32, 0) it.* = 0.5;
    for * audio_samples(stereo, float32, 1) it.* = 0.5;
    out, err := resample_frame(*resampler, stereo);
    require(err.code == 0, err.message);
    mono, _ := alloc_audio_frame(4000, 8000, 1, .FLTP);
    defer close(*mono);
    for * audio_samples(mono, float32) it.* = 0.25;
    out, err = resample_frame(*resampler, mono);
    require(err.code == 0, err.message);
    values := audio_samples(out, float32);
    require(values.count >= 3000, tprint("% samples", values.count));
    // One channel to one needs no mixing, so it comes through as it is.
    if !assert_that(abs(values[values.count - 1] - 0.25), less_than(0.001)) print("%\n", values[values.count - 1]);
} @test

resampled_samples_of :: (rate: int) -> int {
    resampler := make_resampler(16000, 1, .FLT);
    defer close(*resampler);
    source := audio_frame_of_sine(rate, rate, 1, 440, 0);
    defer close(*source);
    out := resample_frame(*resampler, source);
    total := out.nb_samples;
    last := flush_resampler(*resampler);
    return total + last.nb_samples;
}

// What a resampler holds from before a change comes out with the change, as much as with a flush at the end.
resampler_keeps_the_tail_at_a_change :: (t: *Test) {
    expected := resampled_samples_of(48000) + resampled_samples_of(44100);
    resampler := make_resampler(16000, 1, .FLT);
    defer close(*resampler);
    first := audio_frame_of_sine(48000, 48000, 1, 440, 0);
    defer close(*first);
    second := audio_frame_of_sine(44100, 44100, 1, 440, 0);
    defer close(*second);
    out, err := resample_frame(*resampler, first);
    require(err.code == 0, err.message);
    total := out.nb_samples;
    out, err = resample_frame(*resampler, second);
    require(err.code == 0, err.message);
    total += out.nb_samples;
    out, err = flush_resampler(*resampler);
    require(err.code == 0, err.message);
    total += out.nb_samples;
    expect(abs(total - expected) <= 1, tprint("% samples, and % separately", total, expected));
} @test

// Muxed packets with nothing in them come back, and the decoder must not take one for the end of its stream.
empty_packets_from_a_file_are_skipped :: (t: *Test) {
    source_path, path := temp_path("no_empty.nut"), temp_path("with_empty.nut");
    defer file_delete(source_path);
    defer file_delete(path);
    require(write_ffv1_file(source_path));
    {
        media, err := open_media(source_path);
        require(err.code == 0, err.message);
        defer close(*media);
        writer, write_error := create_media(path);
        require(write_error.code == 0, write_error.message);
        defer close(*writer);
        stream := add_copy_stream(*writer, media.streams[0]);
        require(begin_writing(*writer).kind == .NONE);
        index := 0;
        for packet: packets(*media) {
            pts, duration := packet.pts, packet.duration;
            expect(write_packet(*writer, stream, packet).kind == .NONE);
            if index == 10 {
                empty := C.av_packet_alloc();
                defer C.av_packet_free(*empty);
                require(C.av_new_packet(empty, 0) == 0);
                empty.pts = pts + duration / 2;
                empty.dts = empty.pts;
                empty.flags = C.AV_PKT_FLAG_KEY;
                expect(write_packet(*writer, stream, .{ empty }).kind == .NONE);
            }
            index += 1;
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close(*media);
    empties := 0;
    for packet: packets(*media) if packet.size == 0 empties += 1;
    expect_equal(empties, 1);
    require(seek(*media, 0).kind == .NONE);
    count := 0;
    for video_frames(*media) count += 1;
    expect_equal(count, FRAMES);
    expect(media.last_error.kind == .NONE, error_text(media.last_error));
} @test

// Bytes nothing can recognize, as the input of a raw format often are, go by the name given.
open_media_stream_uses_the_format_named :: (t: *Test) {
    context.logger_data = *CALLBACK_MARK;
    silence := NewArray(44100, u8,, temp);
    source := Fake_Source.{ bytes = xx silence };
    named, err := open_media_stream(source_read, null, *source, "s16le");
    require(err.code == 0, err.message);
    defer close(*named);
    expect_equal(named.container_name, "s16le");
    source = .{ bytes = xx silence };
    unnamed, unnamed_error := open_media_stream(source_read, null, *source);
    defer close(*unnamed);
    expect(unnamed_error.kind != .NONE);
} @test

// MPEG-PS has no index either, and pictures run across its packs, so a seek can land inside one and show nothing wrong.
frame_at_matches_linear_decoding_in_program_streams :: (t: *Test) {
    path := temp_path("program.mpg");
    defer file_delete(path);
    {
        writer, err := create_media(path, "mpeg");
        require(err.code == 0, err.message);
        defer close(*writer);
        stream, stream_error := add_video_stream(*writer, .{ codec = .MPEG1VIDEO, width = 320, height = 240, gop_size = 12, bit_rate = 1500000, options = "bf=2:sc_threshold=1000000000" });
        require(stream_error.code == 0, stream_error.message);
        require(begin_writing(*writer).kind == .NONE);
        for n: 0..199 {
            frame := flat_frame(320, 240, 100);
            defer close(*frame);
            plane := video_plane(frame, 0);
            for y: 0..plane.height - 1 {
                row := plane_row(plane, y);
                for x: 0..row.count - 1 row[x] = cast,trunc(u8) (40 + ((x * 3 + n * 5) % 64) * 2 + ((y + n) % 32) * 2);
            }
            frame.raw.pts = n;
            expect(write_frame(*writer, stream, frame).kind == .NONE);
        }
        require(finish_writing(*writer).kind == .NONE);
    }
    expect_frame_at_matches_linear_decoding(path, .VIDEO);
} @test
