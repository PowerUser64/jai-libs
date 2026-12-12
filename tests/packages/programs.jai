// The first example each library's manifest runs: the small program check.jai builds and runs against its package.
first_program :: (lib: string) -> string {
    if lib == {
        case "audio-unit"; return "hello";
        case "blake3"; return "hello";
        case "box2d"; return "hello";
        case "chromaprint"; return "hello";
        case "clap"; return "hello";
        case "ebur128"; return "hello";
        case "faust"; return "hello";
        case "ffmpeg"; return "hello";
        case "ggml"; return "hello";
        case "git2"; return "hello";
        case "kbtextshape"; return "hello";
        case "llama"; return "hello";
        case "llvm-faust"; return "hello";
        case "lv2"; return "hello";
        case "miniaudio"; return "list_devices";
        case "onnxruntime"; return "hello";
        case "opus"; return "hello";
        case "rnnoise"; return "hello";
        case "sherpa-onnx"; return "hello";
        case "sodium"; return "hello";
        case "soloud"; return "hello";
        case "soxr"; return "hello";
        case "sqlite"; return "hello";
        case "taglib"; return "hello";
        case "tree-sitter"; return "hello";
        case "vst3"; return "hello";
        case "whisper"; return "hello";
        case "zstd"; return "hello";
        case "dsp"; return "hello";
        case "font"; return "hello";
        case "midi"; return "hello";
        case "realtime"; return "hello";
        case "shell"; return "find_large_files";
        case "testkit"; return "hello";
        case "uniform"; return "hello";
        case "staffpad-timestretch"; return "hello";
    }
    print("FAIL  no program named for %: add it to tests/packages/programs.jai, or add tests/packages/%.jai\n", lib, lib);
    exit(1);
    return "";
}
