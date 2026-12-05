// Prints what this build of FFmpeg is and what it contains.
//     jaic examples/hello.jai -import_dir . -exe examples/hello.bin && ./examples/hello.bin
#import "Basic";
#import "ffmpeg";

main :: () {
    print("FFmpeg %, %\n", ffmpeg_version(), ffmpeg_license());
    print("%1 decoders, %2 encoders, %3 demuxers, %4 muxers\n", decoder_names().count, encoder_names().count, demuxer_names().count, muxer_names().count);
    print("h264 decoder: %, mpeg4 encoder: %\n", has_decoder("h264"), has_encoder("mpeg4"));
}
