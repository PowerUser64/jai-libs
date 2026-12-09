// The module's promises about memory, cleanup, misuse and names: what a native Jai library would promise.

// A program may use these generic names: the module's are `Ffmpeg_Resampler` and so on, and its `C` is private, so
// neither silently resolves to another binding's, as they did by import order. A program declaring them would prove
// nothing, since the program's own wins, so these ask whether the import brings them. `C`: compile_fail/plain_import_has_no_c.jai.
#assert !#exists(Resampler) && !#exists(Scaler);

generic_names_stay_the_programs :: (t: *Test) {
    expect(size_of(Ffmpeg_Resampler) > 8);
} @test

// Counts what goes through one allocator, on top of the default one.
Counts :: struct {
    allocations: int;
    frees: int;
    live: int;
}

counting :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    counts := cast(*Counts) data;
    if mode == .ALLOCATE {
        counts.allocations += 1;
        counts.live += 1;
    } else if mode == .RESIZE {
        if !old_memory {
            counts.allocations += 1;
            counts.live += 1;
        }
    } else if mode == .FREE && old_memory {
        counts.frees += 1;
        counts.live -= 1;
    }
    return context.default_allocator.proc(mode, size, old_size, old_memory, context.default_allocator.data);
}

counted :: (counts: *Counts) -> Allocator {
    return .{ counting, counts };
}

expect_all_returned :: (opened: Counts, other: Counts, what: string) {
    expect(opened.allocations > 0, tprint("%: expected its bookkeeping to come from the allocator it was opened under", what));
    expect_equal(opened.live, 0, tprint("% left memory live", what));
    expect_equal(other.allocations, 0, tprint("% allocated under the other allocator", what));
    expect_equal(other.frees, 0, tprint("% freed under the other allocator", what));
}

// Was: `Default_Allocator received an invalid pointer`, or A's memory given to B.
media_closes_under_the_allocator_that_opened_it :: (t: *Test) {
    path := temp_path("allocator_media.mkv");
    defer file_delete(path);
    require(write_ffv1_file(path));

    a, b: Counts;
    media, err := open_media(path,, counted(*a));
    require(err.kind == .NONE, err.message);
    for frame: video_frames(*media,, counted(*b)) {}
    close(*media,, counted(*b));
    expect_all_returned(a, b, "open_media");
} @test

memory_media_closes_under_the_allocator_that_opened_it :: (t: *Test) {
    path := temp_path("allocator_memory.mkv");
    defer file_delete(path);
    require(write_ffv1_file(path));
    bytes, ok := read_entire_file(path);
    require(ok);
    defer free(bytes);

    a, b: Counts;
    media, err := open_media_memory(cast([] u8) bytes,, counted(*a));
    require(err.kind == .NONE, err.message);
    close(*media,, counted(*b));
    expect_all_returned(a, b, "open_media_memory");

    // A failed open leaves nothing behind, under the allocator it ran under.
    set_ffmpeg_log_level(.QUIET);
    defer set_ffmpeg_log_level(.INFO);
    garbage: [64] u8;
    c: Counts;
    failed, failed_error := open_media_memory(garbage,, counted(*c));
    expect(failed_error.kind != .NONE);
    close(*failed);
    expect_equal(c.live, 0);
} @test

// A writer's streams are added after it's created, perhaps under another allocator, and were then freed under a third.
writer_closes_under_the_allocator_that_created_it :: (t: *Test) {
    source_path := temp_path("allocator_source.mkv");
    path := temp_path("allocator_writer.mkv");
    defer file_delete(source_path);
    defer file_delete(path);
    require(write_ffv1_file(source_path));
    source, source_error := open_media(source_path);
    require(source_error.kind == .NONE, source_error.message);
    defer close(*source);

    a, b, c: Counts;
    writer, err := create_media(path,, counted(*a));
    require(err.kind == .NONE, err.message);
    video, video_error := add_video_stream(*writer, .{ codec = .FFV1, width = WIDTH, height = HEIGHT, pixel_format = .YUV420P },, counted(*b));
    require(video_error.kind == .NONE, video_error.message);
    audio, audio_error := add_audio_stream(*writer, .{ codec = .FLAC, sample_rate = 8000, channels = 1 },, counted(*b));
    require(audio_error.kind == .NONE, audio_error.message);
    copied, copied_error := add_copy_stream(*writer, source.streams[0],, counted(*b));
    require(copied_error.kind == .NONE, copied_error.message);
    require(begin_writing(*writer,, counted(*b)).kind == .NONE);

    // A frame of another size and format brings in the stream's scaler, and one of another format its resampler.
    picture := alloc_video_frame(100, 80, .RGB24);
    defer close(*picture);
    picture.pts = MEDIA_NO_TIMESTAMP;
    err = write_frame(*writer, video, picture,, counted(*b));
    expect(err.kind == .NONE, err.message);
    sound := alloc_audio_frame(4096, 8000, 2, .FLTP);
    defer close(*sound);
    err = write_frame(*writer, audio, sound,, counted(*b));
    expect(err.kind == .NONE, err.message);

    err = finish_writing(*writer,, counted(*b));
    expect(err.kind == .NONE, err.message);
    close(*writer,, counted(*c));

    expect_all_returned(a, b, "create_media");
    expect_equal(c.allocations, 0);
    expect_equal(c.frees, 0);
} @test

// These keep nothing of the wrapper's: all their memory is FFmpeg's, so no allocator is involved in closing them.
processors_keep_no_wrapper_memory :: (t: *Test) {
    a, b: Counts;
    picture := alloc_video_frame(16, 16, .RGB24);
    defer close(*picture);
    sound := alloc_audio_frame(256, 8000, 2, .FLTP);
    defer close(*sound);

    {
        push_allocator(counted(*a));
        scaler := make_scaler(8, 8, .GRAY8);
        _, scale_error := scale_frame(*scaler, picture);
        expect(scale_error.kind == .NONE, scale_error.message);
        resampler := make_resampler(4000, 1, .S16);
        _, resample_error := resample_frame(*resampler, sound);
        expect(resample_error.kind == .NONE, resample_error.message);
        graph, graph_error := make_filter_graph("hflip", picture);
        expect(graph_error.kind == .NONE, graph_error.message);
        cloned := clone_frame(picture);
        {
            push_allocator(counted(*b));
            close(*scaler);
            close(*resampler);
            close(*graph);
            close(*cloned);
        }
    }
    expect_equal(a.allocations, 0);
    expect_equal(a.frees, 0);
    expect_equal(b.allocations, 0);
    expect_equal(b.frees, 0);
} @test

name_lists_come_from_the_context_allocator :: (t: *Test) {
    a, b: Counts;
    decoders := ffmpeg_decoder_names(,, counted(*a));
    encoders := ffmpeg_encoder_names(,, counted(*a));
    muxers := ffmpeg_muxer_names(,, counted(*a));
    demuxers := ffmpeg_demuxer_names(,, counted(*a));
    expect(a.allocations >= 4);
    expect(array_find(decoders, "h264"));
    expect(array_find(encoders, "ffv1"));
    expect(array_find(muxers, "mp4"));
    expect(array_find(demuxers, "matroska,webm"));
    {
        push_allocator(counted(*a));
        array_free(decoders);
        array_free(encoders);
        array_free(muxers);
        array_free(demuxers);
    }
    expect_equal(a.live, 0);

    // And `,, temp` leaves nothing to free.
    expect(ffmpeg_decoder_names(,, temp).count > 0);
    expect_equal(b.allocations, 0);
} @test

// ---- Cleanup -----------------------------------------------------------------------------------------------------

close_is_safe_twice_and_on_zero_values :: (t: *Test) {
    media: Media_File;
    close(*media);
    close(*media);
    writer: Media_Writer;
    close(*writer);
    close(*writer);
    scaler: Ffmpeg_Scaler;
    close(*scaler);
    close(*scaler);
    resampler: Ffmpeg_Resampler;
    close(*resampler);
    close(*resampler);
    graph: Ffmpeg_Filter_Graph;
    close(*graph);
    close(*graph);
    frame: Media_Frame;
    close(*frame);
    close(*frame);
    expect_null(frame.raw);

    path := temp_path("twice.mkv");
    defer file_delete(path);
    require(write_ffv1_file(path));

    opened, err := open_media(path);
    require(err.kind == .NONE, err.message);
    close(*opened);
    expect_null(opened.format);
    expect_equal(opened.streams.count, 0);
    close(*opened);

    created, create_error := create_media(path);
    require(create_error.kind == .NONE, create_error.message);
    close(*created);
    expect_null(created.format);
    close(*created);

    allocated := alloc_video_frame(16, 16, .RGB24);
    close(*allocated);
    expect_null(allocated.raw);
    close(*allocated);

    made := make_scaler(16, 16, .GRAY8);
    picture := alloc_video_frame(16, 16, .RGB24);
    defer close(*picture);
    _, scale_error := scale_frame(*made, picture);
    expect(scale_error.kind == .NONE, scale_error.message);
    close(*made);
    expect_null(made.context_);
    close(*made);

    filter, filter_error := make_filter_graph("hflip", picture);
    expect(filter_error.kind == .NONE, filter_error.message);
    close(*filter);
    expect_null(filter.graph);
    close(*filter);

    // Failed opens: the `defer close` that follows them is always safe.
    missing, missing_error := open_media("no/such/file.mkv");
    expect(missing_error.kind == .NOT_FOUND);
    close(*missing);
    close(*missing);
} @test

closing_a_borrowed_frame_only_clears_your_copy :: (t: *Test) {
    path := temp_path("borrowed.mkv");
    defer file_delete(path);
    require(write_ffv1_file(path));
    media, err := open_media(path);
    require(err.kind == .NONE, err.message);
    defer close(*media);

    count := 0;
    for frame: video_frames(*media) {
        copy := frame;
        close(*copy);
        expect_null(copy.raw);
        expect_equal(wrong_pixels(frame, it_index), 0);
        count += 1;
    }
    expect_equal(count, FRAMES);
} @test

// ---- Zero and misused values --------------------------------------------------------------------------------------

zero_media_fails_clearly :: (t: *Test) {
    media: Media_File;
    expect_equal(best_stream(*media, .VIDEO), -1);
    expect_equal(metadata(*media, "title"), "");
    expect(seek(*media, 1).kind == .INVALID_ARGUMENT);

    expect_null(read_packet(*media).raw);
    expect(media.last_error.kind == .INVALID_ARGUMENT);
    expect(contains(media.last_error.message, "isn't open"), media.last_error.message);

    for packet: packets(*media) expect(false, "a zero Media_File has no packets");
    expect(media.last_error.kind == .INVALID_ARGUMENT);
    for frame: video_frames(*media) expect(false, "a zero Media_File has no frames");
    expect(media.last_error.kind == .INVALID_ARGUMENT);
    for frame: frames(*media, 0) expect(false, "a zero Media_File has no frames");
    for frame: decoded_frames(*media, .{}) expect(false, "a zero Media_File has no frames");
    for frame: drain_decoder(*media, 0) expect(false, "a zero Media_File has no frames");
    expect_null(next_frame(*media, 0).raw);
    expect(media.last_error.kind == .INVALID_ARGUMENT);
    decoder, err := open_decoder(*media, 0);
    expect_null(decoder);
    expect(err.kind == .INVALID_ARGUMENT);
} @test

zero_frames_fail_clearly :: (t: *Test) {
    frame: Media_Frame;
    expect_near(frame_seconds(frame), 0.0, 0.0);
    expect_null(video_plane(frame, 0).data);
    expect_equal(plane_row(video_plane(frame, 0), 0).count, 0);
    expect_equal(audio_samples(frame, s16).count, 0);
    expect_null(clone_frame(frame).raw);
    expect(make_writable(frame).kind == .INVALID_ARGUMENT);
    expect(frame.pixel_format == .NONE);
    expect(frame.sample_format == .NONE);

    picture := alloc_video_frame(4, 4, .GRAY8);
    defer close(*picture);
    // A row outside the plane is empty, rather than memory past it.
    expect_equal(plane_row(video_plane(picture, 0), 4).count, 0);
    expect_equal(plane_row(video_plane(picture, 0), -1).count, 0);
    // An audio frame has no video planes, whatever its format's number means as a pixel format.
    sound := alloc_audio_frame(4, 8000, 1, .S16);
    defer close(*sound);
    expect_null(video_plane(sound, 0).data);
} @test

bad_sizes_are_errors :: (t: *Test) {
    _, e1 := alloc_video_frame(0, 16, .RGB24);
    expect(e1.kind == .INVALID_ARGUMENT);
    _, e2 := alloc_video_frame(16, -1, .RGB24);
    expect(e2.kind == .INVALID_ARGUMENT);
    _, e3 := alloc_video_frame(1 << 40, 16, .RGB24);
    expect(e3.kind == .INVALID_ARGUMENT);
    _, e4 := alloc_audio_frame(16, 8000, 0, .S16);
    expect(e4.kind == .INVALID_ARGUMENT);
    _, e5 := alloc_audio_frame(16, 1 << 40, 1, .S16);
    expect(e5.kind == .INVALID_ARGUMENT);
} @test

// Widths and counts are `int`, so a plain variable passes straight through.
sizes_take_plain_integers :: (t: *Test) {
    w := 64;
    h := 48;
    frame, err := alloc_video_frame(w, h, .YUV420P);
    defer close(*frame);
    expect(err.kind == .NONE, err.message);
    scaler := make_scaler(w / 2, h / 2, .RGB24);
    defer close(*scaler);
    out, scale_error := scale_frame(*scaler, frame);
    expect(scale_error.kind == .NONE, scale_error.message);
    expect_equal(out.width, w / 2);
} @test

zero_scaler_and_resampler_fail_clearly :: (t: *Test) {
    picture := alloc_video_frame(16, 16, .RGB24);
    defer close(*picture);
    sound := alloc_audio_frame(16, 8000, 1, .S16);
    defer close(*sound);

    scaler: Ffmpeg_Scaler;
    _, scale_error := scale_frame(*scaler, picture);
    expect(scale_error.kind == .INVALID_ARGUMENT);
    expect(contains(scale_error.message, "make_scaler"), scale_error.message);
    made := make_scaler(8, 8, .GRAY8);
    defer close(*made);
    _, source_error := scale_frame(*made, .{});
    expect(source_error.kind == .INVALID_ARGUMENT);

    resampler: Ffmpeg_Resampler;
    _, resample_error := resample_frame(*resampler, sound);
    expect(resample_error.kind == .INVALID_ARGUMENT);
    expect(contains(resample_error.message, "make_resampler"), resample_error.message);
    _, flush_error := flush_resampler(*resampler);
    expect(flush_error.kind == .INVALID_ARGUMENT);
    fresh := make_resampler(8000, 1, .S16);
    defer close(*fresh);
    _, frame_error := resample_frame(*fresh, .{});
    expect(frame_error.kind == .INVALID_ARGUMENT);
    _, no_input_error := flush_resampler(*fresh);
    expect(no_input_error.kind == .INVALID_ARGUMENT);
} @test

zero_filter_graph_fails_clearly :: (t: *Test) {
    picture := alloc_video_frame(16, 16, .RGB24);
    defer close(*picture);

    graph: Ffmpeg_Filter_Graph;
    expect(push_filter_frame(*graph, picture).kind == .INVALID_ARGUMENT);
    expect(finish_filter_input(*graph).kind == .INVALID_ARGUMENT);
    expect_null(pull_filter_frame(*graph).raw);
    expect(graph.last_error.kind == .INVALID_ARGUMENT);
    for output: filtered_frames(*graph, picture) expect(false, "a zero graph gives nothing");
    for output: drain_filter(*graph) expect(false, "a zero graph gives nothing");

    _, like_error := make_filter_graph("hflip", .{});
    expect(like_error.kind == .INVALID_ARGUMENT);
    made, err := make_filter_graph("hflip", picture);
    defer close(*made);
    expect(err.kind == .NONE, err.message);
    expect(push_filter_frame(*made, .{}).kind == .INVALID_ARGUMENT);
    // Ending the input twice is harmless.
    for output: drain_filter(*made) expect(false, "nothing went in");
    for output: drain_filter(*made) expect(false, "nothing went in");
    expect(made.last_error.kind == .NONE, made.last_error.message);
} @test

zero_writer_fails_clearly :: (t: *Test) {
    writer: Media_Writer;
    _, video_error := add_video_stream(*writer, .{ width = 16, height = 16 });
    expect(video_error.kind == .INVALID_ARGUMENT);
    expect(contains(video_error.message, "isn't open"), video_error.message);
    _, audio_error := add_audio_stream(*writer, .{});
    expect(audio_error.kind == .INVALID_ARGUMENT);
    _, copy_error := add_copy_stream(*writer, .{});
    expect(copy_error.kind == .INVALID_ARGUMENT);
    expect(begin_writing(*writer).kind == .INVALID_ARGUMENT);
    expect(write_frame(*writer, null, .{}).kind == .INVALID_ARGUMENT);
    expect(write_packet(*writer, null, .{}).kind == .INVALID_ARGUMENT);
    expect(finish_writing(*writer).kind == .INVALID_ARGUMENT);
} @test

writer_calls_out_of_order_are_errors :: (t: *Test) {
    writer, err := create_media("unused", "null");
    require(err.kind == .NONE, err.message);
    defer close(*writer);
    other, other_error := create_media("unused", "null");
    require(other_error.kind == .NONE, other_error.message);
    defer close(*other);

    stream, stream_error := add_video_stream(*writer, .{ codec = .RAWVIDEO, width = 16, height = 16, pixel_format = .RGB24 });
    require(stream_error.kind == .NONE, stream_error.message);
    foreign_stream, foreign_error := add_video_stream(*other, .{ codec = .RAWVIDEO, width = 16, height = 16, pixel_format = .RGB24 });
    require(foreign_error.kind == .NONE, foreign_error.message);
    _, bad_size := add_video_stream(*writer, .{ codec = .RAWVIDEO, width = 1 << 40, height = 16 });
    expect(bad_size.kind == .INVALID_ARGUMENT);
    _, bad_audio := add_audio_stream(*writer, .{ codec = .PCM_S16LE, channels = -1 });
    expect(bad_audio.kind == .INVALID_ARGUMENT);

    frame := alloc_video_frame(16, 16, .RGB24);
    defer close(*frame);
    frame.pts = MEDIA_NO_TIMESTAMP;

    before := write_frame(*writer, stream, frame);
    expect(before.kind == .INVALID_ARGUMENT);
    expect(contains(before.message, "begin_writing"), before.message);
    expect(finish_writing(*writer).kind == .INVALID_ARGUMENT);

    require(begin_writing(*writer).kind == .NONE);
    expect(begin_writing(*writer).kind == .INVALID_ARGUMENT);
    _, late := add_video_stream(*writer, .{ codec = .RAWVIDEO, width = 16, height = 16 });
    expect(late.kind == .INVALID_ARGUMENT);
    expect(contains(late.message, "before begin_writing"), late.message);

    expect(write_frame(*writer, null, frame).kind == .INVALID_ARGUMENT);
    expect(write_frame(*writer, stream, .{}).kind == .INVALID_ARGUMENT);
    mismatched := write_frame(*writer, foreign_stream, frame);
    expect(contains(mismatched.message, "another writer"), mismatched.message);
    expect(write_packet(*writer, stream, .{}).kind == .INVALID_ARGUMENT);

    expect(write_frame(*writer, stream, frame).kind == .NONE);
    expect(finish_writing(*writer).kind == .NONE);
    expect(finish_writing(*writer).kind == .NONE);
    after := write_frame(*writer, stream, frame);
    expect(contains(after.message, "finish_writing"), after.message);
} @test

// ---- Iterators ----------------------------------------------------------------------------------------------------

// Was: after a bad stream, a good loop still reported the old error.
last_error_clears_when_a_loop_starts :: (t: *Test) {
    path := temp_path("last_error.mkv");
    defer file_delete(path);
    require(write_ffv1_file(path));
    media, err := open_media(path);
    require(err.kind == .NONE, err.message);
    defer close(*media);

    for frame: frames(*media, 99) expect(false, "there's no stream 99");
    expect(media.last_error.kind == .NOT_FOUND);

    count := 0;
    for frame: video_frames(*media) count += 1;
    expect_equal(count, FRAMES);
    expect(media.last_error.kind == .NONE, media.last_error.message);

    for frame: frames(*media, 99) expect(false, "there's no stream 99");
    expect(media.last_error.kind == .NOT_FOUND);
    expect_equal(seek(*media, 0).code, 0);
    for packet: packets(*media) count += 1;
    expect(media.last_error.kind == .NONE, media.last_error.message);
} @test

// A failure on one packet must still be there when the outer loop ends, so these don't clear it.
per_packet_iterators_keep_last_error :: (t: *Test) {
    path := temp_path("keep_error.mkv");
    defer file_delete(path);
    require(write_ffv1_file(path));
    media, err := open_media(path);
    require(err.kind == .NONE, err.message);
    defer close(*media);

    count := 0;
    for packet: packets(*media) {
        if it_index == 0 for frame: decoded_frames(*media, .{}) expect(false, "a zero packet has no frames");
        for frame: decoded_frames(*media, packet) count += 1;
    }
    for frame: drain_decoder(*media, 0) count += 1;
    expect_equal(count, FRAMES);
    expect(media.last_error.kind == .NOT_FOUND, "decoded_frames cleared an earlier failure");
} @test

// ---- Errors --------------------------------------------------------------------------------------------------------

error_kinds_and_text :: (t: *Test) {
    expect(to_ffmpeg_error(0).kind == .NONE);
    expect(to_ffmpeg_error(C.AVERROR_EOF).kind == .END_OF_FILE);
    expect(to_ffmpeg_error(C.AVERROR_ENOENT).kind == .NOT_FOUND);
    expect(to_ffmpeg_error(C.AVERROR_DECODER_NOT_FOUND).kind == .NOT_FOUND);
    expect(to_ffmpeg_error(C.AVERROR_ENCODER_NOT_FOUND).kind == .NOT_FOUND);
    expect(to_ffmpeg_error(C.AVERROR_STREAM_NOT_FOUND).kind == .NOT_FOUND);
    expect(to_ffmpeg_error(C.AVERROR_INVALIDDATA).kind == .INVALID_DATA);
    expect(to_ffmpeg_error(C.AVERROR_EINVAL).kind == .INVALID_ARGUMENT);
    expect(to_ffmpeg_error(C.AVERROR_ENOMEM).kind == .OUT_OF_MEMORY);
    expect(to_ffmpeg_error(C.AVERROR_BUG).kind == .OTHER);

    expect_equal(error_text(.{}), "no error");
    expect_equal(error_text(to_ffmpeg_error(C.AVERROR_EOF, "reading")), "END_OF_FILE: reading: End of file");
    _, err := open_media("no/such/file.mkv");
    expect_equal(err.code, C.AVERROR_ENOENT);
    expect_equal(error_text(err), "NOT_FOUND: opening no/such/file.mkv: No such file or directory");
} @test

// ---- The raw API ----------------------------------------------------------------------------------------------------

raw_api_takes_the_wrappers_values :: (t: *Test) {
    frame := alloc_video_frame(16, 16, .RGB24);
    defer close(*frame);
    expect_equal(C.av_frame_make_writable(frame.raw), 0);
    expect_equal(C.av_q2d(C.av_make_q(1, 2)), 0.5);
    expect(C.AV_PIX_FMT_RGB32 == Ffmpeg_Pixel_Format.BGRA);
} @test

// Was: `ptrdiff_t` was never declared, so any call to these failed to compile.
raw_api_with_ptrdiff_t_compiles :: (t: *Test) {
    linesizes: [4] C.ptrdiff_t;
    linesizes[0] = 64;
    sizes: [4] u64;
    r := C.av_image_fill_plane_sizes(*sizes[0], .GRAY8, 16, *linesizes[0]);
    expect(r >= 0);
    expect_equal(sizes[0], 64 * 16);
} @test

// ---- Resampling a frame someone still holds -------------------------------------------------------------------------

resampler_output_can_be_cloned :: (t: *Test) {
    small := alloc_audio_frame(16, 8000, 1, .S16);
    defer close(*small);
    big := alloc_audio_frame(4000, 8000, 1, .S16);
    defer close(*big);
    for *audio_samples(small, s16) it.* = 1000;
    for *audio_samples(big, s16) it.* = 2000;

    resampler := make_resampler(8000, 1, .S16);
    defer close(*resampler);
    // Big first, so the capacity is big and the next count is small.
    _, big_error := resample_frame(*resampler, big);
    require(big_error.kind == .NONE, big_error.message);
    out, small_error := resample_frame(*resampler, small);
    require(small_error.kind == .NONE, small_error.message);
    kept := clone_frame(out);
    defer close(*kept);

    // The output is shared now, so this makes a new buffer. It must be of the full capacity.
    again, again_error := resample_frame(*resampler, big);
    require(again_error.kind == .NONE, again_error.message);
    expect_equal(again.nb_samples, 4000);
    for audio_samples(again, s16) if it != 2000 {
        expect_equal(it, 2000);
        break;
    }
    for audio_samples(kept, s16) expect_equal(it, 1000);
} @test

// ---- Logging --------------------------------------------------------------------------------------------------------

handler_temp_bytes: int;

handler_lines: int;

handler_using_temp :: (level: Ffmpeg_Log_Level, component: string, message: string) {
    handler_lines += 1;
    // Would allocate for good in a bare #Context.
    handler_temp_bytes += tprint("%: %", component, message).count;
    assert(context.temporary_storage != null);
}

log_handlers_have_temporary_storage :: (t: *Test) {
    handler_lines, handler_temp_bytes = 0, 0;
    set_ffmpeg_log_handler(handler_using_temp);
    defer reset_ffmpeg_log_handler();
    set_ffmpeg_log_level(.INFO);
    C.av_log(null, C.AV_LOG_WARNING, "a line of %d\n", cast(s32) 42);
    expect_equal(handler_lines, 1);
    expect(handler_temp_bytes > 0);
} @test

Logged :: struct {
    lines: int;
    flags: Log_Flags;
    text: [256] u8;
    length: int;
}

test_logger :: (message: string, data: *void, info: Log_Info) {
    logged := cast(*Logged) data;
    logged.lines += 1;
    logged.flags = info.common_flags;
    logged.length = min(message.count, logged.text.count);
    memcpy(logged.text.data, message.data, logged.length);
}

context_logger_receives_ffmpegs_log :: (t: *Test) {
    logged: Logged;
    {
        push_context {
            context.logger = test_logger;
            context.logger_data = *logged;
            use_ffmpeg_context_logger();
        }
    }
    defer reset_ffmpeg_log_handler();
    set_ffmpeg_log_level(.TRACE);
    defer set_ffmpeg_log_level(.INFO);

    text :: () -> string #expand {
        return trim_right(to_string(logged.text.data, logged.length), "\n");
    }

    C.av_log(null, C.AV_LOG_ERROR, "bad %d\n", cast(s32) 1);
    expect_equal(logged.lines, 1);
    expect(logged.flags & .ERROR != 0, tprint("%", logged.flags));
    expect_equal(text(), "bad 1");

    C.av_log(null, C.AV_LOG_WARNING, "odd %d\n", cast(s32) 2);
    expect(logged.flags & .WARNING != 0, tprint("%", logged.flags));
    expect_equal(text(), "odd 2");

    C.av_log(null, C.AV_LOG_INFO, "note\n");
    expect(logged.flags & .VERBOSE_ONLY != 0, tprint("%", logged.flags));

    C.av_log(null, C.AV_LOG_DEBUG, "detail\n");
    expect(logged.flags & .VERY_VERBOSE_ONLY != 0, tprint("%", logged.flags));

    lines := logged.lines;
    reset_ffmpeg_log_handler();
    set_ffmpeg_log_level(.QUIET);
    C.av_log(null, C.AV_LOG_ERROR, "elsewhere\n");
    expect_equal(logged.lines, lines);
} @test
