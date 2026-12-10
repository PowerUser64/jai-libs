// Checks that this binding and sherpa-onnx work in one program: both run inference, alternately and at the same time,
// with two separate ONNX Runtimes on Linux and macOS, where sherpa-onnx has its own inside, and one shared on Windows.
// Needs sherpa-onnx's archive and its offline model:
//   (cd ../sherpa-onnx && jaic tools/fetch.jai -exe .build/fetch && .build/fetch && jaic tools/fetch_model.jai -exe .build/fetch_model && .build/fetch_model offline)
//   jaic tools/check_with_sherpa.jai -import_dir .. -exe .build/check_with_sherpa && .build/check_with_sherpa
// Set SHERPA_ONNX_MODELS to use a model folder other than ../sherpa-onnx/models. Exits 1 on any failure.
#import "Basic";
#import "Thread";
#import "File_Utilities";
#import "Extensions/Environment";
Ort :: #import "onnxruntime";
Sherpa :: #import "sherpa-onnx";

OFFLINE_DIR :: "sherpa-onnx-zipformer-small-en-2023-06-26";
TRANSCRIPT_0 :: "AFTER EARLY NIGHTFALL THE YELLOW LAMPS WOULD LIGHT UP HERE AND THERE THE SQUALID QUARTER OF THE BROTHELS";

failures := 0;

check :: (ok: bool, what: string, args: ..Any) {
    print("%  ", ifx ok then "ok  " else "FAIL");
    print(what, ..args);
    print("\n");
    if !ok failures += 1;
}

main :: () {
    root := environment_variable("SHERPA_ONNX_MODELS");
    if !root root = tprint("%../../sherpa-onnx/models", #filepath);
    folder := tprint("%/%", root, OFFLINE_DIR);
    if !file_exists(folder) {
        print("FAIL  no sherpa-onnx model at %; fetch it with sherpa-onnx's tools/fetch_model.jai offline\n", folder);
        exit(1);
    }

    ours_version := Ort.onnxruntime_version();
    their_version := Sherpa.sherpa_onnxruntime_version();
    print("this binding's ONNX Runtime: %\n", ours_version);
    print("sherpa-onnx's ONNX Runtime:  %\n", their_version);
    // On Linux and macOS sherpa-onnx's ONNX Runtime is its own, private copy, the one it was built with. On Windows its
    // archive leaves ONNX Runtime out, and it uses this binding's (see the README); sherpa-onnx's tests/linking.jai
    // checks the archives. The text's address can't tell copies apart: linkers merge identical string constants.
    #if OS == .WINDOWS {
        check(their_version == ours_version, "sherpa-onnx uses this binding's ONNX Runtime");
    } else {
        check(their_version == "1.28.2", "sherpa-onnx has its own ONNX Runtime 1.28.2");
    }

    // Ours first, so its ONNX Runtime environment exists before sherpa-onnx starts its own.
    check(ours_adds(), "this binding runs a model");

    config, config_error := Sherpa.offline_config_from_folder(folder);
    check(config_error == "", "sherpa-onnx config: %", config_error);
    recognizer, error := Sherpa.open_recognizer(config);
    defer Sherpa.close(*recognizer);
    check(error == "", "sherpa-onnx opens its recognizer: %", error);
    wave := Sherpa.read_wave(tprint("%/test_wavs/0.wav", folder));
    defer Sherpa.close(*wave);
    check(wave.handle != null, "sherpa-onnx reads its clip");
    if failures exit(1);

    text := Sherpa.transcribe(recognizer, wave,, temp);
    check(text == TRANSCRIPT_0, "sherpa-onnx transcribes: \"%\"", text);
    check(ours_adds(), "this binding runs a model after sherpa-onnx has");

    // Both at once: sherpa-onnx on a thread, ours here.
    Job :: struct {
        recognizer: *Sherpa.Offline_Recognizer;
        wave: *Sherpa.Sherpa_Wave;
        right: int;
    }
    job := Job.{ *recognizer, *wave, 0 };
    thread: Thread;
    thread_init(*thread, (thread: *Thread) -> s64 {
        j := cast(*Job) thread.data;
        for 1..3 if Sherpa.transcribe(j.recognizer.*, j.wave.*,, temp) == TRANSCRIPT_0 j.right += 1;
        return 0;
    });
    thread.data = *job;
    thread_start(*thread);
    ours_right := 0;
    for 1..200 if ours_adds() ours_right += 1;
    thread_is_done(*thread, -1);
    thread_deinit(*thread);
    check(job.right == 3, "sherpa-onnx transcribed correctly % of 3 times while this binding ran", job.right);
    check(ours_right == 200, "this binding ran correctly % of 200 times while sherpa-onnx ran", ours_right);

    if failures {
        print("% FAILED\n", failures);
        exit(1);
    }
    print("both ONNX Runtimes work in one program\n");
}

// Y = A + B through this binding, checked against Jai's sum.
ours_adds :: () -> bool {
    session, error := Ort.open_session(ADD_MODEL);
    defer Ort.close(*session);
    if error.kind {
        print("%\n", Ort.error_text(error));
        return false;
    }
    a := float32.[1, 2, 3, 4, 5, 6];
    b := float32.[0.5, -1, 10, 100, -6, 0.25];
    ta:, error = Ort.make_tensor(a, .[2, 3]);
    defer Ort.close(*ta);
    tb:, error = Ort.make_tensor(b, .[2, 3]);
    defer Ort.close(*tb);
    outputs:, error = Ort.run(session, .[.{ "A", ta }, .{ "B", tb }]);
    defer Ort.close(*outputs);
    if error.kind {
        print("%\n", Ort.error_text(error));
        return false;
    }
    c:, error = Ort.tensor_data(outputs[0], float32);
    if error.kind || c.count != 6 return false;
    for c if it != a[it_index] + b[it_index] return false;
    return true;
}

// C = A + B, float32 [2, 3]: tests/models.jai's add_model.
ADD_MODEL :: u8.[
    0x08, 0x08, 0x12, 0x0e, 0x6a, 0x61, 0x69, 0x2d, 0x6c, 0x69, 0x62, 0x73, 0x20, 0x74, 0x65, 0x73, 0x74, 0x73, 0x3a, 0x5c, 0x0a, 0x15, 0x0a, 0x01,
    0x41, 0x0a, 0x01, 0x42, 0x12, 0x01, 0x43, 0x1a, 0x05, 0x6e, 0x6f, 0x64, 0x65, 0x30, 0x22, 0x03, 0x41, 0x64, 0x64, 0x12, 0x04, 0x74, 0x65, 0x73,
    0x74, 0x5a, 0x13, 0x0a, 0x01, 0x41, 0x12, 0x0e, 0x0a, 0x0c, 0x08, 0x01, 0x12, 0x08, 0x0a, 0x02, 0x08, 0x02, 0x0a, 0x02, 0x08, 0x03, 0x5a, 0x13,
    0x0a, 0x01, 0x42, 0x12, 0x0e, 0x0a, 0x0c, 0x08, 0x01, 0x12, 0x08, 0x0a, 0x02, 0x08, 0x02, 0x0a, 0x02, 0x08, 0x03, 0x62, 0x13, 0x0a, 0x01, 0x43,
    0x12, 0x0e, 0x0a, 0x0c, 0x08, 0x01, 0x12, 0x08, 0x0a, 0x02, 0x08, 0x02, 0x0a, 0x02, 0x08, 0x03, 0x42, 0x04, 0x0a, 0x00, 0x10, 0x11,
];
