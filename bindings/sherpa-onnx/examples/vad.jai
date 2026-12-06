// Finds the speech in a WAV file and transcribes each piece. Audio must be 16 kHz here. Get models first (see the README),
// then from the binding's folder:
//   jaic examples/vad.jai -import_dir .. -exe examples/vad.bin
//   examples/vad.bin models/silero_vad_v5.onnx models/sherpa-onnx-zipformer-small-en-2023-06-26 models/sherpa-onnx-zipformer-small-en-2023-06-26/test_wavs/0.wav
#import "Basic";
#import "sherpa-onnx";

main :: () {
    args := get_command_line_arguments();
    if args.count != 4 {
        print("usage: vad <vad.onnx> <recognizer model folder> <file.wav>\n");
        exit(1);
    }

    vad, error := open_vad(vad_config_from_file(args[1]));
    if error {
        print("%\n", error);
        exit(1);
    }
    defer close(*vad);

    config:, error = offline_config_from_folder(args[2]);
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

    wave:, error = read_wave(args[3]);
    if error {
        print("%\n", error);
        exit(1);
    }
    defer close(*wave);
    if wave.sample_rate != 16000 {
        print("this example wants 16 kHz audio; see open_resampler\n");
        exit(1);
    }

    segments:, error = find_speech(vad, wave.samples);
    if error {
        print("%\n", error);
        exit(1);
    }
    defer free_segments(*segments);

    for segments {
        from := cast(float32) it.start / 16000;
        to := cast(float32) (it.start + it.samples.count) / 16000;
        text, text_error := transcribe(recognizer, it.samples, 16000,, temp);
        if text_error {
            print("%s to %s: %\n", from, to, text_error);
            continue;
        }
        print("%s to %s: %\n", from, to, text);
    }
}
