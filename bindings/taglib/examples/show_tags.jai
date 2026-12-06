// Prints the tags, pictures and audio properties of each file named on the command line:
//   jaic examples/show_tags.jai -import_dir .. -exe examples/show_tags.bin && ./examples/show_tags.bin song.mp3 ...
#import "Basic";
#import "taglib";

main :: () {
    args := get_command_line_arguments();
    if args.count < 2 { print("usage: % <audio file>...\n", args[0]); exit(2); }
    failed := false;
    for path: array_view(args, 1) {
        file, error := open_tag_file(path, .ACCURATE);
        defer close(*file);
        if error.kind {
            print("%\n", error_text(error));
            failed = true;
            continue;
        }
        print("%: %%\n", path, file.format, ifx file.read_only then " (read-only)" else "");
        audio, audio_error := audio_properties(file);
        if !audio_error.kind {
            print("  % ms, % kbit/s, % Hz, % channel(s)", audio.length_ms, audio.bitrate_kbps, audio.sample_rate, audio.channels);
            if audio.bits_per_sample print(", % bits", audio.bits_per_sample);
            print("\n");
        }
        map := properties(file,, temp);
        for map for value: it.values print("  % = %\n", it.key, value);
        for pictures(file,, temp) print("  picture: %, %, % bytes, \"%\"\n", it.picture_type, it.mime_type, it.data.count, it.description);
        reset_temporary_storage();
    }
    if failed exit(1);
}
