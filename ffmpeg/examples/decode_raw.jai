// Decodes a file to raw files: all video frames as packed RGB24 and all audio as interleaved 16-bit PCM.
// Play the results with `ffplay -f rawvideo -pixel_format rgb24 -video_size 320x240 out.rgb` and
// `ffplay -f s16le -ar 48000 -ch_layout stereo out.pcm`.
//     jaic examples/decode_raw.jai -import_dir . -exe examples/decode_raw.bin && ./examples/decode_raw.bin movie.mp4
#import "Basic";
#import "File";
#import "ffmpeg";
#load "sample.jai";

main :: () {
    set_ffmpeg_log_level(.ERROR);   // the library's default of INFO is chatty
    args := get_command_line_arguments();
    path := "examples/decode_sample.mp4";
    if args.count > 1 path = args[1];
    else {
        err := write_sample_clip(path);
        if err.code fail(err);
    }

    media, err := open_media(path);
    if err.code fail(err);
    defer close_media(*media);
    video_index, audio_index := best_stream(*media, .VIDEO), best_stream(*media, .AUDIO);

    if video_index >= 0 {
        info := media.streams[video_index];
        output, ok := file_open("examples/out.rgb", for_writing = true);
        if !ok { print("cannot write examples/out.rgb\n"); exit(1); }
        defer file_close(*output);
        scaler := make_scaler(info.width, info.height, .RGB24);
        defer close_scaler(*scaler);
        count := 0;
        for frame: frames(*media, video_index) {
            rgb, scale_error := scale_frame(*scaler, frame);
            if scale_error.code fail(scale_error);
            plane := video_plane(rgb, 0);
            for y: 0..plane.height - 1 {
                row := plane_row(plane, y);
                file_write(*output, row.data, row.count);
            }
            count += 1;
        }
        print("examples/out.rgb: % frames of %x% RGB24\n", count, info.width, info.height);
    }

    if audio_index >= 0 {
        seek_error := seek_media(*media, 0);
        if seek_error.code fail(seek_error);
        info := media.streams[audio_index];
        output, ok := file_open("examples/out.pcm", for_writing = true);
        if !ok { print("cannot write examples/out.pcm\n"); exit(1); }
        defer file_close(*output);
        resampler := make_resampler(info.sample_rate, info.channels, .S16);
        defer close_resampler(*resampler);
        total := 0;
        write_samples :: (resampled: *AVFrame) #expand {
            samples := audio_samples(resampled, s16);
            file_write(*output, samples.data, samples.count * size_of(s16));
            total += resampled.nb_samples;
        }
        for frame: frames(*media, audio_index) {
            out, resample_error := resample_frame(*resampler, frame);
            if resample_error.code fail(resample_error);
            write_samples(out);
        }
        last, last_error := resample_frame(*resampler, null);
        if last_error.code fail(last_error);
        write_samples(last);
        print("examples/out.pcm: % samples at % Hz, % channels, s16le\n", total, info.sample_rate, info.channels);
    }

    if media.last_error.code fail(media.last_error);
}

fail :: (err: Av_Error) {
    print("%\n", err.message);
    exit(1);
}
