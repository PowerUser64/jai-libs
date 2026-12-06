// Prints what this build of FFmpeg is and what it contains.
//     jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
#import "Basic";
#import "ffmpeg";

main :: () {
    print("FFmpeg %, %\n", ffmpeg_version(), ffmpeg_license());
    print("% decoders, % encoders, % demuxers, % muxers\n", ffmpeg_decoder_names(,, temp).count, ffmpeg_encoder_names(,, temp).count, ffmpeg_demuxer_names(,, temp).count, ffmpeg_muxer_names(,, temp).count);
    print("h264 decoder: %, mpeg4 encoder: %\n", ffmpeg_has_decoder("h264"), ffmpeg_has_encoder("mpeg4"));
}
