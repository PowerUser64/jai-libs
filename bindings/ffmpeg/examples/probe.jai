// Prints what's in a media file, like a small ffprobe. With no argument it makes a clip to look at.
//     jaic examples/probe.jai -import_dir .. -exe examples/probe.bin && ./examples/probe.bin movie.mp4
#import "Basic";
#import "ffmpeg";
#load "sample.jai";

main :: () {
    set_ffmpeg_log_level(.ERROR); // the library's default of INFO is chatty
    args := get_command_line_arguments();
    path := "examples/probe_sample.mp4";
    if args.count > 1 path = args[1];
    else {
        err := write_sample_clip(path);
        if err.kind {
            print("%\n", err.message);
            exit(1);
        }
    }

    media, err := open_media(path);
    if err.kind {
        print("%\n", err.message);
        exit(1);
    }
    defer close(*media);

    print("%: %, % seconds, % bit/s\n", path, media.container_name, media.duration_seconds, media.bit_rate);
    title := metadata(*media, "title");
    if title print("title: %\n", title);
    for media.streams {
        print("stream %: % %", it.index, it.kind, it.codec_name);
        if it.kind == .VIDEO {
            print(", %x%, %, % fps", it.width, it.height, pixel_format_name(it.pixel_format), to_float64(it.frame_rate));
        } else if it.kind == .AUDIO {
            print(", % Hz, % channels, %", it.sample_rate, it.channels, sample_format_name(it.sample_format));
        }
        if it.duration_seconds print(", % s", it.duration_seconds);
        if it.bit_rate print(", % bit/s", it.bit_rate);
        if it.language print(", language %", it.language);
        print("\n");
    }

    // Packet stats need nothing decoded.
    counts := NewArray(media.streams.count, int);
    sizes := NewArray(media.streams.count, int);
    defer array_free(counts);
    defer array_free(sizes);
    for packet: packets(*media) {
        counts[packet.stream_index] += 1;
        sizes[packet.stream_index] += packet.size;
    }
    if media.last_error.kind print("%\n", media.last_error.message);
    for counts print("stream %: % packets, % bytes\n", it_index, it, sizes[it_index]);
}
