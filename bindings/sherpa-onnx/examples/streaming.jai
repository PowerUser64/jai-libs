// Streaming recognition, with the text updating as audio arrives. A WAV file stands in for a microphone: this binding has
// no audio device code. Get a model first (see the README), then from the binding's folder:
//   jaic examples/streaming.jai -import_dir .. -exe examples/streaming.bin
//   examples/streaming.bin models/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17 models/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/test_wavs/0.wav
#import "Basic";
#import "sherpa-onnx";

Display :: struct {
    updates: int;
}

show :: (display: *Display, text: string, is_final: bool) {
    display.updates += 1;
    print("% %\n", ifx is_final then "final:  " else "partial:", text);
}

main :: () {
    args := get_command_line_arguments();
    if args.count != 3 {
        print("usage: streaming <model folder> <file.wav>\n");
        exit(1);
    }

    config, error := online_config_from_folder(args[1]);
    if error {
        print("%\n", error);
        exit(1);
    }

    recognizer:, error = open_recognizer(config);
    if error {
        print("%\n", error);
        exit(1);
    }
    defer close(*recognizer);

    wave:, error = read_wave(args[2]);
    if error {
        print("%\n", error);
        exit(1);
    }
    defer close(*wave);

    display: Display;
    text:, error = transcribe_streaming(recognizer, wave.samples, wave.sample_rate, *display, show);
    if error {
        print("%\n", error);
        exit(1);
    }
    defer free(text);
    print("\n% updates\n%\n", display.updates, text);
}
