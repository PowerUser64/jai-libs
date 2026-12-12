// Text to speech, writing a WAV file. Get a model first (see the README), then from the binding's folder:
//   jaic examples/tts.jai -import_dir .. -exe examples/tts.bin
//   examples/tts.bin models/vits-piper-en_US-kristin-medium "Hello from Jai." hello-speech.wav
#import "Basic";
#import "sherpa-onnx";

Meter :: struct {
    chunks: int;
}

report :: (meter: *Meter, chunk: [] float32, progress: float32) -> keep_going: bool {
    meter.chunks += 1;
    print("chunk %: % samples, % done\n", meter.chunks, chunk.count, progress);
    return true;
}

main :: () {
    args := get_command_line_arguments();
    if args.count != 4 {
        print("usage: tts <model folder> <text> <out.wav>\n");
        exit(1);
    }

    config, error := tts_config_from_folder(args[1]);
    if error {
        print("%\n", error);
        exit(1);
    }
    config.model.num_threads = 2;

    tts:, error = open_tts(config);
    if error {
        print("%\n", error);
        exit(1);
    }
    defer close(*tts);
    print("% speakers at % Hz\n", num_speakers(tts), sample_rate(tts));

    meter: Meter;
    audio:, error = generate(tts, args[2], *meter, report);
    if error {
        print("%\n", error);
        exit(1);
    }
    defer close(*audio);

    error = write_wave(args[3], audio.samples, audio.sample_rate);
    if error {
        print("%\n", error);
        exit(1);
    }
    print("wrote % seconds to %\n", cast(float32) audio.samples.count / cast(float32) audio.sample_rate, args[3]);
}
