// Transcodes a file to Matroska with FFV1 video at half size (through a filter graph) and FLAC audio.
//     jaic examples/transcode.jai -import_dir . -exe examples/transcode.bin && ./examples/transcode.bin in.mp4 out.mkv
#import "Basic";
#import "ffmpeg";
#load "sample.jai";

main :: () {
    set_ffmpeg_log_level(.ERROR);   // the library's default of INFO is chatty
    args := get_command_line_arguments();
    input_path := "examples/transcode_sample.mp4";
    output_path := "examples/transcoded.mkv";
    if args.count > 1 input_path = args[1];
    else {
        err := write_sample_clip(input_path);
        if err.code fail(err);
    }
    if args.count > 2 output_path = args[2];

    media, err := open_media(input_path);
    if err.code fail(err);
    defer close_media(*media);
    video_index, audio_index := best_stream(*media, .VIDEO), best_stream(*media, .AUDIO);

    writer, writer_error := create_media(output_path);
    if writer_error.code fail(writer_error);
    defer close_media_writer(*writer);

    video_out, audio_out: *Output_Stream;
    if video_index >= 0 {
        info := media.streams[video_index];
        stream, stream_error := add_video_stream(*writer, .{
            codec = .FFV1, width = info.width / 2, height = info.height / 2, pixel_format = .YUV420P, frame_rate = info.frame_rate,
        });
        if stream_error.code fail(stream_error);
        video_out = stream;
    }
    if audio_index >= 0 {
        info := media.streams[audio_index];
        stream, stream_error := add_audio_stream(*writer, .{codec = .FLAC, sample_rate = info.sample_rate, channels = info.channels});
        if stream_error.code fail(stream_error);
        audio_out = stream;
    }
    err = begin_writing(*writer);
    if err.code fail(err);

    // The graph is made from the first frame, since that's what knows the decoded format.
    graph: Filter_Graph;
    has_graph := false;
    defer if has_graph close_filter_graph(*graph);
    video_frames_written, audio_frames_written := 0, 0;

    video_in :: (frame: *AVFrame) #expand {
        if !has_graph {
            new_graph, graph_error := make_filter_graph("scale=iw/2:ih/2,hflip", frame);
            if graph_error.code fail(graph_error);
            graph = new_graph;
            has_graph = true;
        }
        for output: filtered_frames(*graph, frame) {
            write_error := write_frame(*writer, video_out, output);
            if write_error.code fail(write_error);
            video_frames_written += 1;
        }
    }
    audio_in :: (frame: *AVFrame) #expand {
        write_error := write_frame(*writer, audio_out, frame);
        if write_error.code fail(write_error);
        audio_frames_written += 1;
    }

    // One pass over the file, decoding both streams as their packets arrive.
    for packet: packets(*media) {
        index := packet.stream_index;
        if index == video_index {
            for frame: decoded_frames(*media, packet) video_in(frame);
        } else if index == audio_index {
            for frame: decoded_frames(*media, packet) audio_in(frame);
        }
    }
    // Then what the decoders and the filter graph still hold.
    if video_index >= 0 {
        for frame: decoded_frames(*media, null, video_index) video_in(frame);
        if has_graph for output: filtered_frames(*graph, null) {
            write_error := write_frame(*writer, video_out, output);
            if write_error.code fail(write_error);
            video_frames_written += 1;
        }
    }
    if audio_index >= 0 for frame: decoded_frames(*media, null, audio_index) audio_in(frame);
    if media.last_error.code fail(media.last_error);

    err = finish_writing(*writer);
    if err.code fail(err);
    print("wrote %: % video frames, % audio frames in\n", output_path, video_frames_written, audio_frames_written);
}

fail :: (err: Av_Error) {
    print("%\n", err.message);
    exit(1);
}
