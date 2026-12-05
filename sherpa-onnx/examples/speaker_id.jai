// Enrolls voices from WAV files, then says who is speaking in another. Get the models first (see the README), then from
// the binding's folder:
//   jaic examples/speaker_id.jai -import_dir . -exe examples/speaker_id.bin
//   W=models/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/test_wavs
//   examples/speaker_id.bin models/nemo_en_speakerverification_speakernet.onnx $W/8k.wav first=$W/0.wav second=$W/1.wav
#import "Basic";
#import "String";
#import "sherpa-onnx";

main :: () {
    args := get_command_line_arguments();
    if args.count < 4 {
        print("usage: speaker_id <model.onnx> <unknown.wav> <name>=<file.wav>...\n");
        exit(1);
    }

    extractor, error := open_speaker_embedding_extractor(.{ model = args[1], num_threads = 2 });
    if error {
        print("%\n", error);
        exit(1);
    }
    defer close(*extractor);

    manager:, error = open_speaker_manager(dimension(extractor));
    if error {
        print("%\n", error);
        exit(1);
    }
    defer close(*manager);

    embed :: (extractor: Speaker_Embedding_Extractor, path: string) -> [] float32 {
        wave, error := read_wave(path);
        if error {
            print("%\n", error);
            exit(1);
        }
        defer close(*wave);
        return compute_embedding(extractor, wave.samples, wave.sample_rate);
    }

    for 3..args.count - 1 {
        parts := split(args[it], "=");
        if parts.count != 2 {
            print("expected <name>=<file.wav>, not %\n", args[it]);
            exit(1);
        }
        if !add_speaker(manager, parts[0], embed(extractor, parts[1])) {
            print("cannot enroll %\n", parts[0]);
            exit(1);
        }
    }

    unknown := embed(extractor, args[2]);
    for best_speakers(manager, unknown, threshold = 0, count = 5) print("%: %\n", it.name, it.score);
    name := search_speaker(manager, unknown, 0.3);
    print("it is: %\n", ifx name then name else "nobody enrolled");
}
