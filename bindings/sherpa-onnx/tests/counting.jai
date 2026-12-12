// What several files of tests here use: an allocator that counts, for who allocates and who frees; comparisons of numbers;
// and where the models are.
#import "Basic";
#import "Math";
#import "File_Utilities";
#import "Extensions/Testing";

// False for a NaN too, on the official compiler as well: docs/OFFICIAL_JAI_COMPATIBILITY.md, entry 49.
within :: (got: float32, want: float32, tolerance: float32) -> bool {
    difference := abs(got - want);
    if !(difference == difference && difference <= tolerance) return false;
    return true;
}

Counts :: struct {
    allocs: int;
    frees: int;
    live: int;
}

counting :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
    c := cast(*Counts) data;
    if mode == .ALLOCATE {
        c.allocs += 1;
        c.live += 1;
    } else if mode == .FREE && old_memory {
        c.frees += 1;
        c.live -= 1;
    } else if mode == .RESIZE {
        if !old_memory {
            c.allocs += 1;
            c.live += 1;
        }
    }
    return context.default_allocator.proc(mode, size, old_size, old_memory, context.default_allocator.data);
}

expect_times :: (got: [] float32, want: [] float32, tolerance: float32, loc := #caller_location) {
    expect(got.count == want.count, tprint("% times, not %", got.count, want.count), loc = loc);
    for 0..min(got.count, want.count) - 1 expect(within(got[it], want[it], tolerance), tprint("time % is %, not %", it, got[it], want[it]), loc = loc);
}

// ---- Models ----

ONLINE_DIR :: "sherpa-onnx-streaming-zipformer-en-20M-2023-02-17";
OFFLINE_DIR :: "sherpa-onnx-zipformer-small-en-2023-06-26";
KWS_DIR :: "sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01";
PIPER_DIR :: "vits-piper-en_US-kristin-medium";
SPEAKER :: "nemo_en_speakerverification_speakernet.onnx";
VAD_FILE :: "silero_vad_v5.onnx";

model_path :: (name: string) -> string {
    root := environment_variable("SHERPA_ONNX_MODELS");
    if !root root = tprint("%../models", #filepath);
    return tprint("%/%", root, name);
}

// The folder with the recordings: the streaming model's, or the offline model's, which has the same files.
clips_path :: () -> string {
    clips := model_path(ONLINE_DIR);
    if !file_exists(clips) clips = model_path(OFFLINE_DIR);
    return clips;
}

// Ends the test if `path` isn't there.
need_model :: (t: *Test, path: string) #expand {
    if !file_exists(path) {
        if environment_variable("JAI_LIBS_REQUIRE_TEST_MODELS") require(false, tprint("no model at %, and JAI_LIBS_REQUIRE_TEST_MODELS is set", path));
        skip(t, tprint("no model at %; fetch models with tools/fetch_model.jai", path));
    }
}

// The value of an environment variable, or "" if it isn't set. In temporary storage on Windows.
#if OS == .WINDOWS {
    Windows_Utf8 :: #import "Windows_Utf8";
    kernel32 :: #system_library "kernel32";
    GetEnvironmentVariableW :: (name: *u16, buffer: *u16, size: u32) -> u32 #foreign kernel32;

    environment_variable :: (name: string) -> string {
        buffer: [4096] u16;
        wide := Windows_Utf8.utf8_to_wide(name,, temp);
        count := GetEnvironmentVariableW(wide, buffer.data, buffer.count);
        if count == 0 || count >= buffer.count return "";
        value := Windows_Utf8.wide_to_utf8(buffer.data, cast(s32) count,, temp);
        return value;
    }
} else {
    Posix :: #import "POSIX";

    environment_variable :: (name: string) -> string {
        value := Posix.getenv(temp_c_string(name));
        if !value return "";
        return to_string(value);
    }
}
