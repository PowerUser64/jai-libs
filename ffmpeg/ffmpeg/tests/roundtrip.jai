// Encodes known media with the bindings, decodes it again, and compares counts, sizes and values.

lossless_video_round_trip :: (t: *Test) {
    path := temp_path("ffv1.mkv");
    defer file_delete(path);
    require(write_ffv1_file(path));

    media, err := open_media(path);
    require_equal(err.code, 0);
    defer close_media(*media);

    expect_equal(media.container_name, "matroska,webm");
    expect_equal(media.streams.count, 1);
    info := media.streams[0];
    expect(info.kind == .VIDEO);
    expect(info.codec_id == .FFV1);
    expect_equal(info.codec_name, "ffv1");
    expect_equal(info.width, WIDTH);
    expect_equal(info.height, HEIGHT);
    expect(info.pixel_format == .YUV420P);
    expect_equal(av_cmp_q(info.frame_rate, av_make_q(30, 1)), 0);
    expect_near(media.duration_seconds, 1.0, 0.04);

    count := 0;
    for frame: video_frames(*media) {
        expect_equal(frame.width, WIDTH);
        expect_equal(frame.height, HEIGHT);
        expect(frame_pixel_format(frame) == .YUV420P);
        expect_near(frame_seconds(frame), it_index / 30.0, 0.002);
        expect_equal(wrong_pixels(frame, it_index), 0);
        count += 1;
    }
    expect_equal(count, FRAMES);
    expect_equal(media.last_error.code, 0, media.last_error.message);
} @test

packets_iterate_and_break :: (t: *Test) {
    path := temp_path("packets.mkv");
    defer file_delete(path);
    require(write_ffv1_file(path));
    media, err := open_media(path);
    require_equal(err.code, 0);
    defer close_media(*media);

    packet_count := 0;
    for packet: packets(*media) {
        expect_equal(packet.stream_index, 0);
        expect(packet.size > 0);
        packet_count += 1;
    }
    expect_equal(packet_count, FRAMES);

    expect_equal(seek_media(*media, 0).code, 0);
    seen := 0;
    for frame: video_frames(*media) {
        seen += 1;
        if seen == 5 break;
    }
    expect_equal(seen, 5);
    expect_equal(wrong_pixels(media.frame, 4), 0);

    // `continue` must not end the loop or skip counting.
    expect_equal(seek_media(*media, 0).code, 0);
    last_index := -1;
    for frame: video_frames(*media) {
        last_index = it_index;
        if it_index % 2 continue;
    }
    expect_equal(last_index, FRAMES - 1);
} @test

seek_reaches_the_right_frame :: (t: *Test) {
    path := temp_path("seek.mkv");
    defer file_delete(path);
    require(write_ffv1_file(path));
    media, err := open_media(path);
    require_equal(err.code, 0);
    defer close_media(*media);
    for frame: video_frames(*media) {}

    // FFV1 at the default gop has a keyframe every 12 frames, so 0.5 s (frame 15) lands on frame 12.
    expect_equal(seek_media(*media, 0.5).code, 0);
    frame := next_frame(*media, 0);
    require_not_null(frame);
    expect_near(frame_seconds(frame), 12.0 / 30.0, 0.002);
    expect_equal(wrong_pixels(frame, 12), 0);
} @test

reading_from_memory :: (t: *Test) {
    path := temp_path("memory.mkv");
    defer file_delete(path);
    require(write_ffv1_file(path));
    bytes, ok := read_entire_file(path);
    require(ok);
    defer free(bytes);

    media, err := open_media_memory(cast([] u8) bytes);
    require(err.code == 0, err.message);
    defer close_media(*media);
    count := 0;
    for frame: video_frames(*media) {
        expect_equal(wrong_pixels(frame, it_index), 0);
        count += 1;
    }
    expect_equal(count, FRAMES);
} @test

bad_input_gives_readable_errors :: (t: *Test) {
    media, err := open_media("this/file/does/not/exist.mp4");
    defer close_media(*media);
    expect_equal(err.code, AVERROR_ENOENT);
    expect(contains(err.message, "this/file/does/not/exist.mp4"), err.message);
    expect(contains(err.message, "No such file or directory"), err.message);

    set_ffmpeg_log_level(.QUIET);
    defer set_ffmpeg_log_level(.INFO);
    garbage: [4096] u8;
    for * garbage it.* = cast,no_check(u8) (it_index * 31 + 7);
    in_memory, memory_error := open_media_memory(garbage);
    defer close_media(*in_memory);
    expect_equal(memory_error.code, AVERROR_INVALIDDATA);

    writer, writer_error := create_media("no-such-extension.notacontainer");
    defer close_media_writer(*writer);
    expect(writer_error.code != 0);
} @test

an_encoder_outside_the_build_is_a_clear_error :: (t: *Test) {
    path := temp_path("unused.mp4");
    writer, err := create_media(path);
    require_equal(err.code, 0);
    defer close_media_writer(*writer);
    _, stream_error := add_video_stream(*writer, .{encoder_name = "libx264", width = 16, height = 16});
    expect_equal(stream_error.code, AVERROR_ENCODER_NOT_FOUND);
    // h264 has a decoder in this build but no native encoder.
    _, h264_error := add_video_stream(*writer, .{codec = .H264, width = 16, height = 16});
    expect_equal(h264_error.code, AVERROR_ENCODER_NOT_FOUND);
    expect(contains(h264_error.message, "h264"), h264_error.message);
    // Without libx264, mp4's default video codec is mpeg4, which is built.
    default_stream, default_error := add_video_stream(*writer, .{width = 16, height = 16});
    expect_equal(default_error.code, 0, default_error.message);
    expect(default_stream.encoder.codec_id == .MPEG4);
} @test

// Lossy codecs: everything countable is exact, and pixels stay close to a smooth source.
lossy_mp4_with_video_and_audio :: (t: *Test) {
    path := temp_path("lossy.mp4");
    defer file_delete(path);
    RATE :: 48000;
    AUDIO_SECONDS :: 1;
    {
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close_media_writer(*writer);
        video, video_error := add_video_stream(*writer, .{codec = .MPEG4, width = WIDTH, height = HEIGHT, frame_rate = .{num = 30, den = 1}, bit_rate = 2000000});
        require(video_error.code == 0, video_error.message);
        audio, audio_error := add_audio_stream(*writer, .{codec = .AAC, sample_rate = RATE, channels = 2, bit_rate = 128000});
        require(audio_error.code == 0, audio_error.message);
        require(audio.encoder.sample_fmt == .FLTP);
        err = begin_writing(*writer);
        require(err.code == 0, err.message);

        frame, _ := alloc_video_frame(WIDTH, HEIGHT, .YUV420P);
        defer free_frame(*frame);
        for n: 0..FRAMES - 1 {
            // Smooth, unlike the pattern fill_yuv420 uses, so that a lossy codec can do well.
            C.av_frame_make_writable(frame);
            for plane_index: 0..2 {
                plane := video_plane(frame, plane_index);
                for y: 0..plane.height - 1 for x: 0..plane.row_bytes - 1 plane_row(plane, y)[x] = cast(u8) (40 + x + y + n);
            }
            frame.pts = n;
            err = write_frame(*writer, video, frame);
            require(err.code == 0, err.message);
        }
        // Irregular amounts of 1 kHz sine, as packed float, which write_frame must convert and rechunk.
        written := 0;
        while written < RATE * AUDIO_SECONDS {
            amount := cast(s32) min(137 + (written % 701), RATE * AUDIO_SECONDS - written);
            samples, sample_error := alloc_audio_frame(amount, RATE, 2, .FLT);
            require(sample_error.code == 0, sample_error.message);
            defer free_frame(*samples);
            values := audio_samples(samples, float32);
            require_equal(values.count, amount * 2);
            for n: 0..amount - 1 {
                value := cast(float32) sine_sample(written + n, 1000, RATE, 0.5);
                values[n * 2] = value;
                values[n * 2 + 1] = value;
            }
            err = write_frame(*writer, audio, samples);
            require(err.code == 0, err.message);
            written += amount;
        }
        err = finish_writing(*writer);
        require(err.code == 0, err.message);
    }

    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close_media(*media);
    expect_equal(media.streams.count, 2);
    video_index, audio_index := best_stream(*media, .VIDEO), best_stream(*media, .AUDIO);
    require(video_index >= 0 && audio_index >= 0);
    expect(media.streams[video_index].codec_id == .MPEG4);
    expect(media.streams[audio_index].codec_id == .AAC);
    expect_equal(media.streams[audio_index].sample_rate, RATE);
    expect_equal(media.streams[audio_index].channels, 2);

    video_count, sample_count, crossings := 0, 0, 0;
    previous: float32;
    decode :: (frame: *AVFrame, index: s32) #expand {
        if index == video_index {
            n := video_count;
            video_count += 1;
            plane := video_plane(frame, 0);
            total_error := 0;
            for y: 0..plane.height - 1 for x: 0..plane.row_bytes - 1 total_error += abs(cast(int) plane_row(plane, y)[x] - (40 + x + y + n));
            expect(total_error / (plane.height * plane.row_bytes) <= 4, tprint("frame % is off by % on average", n, total_error / (plane.height * plane.row_bytes)));
        } else {
            samples := audio_samples(frame, float32, 0);
            expect_equal(samples.count, frame.nb_samples);
            for samples {
                if (previous < 0) != (it < 0) crossings += 1;
                previous = it;
            }
            sample_count += samples.count;
        }
    }
    for packet: packets(*media) {
        index := packet.stream_index;
        for frame: decoded_frames(*media, packet) decode(frame, index);
    }
    for frame: decoded_frames(*media, null, video_index) decode(frame, video_index);
    for frame: decoded_frames(*media, null, audio_index) decode(frame, audio_index);
    expect_equal(media.last_error.code, 0, media.last_error.message);

    expect_equal(video_count, FRAMES);
    // AAC adds encoder delay and whole 1024-sample frames of padding, and mov's edit list takes the delay back off.
    expect(sample_count >= RATE * AUDIO_SECONDS, tprint("% samples", sample_count));
    expect(sample_count <= RATE * AUDIO_SECONDS + 2048, tprint("% samples", sample_count));
    // 1 kHz has two zero crossings per millisecond.
    expect(abs(crossings - 2000) <= 8, tprint("% crossings", crossings));
} @test

flac_keeps_every_sample :: (t: *Test) {
    path := temp_path("pattern.flac");
    defer file_delete(path);
    TOTAL :: 10000;
    RATE :: 44100;
    {
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close_media_writer(*writer);
        stream, stream_error := add_audio_stream(*writer, .{codec = .FLAC, sample_rate = RATE, channels = 2, sample_format = .S16});
        require(stream_error.code == 0, stream_error.message);
        err = begin_writing(*writer);
        require(err.code == 0, err.message);
        chunk, _ := alloc_audio_frame(TOTAL, RATE, 2, .S16);
        defer free_frame(*chunk);
        values := audio_samples(chunk, s16);
        for n: 0..TOTAL - 1 for c: 0..1 values[n * 2 + c] = pattern_sample(n, c);
        err = write_frame(*writer, stream, chunk);
        require(err.code == 0, err.message);
        err = finish_writing(*writer);
        require(err.code == 0, err.message);
    }

    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close_media(*media);
    expect_equal(media.streams[0].sample_rate, RATE);
    expect_equal(media.streams[0].channels, 2);
    position, wrong := 0, 0;
    for frame: audio_frames(*media) {
        values := audio_samples(frame, s16);
        require(values.count > 0);
        for n: 0..frame.nb_samples - 1 {
            for c: 0..1 if values[n * 2 + c] != pattern_sample(position, c) wrong += 1;
            position += 1;
        }
    }
    expect_equal(position, TOTAL);
    expect_equal(wrong, 0);

    // No video here: the loop doesn't run and the reason is kept.
    for frame: video_frames(*media) expect(false, "a FLAC file has no video");
    expect_equal(media.last_error.code, AVERROR_STREAM_NOT_FOUND);
} @test

// WAV is simple enough to check the file's bytes without going through FFmpeg's demuxer.
wav_bytes_are_correct_on_disk :: (t: *Test) {
    path := temp_path("pattern.wav");
    defer file_delete(path);
    TOTAL :: 3000;
    RATE :: 8000;
    {
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close_media_writer(*writer);
        stream, stream_error := add_audio_stream(*writer, .{codec = .PCM_S16LE, sample_rate = RATE, channels = 1, sample_format = .S16});
        require(stream_error.code == 0, stream_error.message);
        err = begin_writing(*writer);
        require(err.code == 0, err.message);
        chunk, _ := alloc_audio_frame(TOTAL, RATE, 1, .S16);
        defer free_frame(*chunk);
        values := audio_samples(chunk, s16);
        for n: 0..TOTAL - 1 values[n] = pattern_sample(n, 0);
        err = write_frame(*writer, stream, chunk);
        require(err.code == 0, err.message);
        err = finish_writing(*writer);
        require(err.code == 0, err.message);
    }

    bytes, ok := read_entire_file(path);
    require(ok);
    defer free(bytes);
    u32_at :: (s: string, at: int) -> u32 { return (cast(*u32) (s.data + at)).*; }
    u16_at :: (s: string, at: int) -> u16 { return (cast(*u16) (s.data + at)).*; }
    require(bytes.count > 44);
    expect_equal(slice(bytes, 0, 4), "RIFF");
    expect_equal(slice(bytes, 8, 4), "WAVE");
    expect_equal(u16_at(bytes, 20), 1);            // PCM
    expect_equal(u16_at(bytes, 22), 1);            // mono
    expect_equal(u32_at(bytes, 24), RATE);
    expect_equal(u16_at(bytes, 34), 16);           // bits per sample
    // Find the data chunk; muxers may add others before it.
    at := 12;
    while slice(bytes, at, 4) != "data" at += 8 + u32_at(bytes, at + 4);
    expect_equal(u32_at(bytes, at + 4), TOTAL * 2);
    wrong := 0;
    for n: 0..TOTAL - 1 if (cast(*s16) (bytes.data + at + 8 + n * 2)).* != pattern_sample(n, 0) wrong += 1;
    expect_equal(wrong, 0);
} @test

stream_copy_keeps_the_bits :: (t: *Test) {
    source_path := temp_path("copy_in.mkv");
    copy_path := temp_path("copy_out.nut");
    defer file_delete(source_path);
    defer file_delete(copy_path);
    require(write_ffv1_file(source_path));
    {
        media, err := open_media(source_path);
        require(err.code == 0, err.message);
        defer close_media(*media);
        writer, writer_error := create_media(copy_path);
        require(writer_error.code == 0, writer_error.message);
        defer close_media_writer(*writer);
        stream, stream_error := add_copy_stream(*writer, media.streams[0]);
        require(stream_error.code == 0, stream_error.message);
        err = begin_writing(*writer);
        require(err.code == 0, err.message);
        for packet: packets(*media) {
            err = write_packet(*writer, stream, packet);
            require(err.code == 0, err.message);
        }
        err = finish_writing(*writer);
        require(err.code == 0, err.message);
    }

    media, err := open_media(copy_path);
    require(err.code == 0, err.message);
    defer close_media(*media);
    expect_equal(media.container_name, "nut");
    count := 0;
    for frame: video_frames(*media) {
        expect_equal(wrong_pixels(frame, it_index), 0);
        count += 1;
    }
    expect_equal(count, FRAMES);
} @test

write_frame_converts_for_the_stream :: (t: *Test) {
    path := temp_path("converted.mkv");
    defer file_delete(path);
    {
        writer, err := create_media(path);
        require(err.code == 0, err.message);
        defer close_media_writer(*writer);
        stream, stream_error := add_video_stream(*writer, .{codec = .FFV1, width = 32, height = 32, pixel_format = .YUV420P});
        require(stream_error.code == 0, stream_error.message);
        err = begin_writing(*writer);
        require(err.code == 0, err.message);
        // Large, solid and in another format.
        rgb, _ := alloc_video_frame(100, 80, .RGB24);
        defer free_frame(*rgb);
        plane := video_plane(rgb, 0);
        for y: 0..plane.height - 1 memset(plane_row(plane, y).data, 255, plane.row_bytes);
        rgb.pts = AV_NOPTS_VALUE;
        for 1..3 {
            err = write_frame(*writer, stream, rgb);
            require(err.code == 0, err.message);
        }
        err = finish_writing(*writer);
        require(err.code == 0, err.message);
    }
    media, err := open_media(path);
    require(err.code == 0, err.message);
    defer close_media(*media);
    expect_equal(media.streams[0].width, 32);
    count := 0;
    for frame: video_frames(*media) {
        count += 1;
        // White in limited-range YUV.
        expect_equal(plane_row(video_plane(frame, 0), 10)[10], 235);
    }
    expect_equal(count, 3);
} @test
