// Macros, errors, enums, logging and what the build contains. Values are from FFmpeg's headers and documentation.

error_codes_match_c_macros :: (t: *Test) {
    expect_equal(C.MKTAG(#char "a", #char "b", #char "c", #char "d"), 0x64636261);
    expect_equal(C.AVERROR_EOF, -541478725); // -C.MKTAG('E','O','F',' ')
    expect_equal(C.AVERROR_INVALIDDATA, -1094995529);
    expect_equal(C.AVERROR_BUG, -558323010);
    expect_equal(C.AVERROR_DECODER_NOT_FOUND, -1128613112);
    expect_equal(C.AVERROR_EXPERIMENTAL, -733130664);
    expect_equal(C.AVERROR(22), -22);
    expect_equal(C.AVUNERROR(-22), 22);
} @test

errors_have_readable_text :: (t: *Test) {
    expect_equal(C.av_err2str(C.AVERROR_EOF), "End of file");
    expect_equal(C.av_err2str(C.AVERROR_INVALIDDATA), "Invalid data found when processing input");
    expect_equal(C.av_err2str(C.AVERROR_DECODER_NOT_FOUND), "Decoder not found");
    expect_equal(C.av_err2str(C.AVERROR_EINVAL), "Invalid argument");
    expect_equal(C.av_err2str(C.AVERROR_ENOENT), "No such file or directory");

    ok := to_ffmpeg_error(0);
    expect_equal(ok.code, 0);
    expect_equal(ok.message, "");
    expect_equal(to_ffmpeg_error(5, "doing").code, 0);
    failed := to_ffmpeg_error(C.AVERROR_EOF, "reading");
    expect_equal(failed.code, C.AVERROR_EOF);
    expect_equal(failed.message, "reading: End of file");
} @test

// EAGAIN differs by OS, so this asks the library itself: a fresh decoder has no frame to give yet.
eagain_constant_matches_the_library :: (t: *Test) {
    codec := C.avcodec_find_decoder(.RAWVIDEO);
    require_not_null(codec);
    decoder := C.avcodec_alloc_context3(codec);
    defer C.avcodec_free_context(*decoder);
    decoder.width = 16;
    decoder.height = 16;
    decoder.pix_fmt = .GRAY8;
    require_equal(C.avcodec_open2(decoder, codec, null), 0);
    frame := C.av_frame_alloc();
    defer C.av_frame_free(*frame);
    expect_equal(C.avcodec_receive_frame(decoder, frame), C.AVERROR_EAGAIN);
} @test

negative_enum_values :: (t: *Test) {
    expect_equal(cast(s32) Ffmpeg_Pixel_Format.NONE, -1);
    expect_equal(cast(s32) Ffmpeg_Sample_Format.NONE, -1);
    expect_equal(cast(s32) C.AVMediaType.UNKNOWN, -1);
    expect_equal(cast(s32) Ffmpeg_Pixel_Format.YUV420P, 0);
    expect_equal(cast(s32) C.AVMediaType.AUDIO, 1);
    expect_equal(cast(s32) C.AVDiscard.AVDISCARD_NONE, -16);
    expect_equal(pixel_format_name(.YUV420P), "yuv420p");
    expect_equal(pixel_format_name(.NONE), "none");
    expect_equal(sample_format_name(.FLTP), "fltp");
    expect_equal(sample_format_name(.NONE), "none");
    expect_equal(C.AV_NOPTS_VALUE, S64_MIN);
    // The library reports the -1 value through a real call.
    expect(C.av_get_pix_fmt("no such format") == Ffmpeg_Pixel_Format.NONE);
    expect(C.av_get_sample_fmt("no such format") == Ffmpeg_Sample_Format.NONE);
} @test

native_endian_aliases :: (t: *Test) {
    expect(C.av_get_pix_fmt("rgb32") == C.AV_PIX_FMT_RGB32);
    expect(C.av_get_pix_fmt("bgr32") == C.AV_PIX_FMT_BGR32);
    expect(C.av_get_pix_fmt("gray16") == C.AV_PIX_FMT_GRAY16);
    expect(C.av_get_pix_fmt("yuv420p10") == C.AV_PIX_FMT_YUV420P10);
} @test

rationals :: (t: *Test) {
    expect_near(C.av_q2d(C.av_make_q(1, 4)), 0.25, 0.0);
    q := C.av_inv_q(C.av_make_q(1, 25));
    expect_equal(q.num, 25);
    expect_equal(q.den, 1);
    expect_equal(C.av_cmp_q(C.av_make_q(1, 2), C.av_make_q(2, 4)), 0);
    expect_equal(C.av_cmp_q(C.av_make_q(1, 3), C.av_make_q(1, 2)), -1);
    expect_equal(C.av_cmp_q(C.av_make_q(3, 4), C.av_make_q(1, 2)), 1);
    // Struct by value through the C ABI.
    expect_equal(C.av_rescale_q(100, C.av_make_q(1, 25), C.av_make_q(1, 1000)), 4000);
    expect_near(to_seconds(90000, C.av_make_q(1, 90000)), 1.0, 0.0);
    expect_near(to_seconds(MEDIA_NO_TIMESTAMP, C.av_make_q(1, 90000)), 0.0, 0.0);
} @test

build_is_lgpl_with_the_documented_components :: (t: *Test) {
    expect_equal(ffmpeg_version(), "9.1");
    expect_equal(ffmpeg_license(), "LGPL version 2.1 or later");
    expect(!contains(ffmpeg_configuration(), "--enable-gpl"));
    expect(!contains(ffmpeg_configuration(), "--enable-nonfree"));
    for string.["h264", "hevc", "vp9", "aac", "mp3", "opus", "flac"] expect(ffmpeg_has_decoder(it), it);
    for string.["mpeg4", "mjpeg", "ffv1", "aac", "flac"] expect(ffmpeg_has_encoder(it), it);
    expect(!ffmpeg_has_encoder("libx264"));
    expect(ffmpeg_decoder_names(,, temp).count >= 50);
    expect(ffmpeg_encoder_names(,, temp).count >= 40);
    expect(array_find(ffmpeg_muxer_names(,, temp), "mp4"));
    expect(array_find(ffmpeg_demuxer_names(,, temp), "matroska,webm"));
} @test

// ---- Logging. These go through the real va_list callback path. -------------------------------------------------

captured_level: Ffmpeg_Log_Level;

captured_count: s32;
captured_text: [256] u8;
captured_length: s32;

capture_log :: (level: Ffmpeg_Log_Level, component: string, message: string) {
    captured_level = level;
    captured_count += 1;
    captured_length = cast(s32) min(message.count, captured_text.count);
    memcpy(captured_text.data, message.data, captured_length);
}

captured :: () -> string {
    return to_string(captured_text.data, captured_length);
}

log_handler_formats_varargs :: (t: *Test) {
    set_ffmpeg_log_handler(capture_log);
    defer reset_ffmpeg_log_handler();
    set_ffmpeg_log_level(.INFO);

    captured_count = 0;
    C.av_log(null, C.AV_LOG_WARNING, "value %d and %s and %.2f\n", cast(s32) 42, "text".data, 1.5);
    expect_equal(captured_count, 1);
    expect_equal(captured(), "value 42 and text and 1.50");
    expect(captured_level == .WARNING);

    // A long list goes to the stack part of the va_list on every ABI.
    C.av_log(null, C.AV_LOG_ERROR, "%d %d %d %d %d %d %d %d %d %d", cast(s32) 1, cast(s32) 2, cast(s32) 3, cast(s32) 4, cast(s32) 5, cast(s32) 6, cast(s32) 7, cast(s32) 8, cast(s32) 9, cast(s32) 10);
    expect_equal(captured(), "1 2 3 4 5 6 7 8 9 10");

    // Above the level: not delivered.
    captured_count = 0;
    set_ffmpeg_log_level(.ERROR);
    C.av_log(null, C.AV_LOG_INFO, "quiet\n");
    expect_equal(captured_count, 0);
    set_ffmpeg_log_level(.INFO);
} @test

log_handler_sees_library_messages :: (t: *Test) {
    set_ffmpeg_log_handler(capture_log);
    defer reset_ffmpeg_log_handler();
    set_ffmpeg_log_level(.TRACE);
    defer set_ffmpeg_log_level(.INFO);
    captured_count = 0;
    // A trace-level run of the real code: opening any file logs from inside libavformat.
    path := temp_path("log.mkv");
    write_ffv1_file(path);
    defer file_delete(path);
    expect(captured_count > 0);
} @test
