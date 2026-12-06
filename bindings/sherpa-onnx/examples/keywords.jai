// Spots keywords in a WAV file. Keywords are written as the model's tokens, and each can have a label after @. Get the
// models first (see the README), then from the binding's folder:
//   jaic examples/keywords.jai -import_dir .. -exe examples/keywords.bin
//   examples/keywords.bin models/sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01 models/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/test_wavs/0.wav
#import "Basic";
#import "sherpa-onnx";

report :: (user: *void, found: Keyword_Result) {
    print("% at about % seconds\n", found.keyword, ifx found.timestamps.count then found.timestamps[0] else 0);
}

main :: () {
    args := get_command_line_arguments();
    if args.count != 3 {
        print("usage: keywords <model folder> <file.wav>\n");
        exit(1);
    }

    config, error := keyword_config_from_folder(args[1]);
    if error {
        print("%\n", error);
        exit(1);
    }
    config.keywords_file = "";
    config.keywords_buf = "▁ L IGHT ▁UP @LIGHT_UP\n▁LOVE LY ▁CHI L D @LOVELY_CHILD\n";

    spotter:, error = open_keyword_spotter(config);
    if error {
        print("%\n", error);
        exit(1);
    }
    defer close(*spotter);

    wave:, error = read_wave(args[2]);
    if error {
        print("%\n", error);
        exit(1);
    }
    defer close(*wave);

    count:, error = spot_keywords(spotter, wave.samples, wave.sample_rate, cast(*void) null, report);
    if error {
        print("%\n", error);
        exit(1);
    }
    print("% found\n", count);
}
