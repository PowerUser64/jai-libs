// Downloads small models for the examples and the model tests into models/. Models are never committed.
//   jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model all   (quick; hashing is slow when interpreted)
//   jaic tools/fetch_model.jai -interp -- offline                                 (works too)
//
// The names are: offline, online, online-fp32, keywords, vad, speaker, whisper, voice, tts, amy, all. Run it with no name for the list.
// `dir=<path>` puts them somewhere other than models/.
//
// Upstream publishes whole models only as .tar.bz2, which Jai's archive reader cannot unpack, so these are the same
// models' individual files, by commit, from Hugging Face and upstream's GitHub releases. Each is checked by SHA-256. The
// keyword model's files are on a third-party Hugging Face mirror, as upstream's own repository needs a login; their
// hashes are those of the files in upstream's official archive.
//
// Licenses, as their own sources state them. CI gets only what's stated clearly:
//   offline, online*  Apache-2.0: the Hugging Face repositories' cards
//   keywords          Apache-2.0: README.md in upstream's archive, sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01. It
//                     was trained on GigaSpeech, whose terms say: "Researcher shall use the Database only for non-commercial
//                     research and educational purposes", huggingface.co/datasets/speechcolab/gigaspeech
//   vad               MIT: github.com/snakers4/silero-vad
//   speaker           NeMo's, Apache-2.0: catalog.ngc.nvidia.com/orgs/nvidia/teams/nemo/models/speakerverification_speakernet
//   whisper           MIT, "code and model weights": github.com/openai/whisper
//   voice             Public domain recordings from LibriVox, trained from scratch: MODEL_CARD. The one who trained it calls
//                     the voice public domain too: brycebeattie.com/files/tts. Copies are in rhasspy/piper-voices, MIT
//   tts               The same voice. Its lexicon's license isn't stated. The file says it's made from CMUdict and an "en_list",
//                     very probably espeak-ng's, which is GPL version 3 or later: 187 of the 190 phrases in that file
//                     (espeak-ng 1.52.0, dictsource/en_list) are in this one. So the tests have a small one of
//                     their own, tests/lexicon.txt, and CI gets `voice`
//   amy               Not stated ("See URL"), and tuned from a voice that is CC BY-NC-SA: huggingface.co/rhasspy/piper-voices
//
// What the others were trained on, as their makers say: offline and online on LibriSpeech, CC BY 4.0 (openslr.org/12). speaker on
// VoxCeleb 1 and 2, whose page states a license only for its metadata, CC BY-SA 4.0, and on MUSAN, CC BY 4.0 (openslr.org/17).
// whisper on audio "collected from the internet". vad on "huge corpora" that aren't named.
#load "../../../tools/build_common.jai";

Remote :: struct {
    url: string;
    sha256: string;
    path: string;
}

Model :: struct {
    name: string;
    size: string;
    files: [] Remote;
}

KWS_DIR :: "sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01";

MODELS :: Model.[
    .{ "offline", "28 MB, zipformer transducer, English", .[
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-zipformer-small-en-2023-06-26/resolve/e8add5377a6cb7b629b5a0e08d6afe7a73442814/encoder-epoch-99-avg-1.int8.onnx", "3a6ac78a31cc2c60ca8c1e2e2f43c878fbbcaf051ada4900e0a42ef8ba53d375", "sherpa-onnx-zipformer-small-en-2023-06-26/encoder-epoch-99-avg-1.int8.onnx" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-zipformer-small-en-2023-06-26/resolve/e8add5377a6cb7b629b5a0e08d6afe7a73442814/decoder-epoch-99-avg-1.int8.onnx", "f462ab9189ba6f9b2658774e6bf3d651913de54a3833655dc5e093e2f5e4c2b6", "sherpa-onnx-zipformer-small-en-2023-06-26/decoder-epoch-99-avg-1.int8.onnx" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-zipformer-small-en-2023-06-26/resolve/e8add5377a6cb7b629b5a0e08d6afe7a73442814/joiner-epoch-99-avg-1.int8.onnx", "6b183b6ec656e4d3ca6b86d0aeca992dac14df80aae6b416d7c068d0ff2bd4d7", "sherpa-onnx-zipformer-small-en-2023-06-26/joiner-epoch-99-avg-1.int8.onnx" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-zipformer-small-en-2023-06-26/resolve/e8add5377a6cb7b629b5a0e08d6afe7a73442814/tokens.txt", "49e3c2646595fd907228b3c6787069658f67b17377c60aeb8619c4551b2316fb", "sherpa-onnx-zipformer-small-en-2023-06-26/tokens.txt" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/resolve/d42f2d9f7ca24806fb667456a18a9f1b60f70d16/test_wavs/0.wav", "6bc58a4efdf20daac252b6b1502632601a71efe0308f6757dc1eda34891a7e4f", "sherpa-onnx-zipformer-small-en-2023-06-26/test_wavs/0.wav" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/resolve/d42f2d9f7ca24806fb667456a18a9f1b60f70d16/test_wavs/1.wav", "5143a6ba93c4b274e2c4ac22deb75c2c48936c853f0519add1de828b6c79cc5a", "sherpa-onnx-zipformer-small-en-2023-06-26/test_wavs/1.wav" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/resolve/d42f2d9f7ca24806fb667456a18a9f1b60f70d16/test_wavs/8k.wav", "f6f3c8b33e2534cdc154fe773ad2750f1f6a2ca5096179cdf037ae782456613e", "sherpa-onnx-zipformer-small-en-2023-06-26/test_wavs/8k.wav" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/resolve/d42f2d9f7ca24806fb667456a18a9f1b60f70d16/test_wavs/trans.txt", "b9ac44e7b794abb1a2d5faf0005e98a665971e7ac2ed15435832cc34edaa9100", "sherpa-onnx-zipformer-small-en-2023-06-26/test_wavs/trans.txt" },
    ] },
    .{ "online", "44 MB, streaming zipformer transducer, English", .[
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/resolve/d42f2d9f7ca24806fb667456a18a9f1b60f70d16/encoder-epoch-99-avg-1.int8.onnx", "3810755ce7c3ab26b42a8bcf39d191308fa27fb0f53358823ba46141d03b7eb3", "sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/encoder-epoch-99-avg-1.int8.onnx" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/resolve/d42f2d9f7ca24806fb667456a18a9f1b60f70d16/decoder-epoch-99-avg-1.onnx", "45a7f940ecfb53d89fa270ad11b88b961e53a317203eb24b1c8e95ed208b0f30", "sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/decoder-epoch-99-avg-1.onnx" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/resolve/d42f2d9f7ca24806fb667456a18a9f1b60f70d16/joiner-epoch-99-avg-1.int8.onnx", "e085d73b593cf9b0707f370dbd656d58327d3fe36d80d849202ef81df02cb01e", "sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/joiner-epoch-99-avg-1.int8.onnx" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/resolve/d42f2d9f7ca24806fb667456a18a9f1b60f70d16/tokens.txt", "49e3c2646595fd907228b3c6787069658f67b17377c60aeb8619c4551b2316fb", "sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/tokens.txt" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/resolve/d42f2d9f7ca24806fb667456a18a9f1b60f70d16/test_wavs/0.wav", "6bc58a4efdf20daac252b6b1502632601a71efe0308f6757dc1eda34891a7e4f", "sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/test_wavs/0.wav" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/resolve/d42f2d9f7ca24806fb667456a18a9f1b60f70d16/test_wavs/1.wav", "5143a6ba93c4b274e2c4ac22deb75c2c48936c853f0519add1de828b6c79cc5a", "sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/test_wavs/1.wav" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/resolve/d42f2d9f7ca24806fb667456a18a9f1b60f70d16/test_wavs/8k.wav", "f6f3c8b33e2534cdc154fe773ad2750f1f6a2ca5096179cdf037ae782456613e", "sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/test_wavs/8k.wav" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/resolve/d42f2d9f7ca24806fb667456a18a9f1b60f70d16/test_wavs/trans.txt", "b9ac44e7b794abb1a2d5faf0005e98a665971e7ac2ed15435832cc34edaa9100", "sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/test_wavs/trans.txt" },
    ] },
    .{ "online-fp32", "90 MB, the same model's encoder and joiner in 32-bit floats, beside `online`: exact tests use them", .[
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/resolve/d42f2d9f7ca24806fb667456a18a9f1b60f70d16/encoder-epoch-99-avg-1.onnx", "f77a22f4ff94604e1afb2aeb13504d7699363528c047c97d3436087c95c9b659", "sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/encoder-epoch-99-avg-1.onnx" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/resolve/d42f2d9f7ca24806fb667456a18a9f1b60f70d16/joiner-epoch-99-avg-1.onnx", "343e17dffa4f386ca206e00d3c406908f68f473c3d35968d6c3cddd5b8559a94", "sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/joiner-epoch-99-avg-1.onnx" },
    ] },
    .{ "keywords", "6 MB, zipformer keyword spotter, English", .[
        .{ "https://huggingface.co/mobilebytesensei/sherpa-onnx-kws-zipformer-gigaspeech-3.3M/resolve/e8ca74a794ce66e38a100e7c60c0214189ff4100/encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx", "1e721676515bcd42a186979733981213c66c80db680e1cc582dfedf3be76e678", "sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01/encoder-epoch-12-avg-2-chunk-16-left-64.int8.onnx" },
        .{ "https://huggingface.co/mobilebytesensei/sherpa-onnx-kws-zipformer-gigaspeech-3.3M/resolve/e8ca74a794ce66e38a100e7c60c0214189ff4100/decoder-epoch-12-avg-2-chunk-16-left-64.onnx", "f61ebd3eed3773a44d088d53dfae92dbb6aec4839f4dcaee2d402414741663a3", "sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01/decoder-epoch-12-avg-2-chunk-16-left-64.onnx" },
        .{ "https://huggingface.co/mobilebytesensei/sherpa-onnx-kws-zipformer-gigaspeech-3.3M/resolve/e8ca74a794ce66e38a100e7c60c0214189ff4100/joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx", "eae9da0c7e1e6c6a3f4cc42d167899c388f6c6701b94cb96320e4f55df79624c", "sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01/joiner-epoch-12-avg-2-chunk-16-left-64.int8.onnx" },
        .{ "https://huggingface.co/mobilebytesensei/sherpa-onnx-kws-zipformer-gigaspeech-3.3M/resolve/e8ca74a794ce66e38a100e7c60c0214189ff4100/tokens.txt", "fd2ded4050a55d2b1578870ba8697d02371980217806b7558bd0a5cc60f3ba53", "sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01/tokens.txt" },
    ] },
    .{ "vad", "2 MB, Silero VAD v5", .[
        .{ "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad_v5.onnx", "6b99cbfd39246b6706f98ec13c7c50c6b299181f2474fa05cbc8046acc274396", "silero_vad_v5.onnx" },
    ] },
    .{ "speaker", "22 MB, NeMo SpeakerNet embeddings", .[
        .{ "https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/nemo_en_speakerverification_speakernet.onnx", "d204dc8aac0014b8543f05fc8e310510c7022bc65b6452c203ec205ef7a66b23", "nemo_en_speakerverification_speakernet.onnx" },
    ] },
    .{ "whisper", "104 MB, OpenAI's Whisper tiny.en", .[
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-whisper-tiny.en/resolve/d026532c022fa99fd789d6b32446a1df7b6bfc43/tiny.en-encoder.int8.onnx", "0ce578b827c94a961aacb8fa14b02f096504b337e5c94be37c36238cbe3e8bc6", "sherpa-onnx-whisper-tiny.en/tiny.en-encoder.int8.onnx" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-whisper-tiny.en/resolve/d026532c022fa99fd789d6b32446a1df7b6bfc43/tiny.en-decoder.int8.onnx", "06c0e6ff6348d427e51839219d1c886c18cfdf411e629e33f5e1679bff9c1527", "sherpa-onnx-whisper-tiny.en/tiny.en-decoder.int8.onnx" },
        .{ "https://huggingface.co/csukuangfj/sherpa-onnx-whisper-tiny.en/resolve/d026532c022fa99fd789d6b32446a1df7b6bfc43/tiny.en-tokens.txt", "306cd27f03c1a714eca7108e03d66b7dc042abe8c258b44c199a7ed9838dd930", "sherpa-onnx-whisper-tiny.en/tiny.en-tokens.txt" },
    ] },
    .{ "voice", "64 MB, Piper voice, en_US-kristin-medium, without a lexicon", .[
        .{ "https://huggingface.co/csukuangfj/vits-piper-en_US-kristin-medium/resolve/6fdc68249ba2b1b41c1c42ec74341d1599e2c96e/en_US-kristin-medium.onnx", "f9a5c375c70ddc33ccdb3969c76a4d7cc5255ac08119a312b0034a1d07041be6", "vits-piper-en_US-kristin-medium/en_US-kristin-medium.onnx" },
        .{ "https://huggingface.co/csukuangfj/vits-piper-en_US-kristin-medium/resolve/6fdc68249ba2b1b41c1c42ec74341d1599e2c96e/tokens.txt", "ef3a7e4a8d1af0c9d4dc45aaae1a6242ebe24a7ed6f3d025a49eb29682784c6d", "vits-piper-en_US-kristin-medium/tokens.txt" },
        .{ "https://huggingface.co/csukuangfj/vits-piper-en_US-kristin-medium/resolve/6fdc68249ba2b1b41c1c42ec74341d1599e2c96e/MODEL_CARD", "8c181b1d5f7d8152b914faab941fcbe6b8f0495e63e5189d6f27b8c68c8393fc", "vits-piper-en_US-kristin-medium/MODEL_CARD" },
    ] },
    .{ "tts", "70 MB, the same voice with upstream's English lexicon, whose license isn't stated", .[
        .{ "https://huggingface.co/csukuangfj/vits-piper-en_US-kristin-medium/resolve/6fdc68249ba2b1b41c1c42ec74341d1599e2c96e/en_US-kristin-medium.onnx", "f9a5c375c70ddc33ccdb3969c76a4d7cc5255ac08119a312b0034a1d07041be6", "vits-piper-en_US-kristin-medium/en_US-kristin-medium.onnx" },
        .{ "https://huggingface.co/csukuangfj/vits-piper-en_US-kristin-medium/resolve/6fdc68249ba2b1b41c1c42ec74341d1599e2c96e/tokens.txt", "ef3a7e4a8d1af0c9d4dc45aaae1a6242ebe24a7ed6f3d025a49eb29682784c6d", "vits-piper-en_US-kristin-medium/tokens.txt" },
        .{ "https://huggingface.co/csukuangfj/vits-piper-en_US-kristin-medium/resolve/6fdc68249ba2b1b41c1c42ec74341d1599e2c96e/MODEL_CARD", "8c181b1d5f7d8152b914faab941fcbe6b8f0495e63e5189d6f27b8c68c8393fc", "vits-piper-en_US-kristin-medium/MODEL_CARD" },
        .{ "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/lexicon-en-us.txt", "8b67ae549a465eee78f92ecb74644ad90c3c58ce65f19c68baf85878a10ef73a", "vits-piper-en_US-kristin-medium/lexicon-en-us.txt" },
    ] },
    .{ "amy", "70 MB, another Piper voice, which tests/demo uses; its license isn't stated, so `all` leaves it out", .[
        .{ "https://huggingface.co/csukuangfj/vits-piper-en_US-amy-low/resolve/76da6ca287517a49f58b943c4c4fdb0c1e94d61f/en_US-amy-low.onnx", "8275b02c37c4ce6483b26a91704807e6de0c3f0bf8068e5d3b3598ab0da4253e", "vits-piper-en_US-amy-low/en_US-amy-low.onnx" },
        .{ "https://huggingface.co/csukuangfj/vits-piper-en_US-amy-low/resolve/76da6ca287517a49f58b943c4c4fdb0c1e94d61f/tokens.txt", "42d1a69ed2b91a51928a711aa228ed9f3dc021c6d359a3e9c4f37eb1d20f80bd", "vits-piper-en_US-amy-low/tokens.txt" },
        .{ "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/lexicon-en-us.txt", "8b67ae549a465eee78f92ecb74644ad90c3c58ce65f19c68baf85878a10ef73a", "vits-piper-en_US-amy-low/lexicon-en-us.txt" },
    ] },
];

// Upstream's keywords.txt for the example keywords, which the mirror leaves out. It names sounds, not spelling.
KEYWORDS_TXT :: #string END
▁HE LL O ▁WORLD
▁HI ▁GO O G LE
▁HE Y ▁S I RI
▁A LE X A
▁LOVE ▁AND ▁P E A CE
▁PLAY ▁MU S IC
▁GO ▁HOME
▁HA PP Y ▁NEW ▁YEAR
▁ME R RY ▁ CH R IST MA S
END;

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);

    dir := "models";
    wanted: [..] string;
    for get_command_line_arguments() {
        if it_index == 0 continue; // the program's own name, when compiled
        if begins_with(it, "dir=") dir = slice(it, 4, it.count - 4);
        else array_add(*wanted, it);
    }
    if !wanted.count {
        print("Say which models you want: all");
        for MODELS print(", %", it.name);
        print("\n");
        for MODELS print("  %: %\n", it.name, it.size);
        exit(1);
    }
    for name: wanted {
        known := name == "all";
        for MODELS if it.name == name known = true;
        if !known die("no model called %", name);
    }
    for model: MODELS {
        wants := (array_find(wanted, "all") && model.name != "amy") || array_find(wanted, model.name);
        if !wants continue;
        print("-- % (%)\n", model.name, model.size);
        for model.files fetch_file(it, dir);
        if model.name == "keywords" {
            path := tprint("%/%/keywords.txt", dir, KWS_DIR);
            if !file_exists(path) write_entire_file(path, KEYWORDS_TXT);
        }
    }
    print("Models are in %\n", dir);
}

fetch_file :: (file: Remote, dir: string) {
    path := tprint("%/%", dir, file.path);
    if file_exists(path) {
        if matches(path, file.sha256) {
            print("have %\n", path);
            return;
        }
        print("% is damaged; fetching it again\n", path);
    }
    make_directory_if_it_does_not_exist(path_strip_filename(path), recursive = true);
    download(file.url, path);
    if !matches(path, file.sha256) {
        if !is_offline() file_delete(path);
        die("% does not have the expected SHA-256 (%)", file.url, file.sha256);
    }
}

matches :: (path: string, sha256: string) -> bool {
    bytes, ok := read_entire_file(path);
    if !ok return false;
    defer free(bytes);
    return sha256_hex(cast([] u8) bytes) == sha256;
}
