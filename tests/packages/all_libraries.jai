// Uses every library in the all-libraries package in one program, on one link line: a clash shows up as a link failure, and
// a missing or broken archive as a link failure or a wrong value here. check.jai fails if a library in the package isn't
// imported here, so a new library has to be added. Each line calls real code in its library.
#import "Basic";
Audio_Unit  :: #import "audio-unit";
Blake3      :: #import "blake3";
Box2d       :: #import "box2d";
Chromaprint :: #import "chromaprint";
Clap        :: #import "clap";
Ebur128     :: #import "ebur128";
Faust       :: #import "faust";
Ffmpeg      :: #import "ffmpeg";
Ggml        :: #import "ggml";
Git2        :: #import "git2";
Kb          :: #import "kbtextshape";
Llama       :: #import "llama";
Llvm        :: #import "llvm-faust";
Lv2         :: #import "lv2";
Miniaudio   :: #import "miniaudio";
Onnx        :: #import "onnxruntime";
Opus        :: #import "opus";
Rnnoise     :: #import "rnnoise";
Sherpa      :: #import "sherpa-onnx";
Sodium      :: #import "sodium";
Soloud      :: #import "soloud";
Soxr        :: #import "soxr";
Sqlite      :: #import "sqlite";
Taglib      :: #import "taglib";
Tree_Sitter :: #import "tree-sitter";
Vst3        :: #import "vst3";
Whisper     :: #import "whisper";
Zstd        :: #import "zstd";
Plugin      :: #import "audio-plugin";
Dsp         :: #import "dsp";
Font        :: #import "font";
Midi        :: #import "midi";
Realtime    :: #import "realtime";
Shell       :: #import "shell";
Testkit     :: #import "testkit";
Uniform     :: #import "uniform";

failures := 0;

check :: (ok: bool, what: string) {
    print("%  %\n", ifx ok then "ok  " else "FAIL", what);
    if !ok failures += 1;
}

main :: () {
    check(Audio_Unit.four_char_text(0x61756678) == "aufx", "audio-unit: four_char_text");
    check(Blake3.to_hex(Blake3.hash("")) == "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262", "blake3: empty-input vector");
    major := Box2d.box2d_version();
    check(major == 3, "box2d: version");
    check(Chromaprint.chromaprint_version().count > 0, "chromaprint: version");
    check(Clap.clap_version_is_compatible(Clap.clap_header_version()), "clap: header version");
    check(Ebur128.ebur128_version() == "1.2.6", "ebur128: version");
    check(Faust.faust_version().count > 0, "faust: version");
    check(Ffmpeg.ffmpeg_version().count > 0, "ffmpeg: version");
    check(Ggml.ggml_version() == "1.0.0", "ggml: version");
    check(Git2.git2_version().count > 0, "git2: version");
    check(Kb.kbtextshape_version() == "2.33", "kbtextshape: version");
    check(Llama.llama_version() == "1.0.0", "llama: version");
    llvm_major := Llvm.llvm_version();
    check(llvm_major == 23, "llvm-faust: version");
    check(size_of(Lv2.Lv2.Descriptor) > 0, "lv2: types");
    check(Miniaudio.miniaudio_version().count > 0, "miniaudio: version");
    check(Onnx.onnxruntime_version().count > 0, "onnxruntime: version");
    check(Opus.opus_version() == "libopus 1.6.1", "opus: version");
    check(Rnnoise.rnnoise_simd().count > 0, "rnnoise: code path");
    check(Sherpa.sherpa_version().count > 0, "sherpa-onnx: version");
    check(Sodium.sodium_version().count > 0, "sodium: version");
    check(Soloud.soloud_version() > 0, "soloud: version");
    check(Soxr.soxr_version().count > 0, "soxr: version");
    check(Sqlite.sqlite_version().count > 0, "sqlite: version");
    check(Taglib.taglib_version().count > 0, "taglib: version");
    ts_parser, ts_error := Tree_Sitter.make_parser(Tree_Sitter.language(.C));
    check(ts_error.kind == .NONE, "tree-sitter: a parser for C");
    Tree_Sitter.close(*ts_parser);
    // A TUID's first word is stored little-endian on Windows, where it's COM's GUID, and big-endian elsewhere.
    tuid := Vst3.make_tuid(0x01020304, 0, 0, 0);
    check(tuid[0] == cast(u8) (ifx OS == .WINDOWS then 4 else 1), "vst3: make_tuid");
    check(Whisper.whisper_version() == "1.9.6", "whisper: version");
    check(Zstd.zstd_version().count > 0, "zstd: version");
    info: Plugin.Plugin_Info;
    check(info.id.count == 0, "audio-plugin: types");
    check(Dsp.dsp_version().count > 0, "dsp: version");
    check(Font.font_version().count > 0, "font: version");
    check(Midi.midi_version().count > 0, "midi: version");
    check(Realtime.realtime_version().count > 0, "realtime: version");
    check(Testkit.testkit_version().count > 0, "testkit: version");
    check(Uniform.uniform_version().count > 0, "uniform: version");
    check(Shell.split_lines("a\nb").count == 2, "shell: split_lines");
    if failures { print("% FAILED\n", failures); exit(1); }
    print("every library works\n");
}
