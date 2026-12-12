// Interoperation with FFmpeg, an independent implementation of both Opus and Ogg: its native Opus encoder (not libopus)
// and Ogg muxer write a file that opusfile reads here, and its Ogg demuxer and native Opus decoder read a file written
// here. Both ends run in this program, through bindings/ffmpeg, so this is also a check that the two archives link
// together. FFmpeg's archive is committed, but if it's missing these say they're skipped.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Math";
#import "String";
#import "Extensions/Testing";
#import "opus";

#scope_file
#if OS == .WINDOWS FFMPEG_ARCHIVE :: "ffmpeg.lib"; else FFMPEG_ARCHIVE :: "libffmpeg.a";
#if OS == .LINUX && CPU == .X64        FFMPEG_PLATFORM :: "linux-x64";
else #if OS == .LINUX                  FFMPEG_PLATFORM :: "linux-arm64";
else #if OS == .MACOS && CPU == .ARM64 FFMPEG_PLATFORM :: "macos-arm64";
else #if OS == .MACOS                  FFMPEG_PLATFORM :: "macos-x64";
else                                   FFMPEG_PLATFORM :: "windows-x64";
HAS_FFMPEG :: #run file_exists(tprint("%../../ffmpeg/lib/%/%", #filepath, FFMPEG_PLATFORM, FFMPEG_ARCHIVE));
#scope_export

#if HAS_FFMPEG {
    FC :: #import "ffmpeg/c";
    #import "ffmpeg"; // plainly, as a program using both would: their public names must coexist

    // FFmpeg's own encoder and muxer write a tone; opusfile reads it to the right length, frequency, level and timing.
    reads_a_file_ffmpeg_wrote :: (t: *Test) {
        dir := copy_string(temp_dir(t)); // copied before any other temporary allocation
        defer free(dir);
        path := sprint("%/ffmpeg.opus", dir);
        defer free(path);
        if !ffmpeg_has_encoder("opus") { skip(t, "this FFmpeg build has no native Opus encoder"); return; }
        RATE :: 48000;
        TOTAL :: RATE * 2;
        input := sine(1000, 0.4, RATE, TOTAL);
        defer array_free(input);
        {
            writer, error := create_media(path);
            require(error.code == 0, error.message);
            defer close(*writer);
            stream, stream_error := add_audio_stream(*writer, .{codec = .OPUS, encoder_name = "opus", sample_rate = RATE, channels = 1, bit_rate = 96000, allow_experimental = true});
            require(stream_error.code == 0, stream_error.message);
            error = begin_writing(*writer);
            require(error.code == 0, error.message);
            chunk, chunk_error := alloc_audio_frame(TOTAL, RATE, 1, .FLT);
            require(chunk_error.code == 0, chunk_error.message);
            defer close(*chunk);
            values := audio_samples(chunk, float32);
            memcpy(values.data, input.data, TOTAL * size_of(float32));
            error = write_frame(*writer, stream, chunk);
            require(error.code == 0, error.message);
            error = finish_writing(*writer);
            require(error.code == 0, error.message);
        }
        f, error := open_ogg_opus(path);
        defer close(*f);
        require(!error.kind, error_text(error));
        expect_equal(f.channels, 1);
        expect(contains(tags(f).vendor, "Lavf") || contains(tags(f).vendor, "Lavc"), tags(f).vendor);
        audio, read_error := read_ogg_opus(path);
        defer free_audio(*audio);
        require(!read_error.kind, error_text(read_error));
        log(t, "FFmpeg's file: pre-skip %, % samples read for % written", f.head.pre_skip, audio.samples.count, TOTAL);
        // FFmpeg trims the end with the last granule position, as RFC 7845 asks, so the length is exact.
        expect_equal(audio.samples.count, TOTAL);
        middle := array_view(audio.samples, 4800, TOTAL - 9600);
        expect_near(zero_crossing_frequency(middle, RATE), 1000, 0.05);
        expect_near(db(amplitude_at(middle, 1000, RATE)), db(0.4), 1);
        // Pre-skip took out FFmpeg's encoder delay exactly: no lag against the input.
        expect_equal(best_lag(array_view(input, 4800, 24000), array_view(audio.samples, 4800, TOTAL - 9600), 40), 0);

        // And every page FFmpeg wrote carries the CRC that ogg_crc computes.
        bytes, ok := read_entire_file(path);
        defer free(bytes);
        require(ok);
        pages := parse_pages(cast([] u8) bytes);
        expect(pages.count >= 3);
        for pages expect(it.crc_ok, tprint("FFmpeg's page % has a CRC ogg_crc disagrees with", it_index));
    } @test

    // FFmpeg's demuxer and native decoder read a file written here: the same length, tone and timing.
    ffmpeg_reads_a_file_written_here :: (t: *Test) {
        dir := copy_string(temp_dir(t)); // copied before any other temporary allocation
        defer free(dir);
        path := sprint("%/ours.opus", dir);
        defer free(path);
        RATE :: 48000;
        TOTAL :: RATE * 2 + 77;
        input := NewArray(TOTAL * 2, float32);
        defer array_free(input);
        for i: 0..TOTAL - 1 {
            input[2 * i] = cast(float32) (0.4 * sin(TAU64 * 700 * i / RATE));
            input[2 * i + 1] = cast(float32) (0.2 * sin(TAU64 * 1700 * i / RATE));
        }
        error := write_ogg_opus(path, input, RATE, 2, .{comments = .["TITLE=From Jai"]});
        require(!error.kind, error_text(error));

        media, open_error := open_media(path);
        require(open_error.code == 0, open_error.message);
        defer close(*media);
        expect_equal(media.container_name, "ogg");
        expect_equal(media.streams[0].codec_name, "opus");
        expect_equal(media.streams[0].channels, 2);
        // Ogg keeps tags per stream, which FFmpeg puts in the stream's metadata.
        title := FC.av_dict_get(media.streams[0].raw.metadata, "TITLE", null, 0);
        expect(title != null && to_string(title.value) == "From Jai", "FFmpeg doesn't see the TITLE tag");
        left: [..] float32;
        right: [..] float32;
        defer { array_free(left); array_free(right); }
        for frame: audio_frames(*media) {
            if frame.sample_format == .FLTP {
                array_add(*left, ..audio_samples(frame, float32, 0));
                array_add(*right, ..audio_samples(frame, float32, 1));
            } else {
                values := audio_samples(frame, float32);
                for 0..frame.nb_samples - 1 { array_add(*left, values[2 * it]); array_add(*right, values[2 * it + 1]); }
            }
        }
        // FFmpeg applies pre-skip and end trimming from the granule positions written here.
        expect_equal(left.count, TOTAL);
        l := array_view(left, 4800, TOTAL - 9600);
        r := array_view(right, 4800, TOTAL - 9600);
        expect_near(db(amplitude_at(l, 700, RATE)), db(0.4), 1);
        expect_near(db(amplitude_at(r, 1700, RATE)), db(0.2), 1);
        if !assert_that(amplitude_at(l, 1700, RATE), less_than(0.01)) || !assert_that(amplitude_at(r, 700, RATE), less_than(0.01)) print("channels mixed\n");
        left_in := channel(input, 2, 0);
        defer array_free(left_in);
        expect_equal(best_lag(array_view(left_in, 4800, 24000), l, 40), 0);
    } @test
} else {
    ffmpeg_interop :: (t: *Test) {
        skip(t, tprint("bindings/ffmpeg/lib/%/% isn't here: run `jaic build.jai -interp -- libs ffmpeg`", FFMPEG_PLATFORM, FFMPEG_ARCHIVE));
    } @test
}
