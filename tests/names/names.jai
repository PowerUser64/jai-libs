// Every library imported plainly, into one scope, as a user's program would: a name two of them export, or one shares
// with the stdlib, is ambiguous here and stops the compile, or silently means the wrong thing, which the checks below
// catch. Then each procedure that once clashed is called by its plain name. Build and run from the repo root, after
// `jaic build.jai -interp -- libs`:
//   jaic tests/names/names.jai -import_dir bindings -import_dir libs -exe tests/names/names.exe && tests/names/names.exe
//
// What clashed, and what each is called now:
//   use_context_logger   box2d, sqlite, onnxruntime  ->  use_box2d_context_logger, use_sqlite_context_logger,
//                                                        use_onnxruntime_context_logger (as ffmpeg's and ggml's were)
//   onnxruntime_version  sherpa-onnx, onnxruntime    ->  sherpa-onnx's is sherpa_onnxruntime_version
//   Event, Event_Kind    audio-plugin, and the stdlib's Input (Event) and Extensions/Http (Event, Event_Kind)
//                                                    ->  Plugin_Event, Plugin_Event_Kind, and Note -> Plugin_Note
//
// A new library goes in the import list. ports/staffpad-timestretch is GPL and stays out, as everywhere.
#import "Basic";

#import "audio-unit";
#import "blake3";
#import "box2d";
#import "chromaprint";
#import "clap";
#import "dear-imgui";
#import "dear-imgui/software";
#import "ebur128";
#import "faust";
#import "ffmpeg";
#import "ggml";
#import "git2";
#import "kbtextshape";
#import "llama";
#import "llvm-faust";
#import "lv2";
#import "miniaudio";
#import "onnxruntime";
#import "opus";
#import "rnnoise";
#import "sherpa-onnx";
#import "sodium";
#import "soloud";
#import "soxr";
#import "sqlite";
#import "taglib";
#import "tree-sitter";
#import "vst3";
#import "whisper";
#import "zstd";
#import "audio-plugin";
#import "dsp";
#import "font";
#import "midi";
#import "realtime";
#import "shell";
#import "testkit";
#import "uniform";

// After the libraries: when two modules export a type of the same name, the first import silently wins, so a library
// exporting an Event of its own would win here and break the Input check in main.
#import "Input";

// audio-plugin beside Extensions/Http, which can't share this scope with Input: both export an Event.
With_Http :: #import,file "with_http.jai";

// The old names are gone from every library. (`Event` stays: it's Input's, and checked in main.)
#assert !#exists(use_context_logger);
#assert !#exists(Event_Kind);
#assert !#exists(Note);

failures := 0;
slider_value: float;

check :: (ok: bool, what: string) {
    print("%  %\n", ifx ok then "ok  " else "FAIL", what);
    if !ok failures += 1;
}

main :: () {
    // Each library's logger hook, by its plain name. They only install a hook: nothing is logged here.
    use_box2d_context_logger();
    check(true, "box2d: use_box2d_context_logger");
    check(use_sqlite_context_logger().kind == .NONE, "sqlite: use_sqlite_context_logger");
    use_onnxruntime_context_logger();
    check(true, "onnxruntime: use_onnxruntime_context_logger");
    use_ffmpeg_context_logger();
    check(true, "ffmpeg: use_ffmpeg_context_logger");
    use_ggml_context_logger();
    check(true, "ggml: use_ggml_context_logger");

    // onnxruntime_version is the onnxruntime binding's alone; sherpa-onnx reports the same onnxruntime by its own name.
    ours := onnxruntime_version();
    theirs := sherpa_onnxruntime_version();
    check(ours == "1.28.2", tprint("onnxruntime: onnxruntime_version is 1.28.2 (%)", ours));
    check(theirs == ours, tprint("sherpa-onnx: sherpa_onnxruntime_version is the same (%)", theirs));

    // A plain Event is Input's, whatever the import order: these fields exist only on it.
    key: Event;
    key.type = .KEYBOARD;
    key.key_code = .ENTER;
    check(key.type == Event_Type.KEYBOARD && key.key_code == .ENTER, "Input: a plain Event is Input's");

    // audio-plugin's events, by their new names.
    note := Plugin_Event.{kind = .NOTE_ON, time = 3, note = Plugin_Note.{key = 60, velocity = 0.5}};
    check(note.kind == Plugin_Event_Kind.NOTE_ON && note.note.key == 60 && note.note.note_id == -1, "audio-plugin: Plugin_Event, Plugin_Event_Kind, Plugin_Note");

    // Dear ImGui's short names, with everything else imported too.
    ui := create_imgui();
    begin_frame(*ui, 100, 100);
    window("Names", #code { text("% %", 1, 2); slider("Slider", *slider_value, 0, 1); separator(); same_line(); button("Button"); });
    frame := end_frame(*ui);
    check(frame.size.x == 100, "dear-imgui: window, text, slider, separator, same_line and button");
    close(*ui);

    check(With_Http.check_http(), "Extensions/Http: a plain Event and Event_Kind are Http's beside audio-plugin");

    // Every library's no-argument procedures, by their plain names: these can't resolve by type, so each needs its own.
    check(chromaprint_version().count > 0, "chromaprint_version");
    check(imgui_version().count > 0, "imgui_version");
    check(faust_version().count > 0, "faust_version");
    check(ffmpeg_version().count > 0, "ffmpeg_version");
    check(ggml_version().count > 0, "ggml_version");
    check(kbtextshape_version().count > 0, "kbtextshape_version");
    check(llama_version().count > 0, "llama_version");
    check(llvm_version() > 0, "llvm_version");
    check(miniaudio_version().count > 0, "miniaudio_version");
    check(opus_version().count > 0, "opus_version");
    check(sherpa_version().count > 0, "sherpa_version");
    check(sodium_version().count > 0, "sodium_version");
    check(soloud_version() > 0, "soloud_version");
    check(soxr_version().count > 0, "soxr_version");
    check(sqlite_version().count > 0, "sqlite_version");
    check(taglib_version().count > 0, "taglib_version");
    check(whisper_version().count > 0, "whisper_version");
    check(zstd_version().count > 0, "zstd_version");
    check(dsp_version().count > 0, "dsp_version");
    check(uniform_version().count > 0, "uniform_version");
    check(font_version().count > 0, "font_version");
    check(midi_version().count > 0, "midi_version");
    check(realtime_version().count > 0, "realtime_version");
    check(testkit_version().count > 0, "testkit_version");

    if failures { print("% FAILED\n", failures); exit(1); }
    print("every library's names import together\n");
}
