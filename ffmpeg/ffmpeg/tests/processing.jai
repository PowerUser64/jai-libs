// Scaling, resampling and filters, on frames with values worked out by hand.

solid_rgb :: (width: s32, height: s32, r: u8, g: u8, b: u8) -> *AVFrame {
    frame, _ := alloc_video_frame(width, height, .RGB24);
    plane := video_plane(frame, 0);
    for y: 0..plane.height - 1 {
        row := plane_row(plane, y);
        for x: 0..width - 1 {
            row[x * 3] = r;
            row[x * 3 + 1] = g;
            row[x * 3 + 2] = b;
        }
    }
    return frame;
}

// The BT.601 limited-range values every video textbook lists for these colors.
rgb_to_yuv_matches_bt601 :: (t: *Test) {
    Case :: struct { r: u8; g: u8; b: u8; y: u8; u: u8; v: u8; }
    CASES :: Case.[
        .{0, 0, 0, 16, 128, 128},
        .{255, 255, 255, 235, 128, 128},
        .{255, 0, 0, 81, 90, 240},
        .{0, 255, 0, 145, 54, 34},
        .{0, 0, 255, 41, 240, 110},
    ];
    scaler := make_scaler(32, 32, .YUV420P);
    defer close_scaler(*scaler);
    for c: CASES {
        source := solid_rgb(32, 32, c.r, c.g, c.b);
        defer free_frame(*source);
        out, err := scale_frame(*scaler, source);
        require(err.code == 0, err.message);
        expect(abs(cast(int) plane_row(video_plane(out, 0), 16)[16] - c.y) <= 1, tprint("Y of % %", c, plane_row(video_plane(out, 0), 16)[16]));
        expect(abs(cast(int) plane_row(video_plane(out, 1), 8)[8] - c.u) <= 1, tprint("U of % %", c, plane_row(video_plane(out, 1), 8)[8]));
        expect(abs(cast(int) plane_row(video_plane(out, 2), 8)[8] - c.v) <= 1, tprint("V of % %", c, plane_row(video_plane(out, 2), 8)[8]));
    }
} @test

scaling_changes_size_and_keeps_values :: (t: *Test) {
    source, _ := alloc_video_frame(16, 16, .GRAY8);
    defer free_frame(*source);
    plane := video_plane(source, 0);
    // Left half 50, right half 200.
    for y: 0..15 for x: 0..15 plane_row(plane, y)[x] = cast(u8) (ifx x < 8 then 50 else 200);
    source.pts = 1234;

    scaler := make_scaler(64, 32, .GRAY8, .POINT);
    defer close_scaler(*scaler);
    out, err := scale_frame(*scaler, source);
    require(err.code == 0, err.message);
    expect_equal(out.width, 64);
    expect_equal(out.height, 32);
    expect_equal(out.pts, 1234);
    result := video_plane(out, 0);
    expect_equal(result.height, 32);
    expect_equal(result.row_bytes, 64);
    for y: 0..31 {
        expect_equal(plane_row(result, y)[4], 50);
        expect_equal(plane_row(result, y)[59], 200);
    }

    // A source of another size goes through the same scaler.
    other, _ := alloc_video_frame(32, 8, .GRAY8);
    defer free_frame(*other);
    other_plane := video_plane(other, 0);
    for y: 0..7 memset(plane_row(other_plane, y).data, 77, 32);
    again, again_error := scale_frame(*scaler, other);
    require(again_error.code == 0, again_error.message);
    expect_equal(plane_row(video_plane(again, 0), 20)[30], 77);
} @test

// One gray or colored YUV pixel to RGB, with and without the range and colorspace tags of the source.
yuv_to_rgb :: (y: u8, u: u8, v: u8, range: C.AVColorRange, space: C.AVColorSpace) -> r: int, g: int, b: int {
    source, _ := alloc_video_frame(16, 16, .YUV444P);
    defer free_frame(*source);
    source.color_range = range;
    source.colorspace = space;
    planes := Video_Plane.[video_plane(source, 0), video_plane(source, 1), video_plane(source, 2)];
    values := u8.[y, u, v];
    for plane, index: planes for row: 0..15 memset(plane_row(plane, row).data, values[index], 16);
    scaler := make_scaler(16, 16, .RGB24);
    defer close_scaler(*scaler);
    out, err := scale_frame(*scaler, source);
    expect_equal(err.code, 0, err.message);
    pixel := plane_row(video_plane(out, 0), 8);
    return pixel[24], pixel[25], pixel[26];
}

scaler_honors_source_range_and_colorspace :: (t: *Test) {
    // Limited range: (128 - 16) * 255 / 219 = 130. Full range: 128 stays 128.
    r, g, b := yuv_to_rgb(128, 128, 128, .AVCOL_RANGE_MPEG, .AVCOL_SPC_BT470BG);
    expect(abs(r - 130) <= 1 && abs(g - 130) <= 1 && abs(b - 130) <= 1, tprint("% % %", r, g, b));
    r, g, b = yuv_to_rgb(128, 128, 128, .AVCOL_RANGE_JPEG, .AVCOL_SPC_BT470BG);
    expect(abs(r - 128) <= 1 && abs(g - 128) <= 1 && abs(b - 128) <= 1, tprint("% % %", r, g, b));
    // Red in BT.709 limited range has these values. BT.601's matrix gives R = 1.164 * 47 + 1.596 * 112 = 233.
    r, g, b = yuv_to_rgb(63, 102, 240, .AVCOL_RANGE_MPEG, .AVCOL_SPC_BT709);
    expect(r >= 252 && g <= 3 && b <= 3, tprint("% % %", r, g, b));
    r, g, b = yuv_to_rgb(63, 102, 240, .AVCOL_RANGE_MPEG, .AVCOL_SPC_BT470BG);
    expect(abs(r - 233) <= 2, tprint("% % %", r, g, b));
} @test

video_plane_sizes :: (t: *Test) {
    // Odd sizes round chroma up.
    frame, err := alloc_video_frame(33, 17, .YUV420P);
    require(err.code == 0, err.message);
    defer free_frame(*frame);
    expect_equal(video_plane(frame, 0).row_bytes, 33);
    expect_equal(video_plane(frame, 0).height, 17);
    expect_equal(video_plane(frame, 1).row_bytes, 17);
    expect_equal(video_plane(frame, 1).height, 9);
    expect_equal(video_plane(frame, 2).height, 9);
    expect_null(video_plane(frame, 3).data);

    rgb, rgb_error := alloc_video_frame(10, 10, .RGB24);
    require(rgb_error.code == 0, rgb_error.message);
    defer free_frame(*rgb);
    expect_equal(video_plane(rgb, 0).row_bytes, 30);
    expect_null(video_plane(rgb, 1).data);
} @test

sample_format_conversion_values :: (t: *Test) {
    source, _ := alloc_audio_frame(4, 48000, 2, .FLTP);
    defer free_frame(*source);
    left, right := audio_samples(source, float32, 0), audio_samples(source, float32, 1);
    expect_equal(left.count, 4);
    left[0], left[1], left[2], left[3] = 0.5, -0.5, 0.25, 0;
    right[0], right[1], right[2], right[3] = 1.0 / 32768, 0, -1, 0.125;
    // Mismatched requests give nothing rather than garbage.
    expect_equal(audio_samples(source, s16).count, 0);
    expect_equal(audio_samples(source, float32, 2).count, 0);

    resampler := make_resampler(48000, 2, .S16);
    defer close_resampler(*resampler);
    out, err := resample_frame(*resampler, source);
    require(err.code == 0, err.message);
    expect_equal(out.nb_samples, 4);
    values := audio_samples(out, s16);
    require_equal(values.count, 8);
    // x * 32768, interleaved.
    want := s16.[16384, 1, -16384, 0, 8192, -32768, 0, 4096];
    for want expect_equal(values[it_index], it);
} @test

resampling_changes_rate_and_keeps_pitch :: (t: *Test) {
    IN_RATE :: 48000;
    OUT_RATE :: 16000;
    TOTAL :: 48000;
    source, _ := alloc_audio_frame(TOTAL, IN_RATE, 1, .FLT);
    defer free_frame(*source);
    values := audio_samples(source, float32);
    for * values it.* = cast(float32) sine_sample(it_index, 440, IN_RATE, 0.8);

    resampler := make_resampler(OUT_RATE, 1, .FLT);
    defer close_resampler(*resampler);

    collected: [..] float32;
    defer array_free(collected);
    out, err := resample_frame(*resampler, source);
    require(err.code == 0, err.message);
    expect_equal(out.pts, 0);
    expect_equal(out.time_base.den, OUT_RATE);
    array_add(*collected, ..audio_samples(out, float32));
    rest, rest_error := resample_frame(*resampler, null);
    require(rest_error.code == 0, rest_error.message);
    array_add(*collected, ..audio_samples(rest, float32));

    expect(abs(collected.count - 16000) <= 32, tprint("% samples", collected.count));
    // 440 Hz for one second crosses zero 880 times, near enough with filter ends trimmed.
    expect(abs(zero_crossings(collected) - 880) <= 4, tprint("% crossings", zero_crossings(collected)));
    // Amplitude stays near 0.8 in the middle of the signal.
    peak: float32;
    for 4000..12000 peak = max(peak, abs(collected[it]));
    expect_near(peak, 0.8, 0.02);
} @test

channel_mix_to_mono :: (t: *Test) {
    source, _ := alloc_audio_frame(1000, 8000, 2, .FLTP);
    defer free_frame(*source);
    for * audio_samples(source, float32, 0) it.* = 0.5;
    for * audio_samples(source, float32, 1) it.* = 0.5;
    resampler := make_resampler(8000, 1, .FLT);
    defer close_resampler(*resampler);
    out, err := resample_frame(*resampler, source);
    require(err.code == 0, err.message);
    values := audio_samples(out, float32);
    require_equal(out.ch_layout.nb_channels, 1);
    require(values.count > 100);
    // Default rematrixing mixes stereo to mono with a scale that keeps it from clipping.
    expect(values[100] > 0.3 && values[100] <= 0.75, tprint("got %", values[100]));
} @test

video_filter_flips :: (t: *Test) {
    source, _ := alloc_video_frame(WIDTH, HEIGHT, .YUV420P);
    defer free_frame(*source);
    fill_yuv420(source, 0);
    source.pts = 0;
    source.time_base = av_make_q(1, 25);

    graph, err := make_filter_graph("hflip", source);
    require(err.code == 0, err.message);
    defer close_filter_graph(*graph);
    count := 0;
    for output: filtered_frames(*graph, source) {
        expect_equal(output.width, WIDTH);
        expect_equal(output.height, HEIGHT);
        expect_equal(output.time_base.den, 25);
        plane := video_plane(output, 0);
        wrong := 0;
        for y: 0..HEIGHT - 1 for x: 0..WIDTH - 1 if plane_row(plane, y)[x] != luma_at(WIDTH - 1 - x, y, 0) wrong += 1;
        expect_equal(wrong, 0);
        count += 1;
    }
    for output: filtered_frames(*graph, null) count += 1;
    expect_equal(count, 1);
    expect_equal(graph.last_error.code, 0, graph.last_error.message);
} @test

video_filter_chain_changes_size :: (t: *Test) {
    source, _ := alloc_video_frame(WIDTH, HEIGHT, .YUV420P);
    defer free_frame(*source);
    fill_yuv420(source, 0);
    graph, err := make_filter_graph("crop=20:10:0:0,format=gray", source);
    require(err.code == 0, err.message);
    defer close_filter_graph(*graph);
    count := 0;
    for output: filtered_frames(*graph, source) {
        expect_equal(output.width, 20);
        expect_equal(output.height, 10);
        expect(frame_pixel_format(output) == .GRAY8);
        count += 1;
    }
    expect_equal(count, 1);
} @test

audio_filter_scales_volume :: (t: *Test) {
    source, _ := alloc_audio_frame(256, 8000, 1, .FLTP);
    defer free_frame(*source);
    for * audio_samples(source, float32, 0) it.* = 0.8;
    source.pts = 0;
    source.time_base = av_make_q(1, 8000);

    graph, err := make_filter_graph("volume=0.5", source);
    require(err.code == 0, err.message);
    defer close_filter_graph(*graph);
    total := 0;
    for output: filtered_frames(*graph, source) {
        values := audio_samples(output, float32, 0);
        for values expect_near(it, 0.4, 0.001);
        total += values.count;
    }
    for output: filtered_frames(*graph, null) total += output.nb_samples;
    expect_equal(total, 256);
} @test

bad_filter_description_is_an_error :: (t: *Test) {
    set_ffmpeg_log_level(.QUIET);
    defer set_ffmpeg_log_level(.INFO);
    source, _ := alloc_video_frame(16, 16, .YUV420P);
    defer free_frame(*source);
    graph, err := make_filter_graph("nosuchfilter=1", source);
    defer close_filter_graph(*graph);
    expect(err.code != 0);
    expect(contains(err.message, "nosuchfilter"), err.message);
} @test
