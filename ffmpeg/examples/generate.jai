// Generates and encodes a clip from nothing: MPEG-4 video and AAC audio, in an MP4.
//     jaic examples/generate.jai -import_dir . -exe examples/generate.bin && ./examples/generate.bin [out.mp4]
#import "Basic";
#import "ffmpeg";
#load "sample.jai";

main :: () {
    set_ffmpeg_log_level(.ERROR);   // the library's default of INFO is chatty
    args := get_command_line_arguments();
    path := ifx args.count > 1 then args[1] else "examples/generated.mp4";
    err := write_sample_clip(path);
    if err.code {
        print("%\n", err.message);
        exit(1);
    }
    print("wrote %\n", path);
}
