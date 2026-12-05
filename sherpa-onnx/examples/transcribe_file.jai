// Non-streaming recognition of a WAV file. Get a model first (see the README), then from the binding's folder:
//   jaic examples/transcribe_file.jai -import_dir . -exe examples/transcribe_file.bin
//   examples/transcribe_file.bin models/sherpa-onnx-zipformer-small-en-2023-06-26 models/sherpa-onnx-zipformer-small-en-2023-06-26/test_wavs/0.wav
#import "Basic";
#import "sherpa-onnx";

main :: () {
    args := get_command_line_arguments();
    if args.count != 3 {
        print("usage: transcribe_file <model folder> <file.wav>\n");
        exit(1);
    }

    config, error := offline_config_from_folder(args[1]);
    if error {
        print("%\n", error);
        exit(1);
    }
    config.model_config.num_threads = 2;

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

    stream := create_stream(recognizer);
    defer close(*stream);
    accept_waveform(stream, wave.samples, wave.sample_rate);
    decode(recognizer, stream);

    result := get_result(stream);
    print("%\n", result.text);
    print("% tokens; the last begins % seconds in\n", result.tokens.count, ifx result.timestamps.count then result.timestamps[result.timestamps.count - 1] else 0);
}
