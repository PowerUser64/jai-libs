// miniaudio: live audio in and out. Playback, capture and full-duplex devices on WASAPI, Core Audio, PulseAudio, ALSA
// or JACK, each calling a Jai procedure of yours on miniaudio's own audio thread for every period; device enumeration;
// and decoding of WAV, FLAC and MP3 files.
//
// ```jai
// Counter :: struct { frames: int; }
//
// fill :: (counter: *Counter, output: [] float, input: [] float, frames: int) {
//     for * output it.* = 0.25 * cast(float) ((counter.frames + it_index / 2) % 100) / 100;   // a quiet saw, in stereo
//     counter.frames += frames;
// }
//
// // The null backend keeps a real device's time but plays into nothing: no sound card, and no sound.
// audio, error := open_miniaudio(.NULL);
// defer close(*audio);
// assert(error.kind == .NONE, error_text(error));
//
// counter: Counter;
// device, device_error := open_device(*audio, .{kind = .PLAYBACK, sample_rate = 48000, playback_channels = 2}, *counter, fill);
// defer close(*device);
// assert(device_error.kind == .NONE, error_text(device_error));
// assert(start(*device).kind == .NONE);
// sleep_milliseconds(200);
// stop(*device);
// assert(counter.frames > 0);
// ```
//
// Your callback runs on a thread miniaudio made, in a context of its own with a page of temporary storage (reset after
// every call) and the logger that was current when the device was opened. Don't allocate, lock or wait there if you
// can help it: it has a few milliseconds.
//
// Memory: miniaudio allocates its contexts, devices and decoded frames with `malloc`, not `context.allocator`, and
// [close] frees them; what this module hands back (device lists, decoded audio) is a copy in `context.allocator`.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "miniaudio/c";`: a flat C API over
// miniaudio of this binding's own (tools/shim/jai_miniaudio.h), the same on every platform, since miniaudio's structs
// aren't. `device.handle` passes straight to it.

#import "Basic";
#import "Math";

#load "raw.jai";

// An audio system miniaudio can talk to. Those compiled in here: `.WASAPI`, `.DSOUND` and `.WINMM` on Windows;
// `.COREAUDIO` on macOS; `.PULSEAUDIO`, `.ALSA` and `.JACK` on Linux (loaded with dlopen when a context opens, so none
// of them is linked); and `.NULL` and `.NULL_LOOPBACK` everywhere.
//
// `.NULL` keeps a real device's time and plays into nothing; its capture side gives silence. `.NULL_LOOPBACK` is this
// binding's own: the null device, with what a duplex device plays coming back as its input a fixed number of frames
// later. Both are for tests and for machines with no sound card.
Miniaudio_Backend :: enum s32 {
    NONE       :: 0;    // a zero context's: no backend
    WASAPI     :: 1;
    DSOUND     :: 2;
    WINMM      :: 3;
    COREAUDIO  :: 4;
    SNDIO      :: 5;
    AUDIO4     :: 6;
    OSS        :: 7;
    PULSEAUDIO :: 8;
    ALSA       :: 9;
    JACK       :: 10;
    AAUDIO     :: 11;
    OPENSL     :: 12;
    WEBAUDIO   :: 13;
    CUSTOM     :: 14;
    NULL       :: 15;
    NULL_LOOPBACK :: 1001;
}

// What a device does: play, record, both on one clock (`.DUPLEX`, which gives your callback input and output
// together), or record what the system is playing (`.LOOPBACK`, WASAPI only).
Miniaudio_Device_Kind :: enum s32 {
    PLAYBACK :: 1;
    CAPTURE  :: 2;
    DUPLEX   :: 3;
    LOOPBACK :: 4;
}

// A sample format. Your callback's sample type picks one: `float` is `.F32`, `s16` `.S16`, `s32` `.S32` and `u8`
// `.U8`. `.S24` (packed, 3 bytes) appears only in a device's native formats.
Miniaudio_Format :: enum s32 {
    UNKNOWN :: 0;
    U8      :: 1;
    S16     :: 2;
    S24     :: 3;
    S32     :: 4;
    F32     :: 5;
}

// How miniaudio sizes periods when you don't: small ones (10 ms) for `.LOW_LATENCY`, larger (100 ms) for
// `.CONSERVATIVE`, which survives a busy machine better.
Miniaudio_Profile :: enum s32 {
    LOW_LATENCY  :: 0;
    CONSERVATIVE :: 1;
}

// What went wrong, for callers who branch on it.
Miniaudio_Error_Kind :: enum u8 {
    NONE;
    NOT_OPEN;                   // a zero or closed context or device
    INVALID_ARGUMENT;           // a config miniaudio or this module can't take
    OUT_OF_MEMORY;
    NO_BACKEND;                 // none of the backends asked for is here, or none would start
    NO_DEVICE;                  // no such device, or none of that kind
    FORMAT_NOT_SUPPORTED;
    DEVICE_KIND_NOT_SUPPORTED;  // such as `.LOOPBACK` anywhere but WASAPI, or a non-duplex `.NULL_LOOPBACK` device
    SHARE_MODE_NOT_SUPPORTED;   // exclusive mode refused
    DEVICE_IN_USE;
    DEVICE_FAILED;              // the backend couldn't open, start or stop the device, or the system doesn't let this program use it
    FILE;                       // a file that isn't there, can't be read, or isn't audio this decodes
    OTHER;
}

// An error from this module. `kind` is what to branch on; `code` is miniaudio's ma_result, or 0 where this module
// found the problem first; `message` is static or temporary. Errors never need freeing.
Miniaudio_Error :: struct {
    kind: Miniaudio_Error_Kind;
    code: s32;
    message: string;
}

// The error as one line, in temporary storage: "no error", or "NO_DEVICE: miniaudio.open_device: No device (ma_result -204)".
//
// ```jai
// assert(error_text(Miniaudio_Error.{}) == "no error");
// _, error := open_miniaudio(cast(Miniaudio_Backend) 77);
// assert(error.kind == .INVALID_ARGUMENT, error_text(error));
// ```
error_text :: (error: Miniaudio_Error) -> string {
    if error.kind == .NONE return "no error";
    return tprint("%: %", error.kind, error.message);
} @UseResult

// miniaudio's version, as "0.11.26". Static.
miniaudio_version :: () -> string {
    return to_string(C.version());
} @UseResult

// The backend's name as miniaudio gives it, such as "PulseAudio". Static.
backend_name :: (backend: Miniaudio_Backend) -> string {
    if backend == .NONE return "none";
    return to_string(C.backend_name(to_c(backend)));
} @UseResult

// Whether `backend` was compiled into this platform's archive. It may still fail to start, as PulseAudio does on a
// system without it.
backend_enabled :: (backend: Miniaudio_Backend) -> bool {
    if backend == .NONE return false;
    return C.backend_enabled(to_c(backend)) != 0;
} @UseResult

// ---- Contexts and devices -----------------------------------------------------------------------------------------

// A connection to one audio system, for listing devices and opening them. Open it with [open_miniaudio] and release
// it with [close], after the devices opened through it. A zero value fails with `.NOT_OPEN`.
Miniaudio_Context :: struct {
    handle: *C._context;
    backend: Miniaudio_Backend;     // the one that started
}

// Opens a context on the first of `backends` that starts, or with none given, on the first of miniaudio's own order
// for this platform that does (WASAPI, Core Audio, PulseAudio then ALSA then JACK; the null backend last). Release it
// with [close].
//
// ```jai
// audio, error := open_miniaudio(.NULL);
// defer close(*audio);
// assert(error.kind == .NONE && audio.backend == .NULL);
// assert(backend_name(audio.backend) == "Null");
// ```
open_miniaudio :: (backends: ..Miniaudio_Backend) -> Miniaudio_Context, Miniaudio_Error {
    list: [32] s32;
    if backends.count > list.count return .{}, make_error(.INVALID_ARGUMENT, 0, "miniaudio.open_miniaudio", "more than 32 backends");
    for backends {
        if !backend_enabled(it) return .{}, make_error(.INVALID_ARGUMENT, 0, "miniaudio.open_miniaudio", tprint("backend % isn't in this archive (%)", cast(s32) it, it));
        list[it_index] = to_c(it);
    }
    handle: *C._context;
    code := C.context_open(ifx backends.count then list.data else null, cast(u32) backends.count, *handle);
    if code != 0 return .{}, from_result(code, "miniaudio.open_miniaudio");
    return .{handle = handle, backend = from_c(C.context_backend(handle))}, .{};
} @Opens

// Closes the context, and zeroes it. Close its devices first. Safe twice, and on a zero value.
close :: (audio: *Miniaudio_Context) {
    if audio.handle C.context_close(audio.handle);
    audio.* = .{};
}

// A device the backend offers. `id` names it to [open_device], through `playback_device` or `capture_device` in
// [Miniaudio_Device_Config]. From [playback_devices] or [capture_devices], which say whose memory it's in.
Miniaudio_Device_Info :: struct {
    name: string;
    is_default: bool;
    id: *Miniaudio_Device_Id;
}

// The backend's own name for a device, opaque.
Miniaudio_Device_Id :: struct {
    bytes: [256] u8;
}

// A format a device takes as it is, without miniaudio converting. Zero in a field means anything.
Miniaudio_Native_Format :: struct {
    format: Miniaudio_Format;
    channels: int;
    sample_rate: int;
    exclusive_only: bool;       // usable in exclusive mode only
}

// The devices the backend offers for playback. The list and its names and ids come from `context.allocator`: free
// them with [free_devices], or use `,, temp`.
//
// ```jai
// audio, error := open_miniaudio(.NULL);
// defer close(*audio);
// devices := playback_devices(*audio,, temp);
// assert(devices.count == 1 && devices[0].name == "NULL Playback Device" && devices[0].is_default);
// ```
playback_devices :: (audio: *Miniaudio_Context) -> [] Miniaudio_Device_Info, Miniaudio_Error {
    result, error := list_devices(audio, .PLAYBACK, "miniaudio.playback_devices");
    return result, error;
}

// The devices the backend offers for capture. The list and its names and ids come from `context.allocator`: free
// them with [free_devices], or use `,, temp`.
capture_devices :: (audio: *Miniaudio_Context) -> [] Miniaudio_Device_Info, Miniaudio_Error {
    result, error := list_devices(audio, .CAPTURE, "miniaudio.capture_devices");
    return result, error;
}

// Frees what [playback_devices] or [capture_devices] returned, under the allocator that's current, which must be the
// one it came from.
free_devices :: (devices: [] Miniaudio_Device_Info) {
    for devices { free(it.name); free(it.id); }
    array_free(devices);
}

// The formats a device takes natively, as the backend reports them: `device` null for the default one of `kind`
// (`.PLAYBACK` or `.CAPTURE`). A list with one entry of zeros means it takes anything. From `context.allocator`.
native_formats :: (audio: *Miniaudio_Context, kind: Miniaudio_Device_Kind, device: *Miniaudio_Device_Info = null) -> [] Miniaudio_Native_Format, Miniaudio_Error {
    if !audio.handle return .[], not_open("miniaudio.native_formats", "Miniaudio_Context");
    if kind != .PLAYBACK && kind != .CAPTURE return .[], make_error(.INVALID_ARGUMENT, 0, "miniaudio.native_formats", "kind must be .PLAYBACK or .CAPTURE");
    info := New(C.device_info,, temp);
    id: *C.device_id = ifx device then cast(*C.device_id) device.id else null;
    code := C.context_device_info(audio.handle, cast(s32) kind, id, info);
    if code != 0 return .[], from_device_result(code, "miniaudio.native_formats");
    result := NewArray(info.native_format_count, Miniaudio_Native_Format);
    for * result {
        n := info.native_formats[it_index];
        it.* = .{cast(Miniaudio_Format) n.format, n.channels, n.sample_rate, (n.flags & 2) != 0};
    }
    return result, .{};
}

// What to open. Zeros mean the device's own: its sample rate and channel count, and miniaudio's period size for
// `profile`. Set `period_frames` (or `period_ms`) and `periods` for a latency of your choosing: the backend may round
// them, and [Miniaudio_Device] says what it settled on.
Miniaudio_Device_Config :: struct {
    kind := Miniaudio_Device_Kind.PLAYBACK;
    sample_rate := 0;
    playback_channels := 0;
    capture_channels := 0;
    period_frames := 0;
    period_ms := 0;
    periods := 0;
    profile := Miniaudio_Profile.LOW_LATENCY;
    exclusive := false;                         // ask for exclusive mode, on both sides, where the backend has one
    playback_device: *Miniaudio_Device_Info;    // null for the default
    capture_device: *Miniaudio_Device_Info;
    clip := true;                               // clip float output to -1..1 after your callback
    silence_output := true;                     // zero the output buffer before your callback; false leaves it undefined
    fixed_size_callback := true;                // every call is exactly one period; false lets the backend vary it
    flush_denormals := true;                    // the callback runs with denormals flushed to zero
}

// An open device. Open it with [open_device], [start] it, and [close] it when done. The fields say what the backend
// settled on; the names are borrowed until [close]. A zero value fails with `.NOT_OPEN`.
Miniaudio_Device :: struct {
    handle: *C.device;
    kind: Miniaudio_Device_Kind;
    backend: Miniaudio_Backend;
    format: Miniaudio_Format;
    sample_rate: int;               // what your callback sees; miniaudio resamples if the device runs at another
    playback_channels: int;
    capture_channels: int;
    period_frames: int;             // the backend's period, in its own frames: the larger of the two sides for duplex
    periods: int;
    device_sample_rate: int;        // the backend's own rate: the playback side's, or for capture the capture side's
    playback_name: string;
    capture_name: string;

    box: *Callback_Box;
    own_context: Miniaudio_Context; // when opened without one
    allocator: Allocator;
}

// Opens a device in `audio`'s backend, calling `callback` on miniaudio's audio thread with `user` for every period
// once it's [start]ed. Release it with [close].
//
// `output` and `input` are interleaved, `frames` frames of `playback_channels` and `capture_channels` samples: `output`
// is empty for a capture device, and `input` for a playback one. Their sample type picks the format: `float`, `s16`,
// `s32` or `u8`. Both are valid only during the call. Write all of `output`.
//
// `user` must stay where it is until the device is closed. The callback gets a context of its own (see the top of
// this file), not the caller's.
open_device :: (audio: *Miniaudio_Context, config: Miniaudio_Device_Config, user: *$T, callback: (user: *T, output: [] $S, input: [] S, frames: int)) -> Miniaudio_Device, Miniaudio_Error
#modify {
    return S == float || S == s16 || S == s32 || S == u8, "miniaudio.open_device: the callback's samples must be float, s16, s32 or u8";
}
{
    if !audio.handle return .{}, not_open("miniaudio.open_device", "Miniaudio_Context");
    result, error := open_with(audio.handle, config, user, callback);
    return result, error;
} @Opens

// Opens a device on a context of its own, on the first backend of miniaudio's order that works: see the other
// [open_device], which this is in every other way.
open_device :: (config: Miniaudio_Device_Config, user: *$T, callback: (user: *T, output: [] $S, input: [] S, frames: int)) -> Miniaudio_Device, Miniaudio_Error
#modify {
    return S == float || S == s16 || S == s32 || S == u8, "miniaudio.open_device: the callback's samples must be float, s16, s32 or u8";
}
{
    audio, error := open_miniaudio();
    if error.kind != .NONE return .{}, error;
    device, device_error := open_with(audio.handle, config, user, callback);
    if device_error.kind != .NONE { close(*audio); return .{}, device_error; }
    device.own_context = audio;
    return device, .{};
} @Opens

// Starts the device: from now until [stop], the callback runs once a period.
start :: (device: *Miniaudio_Device) -> Miniaudio_Error {
    if !device.handle return not_open("miniaudio.start", "Miniaudio_Device");
    code := C.device_start(device.handle);
    if code != 0 return from_device_result(code, "miniaudio.start", device.kind == .CAPTURE || device.kind == .DUPLEX);
    return .{};
}

// Stops the device, waiting until the callback has returned for the last time.
stop :: (device: *Miniaudio_Device) -> Miniaudio_Error {
    if !device.handle return not_open("miniaudio.stop", "Miniaudio_Device");
    code := C.device_stop(device.handle);
    if code != 0 return from_device_result(code, "miniaudio.stop");
    return .{};
}

// Whether the device is running. False after the backend stops it by itself, as when a device is unplugged. PulseAudio's doesn't notice:
// with a device you chose, the callback is no longer called after that, and this stays true. (It moves a default device to another.)
is_started :: (device: Miniaudio_Device) -> bool {
    if !device.handle return false;
    return C.device_state(device.handle) == 2;
} @UseResult

// Stops and closes the device, then its own context if it has one, and zeroes it. Safe twice, and on a zero value.
close :: (device: *Miniaudio_Device) {
    if !device.handle { device.* = .{}; return; }
    // miniaudio 0.11.26 closes a running device without waking its thread, and waits for that thread. On PulseAudio the thread sleeps
    // until the server has something for it, which is never if the device was unplugged. Stopping wakes it.
    if device.backend == .PULSEAUDIO && is_started(device.*) C.device_stop(device.handle);
    C.device_close(device.handle);
    close(*device.own_context);
    push_allocator(device.allocator);
    free(device.box);
    device.* = .{};
}

// ---- Decoding -----------------------------------------------------------------------------------------------------

// Decoded audio: interleaved float samples, `frames` frames of `channels`. From [decode_audio_file] or
// [decode_audio]; release it with [free_decoded_audio].
Decoded_Audio :: struct {
    samples: [] float;
    frames: int;
    channels: int;
    sample_rate: int;
    allocator: Allocator;
}

// Decodes a WAV, FLAC or MP3 file whole, at `channels` and `sample_rate`, or the file's own where they're 0. The
// samples come from `context.allocator`; release them with [free_decoded_audio].
decode_audio_file :: (path: string, channels := 0, sample_rate := 0) -> Decoded_Audio, Miniaudio_Error {
    frames: *float;
    count: u64;
    got_channels, got_rate: u32;
    code := C.decode_file(temp_c_string(path), cast(u32) channels, cast(u32) sample_rate, *frames, *count, *got_channels, *got_rate);
    if code != 0 return .{}, from_result(code, tprint("miniaudio.decode_audio_file: %", path));
    return take_decoded(frames, count, got_channels, got_rate), .{};
}

// Decodes WAV, FLAC or MP3 bytes whole: see [decode_audio_file].
//
// ```jai
// // A 16-bit mono WAV of three samples, 0.5, -0.5 and 0, at 8000 Hz.
// wav := u8.[
//     0x52,0x49,0x46,0x46, 42,0,0,0, 0x57,0x41,0x56,0x45, 0x66,0x6d,0x74,0x20, 16,0,0,0, 1,0, 1,0,
//     0x40,0x1f,0,0, 0x80,0x3e,0,0, 2,0, 16,0, 0x64,0x61,0x74,0x61, 6,0,0,0, 0x00,0x40, 0x00,0xc0, 0,0];
// audio, error := decode_audio(wav);
// defer free_decoded_audio(*audio);
// assert(error.kind == .NONE, error_text(error));
// assert(audio.frames == 3 && audio.channels == 1 && audio.sample_rate == 8000);
// assert(audio.samples[0] == 0.5 && audio.samples[1] == -0.5 && audio.samples[2] == 0);
// ```
decode_audio :: (bytes: [] u8, channels := 0, sample_rate := 0) -> Decoded_Audio, Miniaudio_Error {
    if !bytes.count return .{}, make_error(.FILE, 0, "miniaudio.decode_audio", "no bytes");
    frames: *float;
    count: u64;
    got_channels, got_rate: u32;
    code := C.decode_memory(bytes.data, cast(u64) bytes.count, cast(u32) channels, cast(u32) sample_rate, *frames, *count, *got_channels, *got_rate);
    if code != 0 return .{}, from_result(code, "miniaudio.decode_audio");
    return take_decoded(frames, count, got_channels, got_rate), .{};
}

// Frees what [decode_audio_file] or [decode_audio] returned, under the allocator it came from, and zeroes it. Safe
// twice, and on a zero value.
free_decoded_audio :: (audio: *Decoded_Audio) {
    if !audio.allocator.proc { audio.* = .{}; return; }
    push_allocator(audio.allocator);
    array_free(audio.samples);
    audio.* = .{};
}

#scope_file

// list_devices relies on this alignment being 1: then, and only then, nothing is added around an ID that comes after a byte.
// (The official compiler has no align_of.)
Device_Id_After_A_Byte :: struct { byte: u8; id: Miniaudio_Device_Id; }
#assert size_of(Device_Id_After_A_Byte) == size_of(Miniaudio_Device_Id) + 1;

// What the C side's callback gets: everything needed to call the Jai procedure, in memory that doesn't move.
Callback_Box :: struct {
    user: *void;
    procedure: *void;
    playback_channels: int;
    capture_channels: int;
    logger: type_of(context.logger);
    logger_data: *void;
    props: C.device_props;
}

open_with :: (handle: *C._context, config: Miniaudio_Device_Config, user: *$T, callback: (user: *T, output: [] $S, input: [] S, frames: int)) -> Miniaudio_Device, Miniaudio_Error {
    PROCEDURE :: "miniaudio.open_device";
    #if S == float      FORMAT :: Miniaudio_Format.F32;
    else #if S == s16   FORMAT :: Miniaudio_Format.S16;
    else #if S == s32   FORMAT :: Miniaudio_Format.S32;
    else                FORMAT :: Miniaudio_Format.U8;

    if config.kind < .PLAYBACK || config.kind > .LOOPBACK return .{}, make_error(.INVALID_ARGUMENT, 0, PROCEDURE, tprint("kind % isn't a device kind", cast(s32) config.kind));
    if !callback return .{}, make_error(.INVALID_ARGUMENT, 0, PROCEDURE, "no callback");
    for int.[config.sample_rate, config.playback_channels, config.capture_channels, config.period_frames, config.period_ms, config.periods] {
        if it < 0 || it > 0x7fff_ffff return .{}, make_error(.INVALID_ARGUMENT, 0, PROCEDURE, tprint("% is out of range in the config", it));
    }
    if config.playback_channels > 254 || config.capture_channels > 254 return .{}, make_error(.INVALID_ARGUMENT, 0, PROCEDURE, "miniaudio takes at most 254 channels");

    thunk :: (data: *void, output: *void, input: *void, frames: u32) #c_call {
        box := cast(*Callback_Box) data;
        new_context: #Context;
        push_context new_context {
            page: [4096] u8 = ---;
            storage: Temporary_Storage_Paged_Alloc;
            storage.data = page.data;
            storage.size = page.count;
            storage.original_data = page.data;
            storage.original_size = page.count;
            storage.overflow_allocator = context.allocator;
            context.temporary_storage = *storage.base;
            context.logger = box.logger;
            context.logger_data = box.logger_data;
            defer reset_temporary_storage();

            out: [] S;
            in: [] S;
            if output { out.data = cast(*S) output; out.count = cast(int) frames * box.playback_channels; }
            if input  { in.data = cast(*S) input; in.count = cast(int) frames * box.capture_channels; }
            procedure := cast(type_of(callback)) box.procedure;
            procedure(cast(*T) box.user, out, in, cast(int) frames);
        }
    }

    box := New(Callback_Box);
    box.user = user;
    box.procedure = cast(*void) callback;
    box.logger = context.logger;
    box.logger_data = context.logger_data;

    c: C.device_config;
    c.kind = cast(s32) config.kind;
    c.playback_format = cast(s32) FORMAT;
    c.capture_format = cast(s32) FORMAT;
    c.playback_channels = cast(u32) config.playback_channels;
    c.capture_channels = cast(u32) config.capture_channels;
    c.sample_rate = cast(u32) config.sample_rate;
    c.period_frames = cast(u32) config.period_frames;
    c.period_ms = cast(u32) config.period_ms;
    c.periods = cast(u32) config.periods;
    c.performance_profile = cast(s32) config.profile;
    c.playback_share_mode = flag(config.exclusive);
    c.capture_share_mode = flag(config.exclusive);
    c.playback_id = ifx config.playback_device then cast(*C.device_id) config.playback_device.id else null;
    c.capture_id = ifx config.capture_device then cast(*C.device_id) config.capture_device.id else null;
    c.no_pre_silenced_output = flag(!config.silence_output);
    c.no_clip = flag(!config.clip);
    c.no_fixed_sized_callback = flag(!config.fixed_size_callback);
    c.no_disable_denormals = flag(!config.flush_denormals);
    c.data = thunk;
    c.user = box;

    raw: *C.device;
    code := C.device_open(handle, *c, *raw);
    if code != 0 {
        free(box);
        return .{}, from_device_result(code, PROCEDURE, config.kind == .CAPTURE || config.kind == .DUPLEX);
    }

    // The callback doesn't run until the device is started, so these are in place before it first reads them.
    C.device_get_props(raw, *box.props);
    p := *box.props;
    box.playback_channels = p.playback_channels;
    box.capture_channels = p.capture_channels;

    d: Miniaudio_Device;
    d.handle = raw;
    d.kind = config.kind;
    d.backend = from_c(p.backend);
    d.format = FORMAT;
    d.sample_rate = p.sample_rate;
    d.playback_channels = p.playback_channels;
    d.capture_channels = p.capture_channels;
    d.period_frames = max(p.playback_period_frames, p.capture_period_frames);
    d.periods = max(p.playback_periods, p.capture_periods);
    d.device_sample_rate = ifx config.kind == .PLAYBACK || config.kind == .DUPLEX then p.playback_internal_sample_rate else p.capture_internal_sample_rate;
    d.playback_name = to_string(p.playback_name.data);
    d.capture_name = to_string(p.capture_name.data);
    d.box = box;
    d.allocator = context.allocator;
    return d, .{};
}

list_devices :: (audio: *Miniaudio_Context, kind: Miniaudio_Device_Kind, procedure: string) -> [] Miniaudio_Device_Info, Miniaudio_Error {
    if !audio.handle return .[], not_open(procedure, "Miniaudio_Context");
    capacity: u32 = 16;
    infos: [] C.device_info;
    count: u32;
    while true {
        infos = NewArray(capacity, C.device_info, false,, temp);
        code := C.context_devices(audio.handle, cast(s32) kind, infos.data, capacity, *count);
        if code != 0 return .[], from_device_result(code, procedure);
        if count <= capacity break;
        capacity = count;
    }
    result := NewArray(count, Miniaudio_Device_Info);
    for * result {
        src := *infos[it_index];
        it.name = copy_string(to_string(src.name.data));
        it.is_default = src.is_default != 0;
        id := NewArray(1, Miniaudio_Device_Id, false); // not initialized: the next line writes all of it
        it.id = id.data; // where the allocation starts, since the type's alignment is 1, so free_devices can free it
        memcpy(it.id, *src.id, size_of(Miniaudio_Device_Id));
    }
    return result, .{};
}

take_decoded :: (frames: *float, count: u64, channels: u32, rate: u32) -> Decoded_Audio {
    a: Decoded_Audio;
    a.frames = cast(int) count;
    a.channels = channels;
    a.sample_rate = rate;
    a.samples = NewArray(a.frames * a.channels, float, false);
    if a.samples.count memcpy(a.samples.data, frames, a.samples.count * size_of(float));
    C.free(frames);
    a.allocator = context.allocator;
    return a;
}

make_error :: (kind: Miniaudio_Error_Kind, code: s32, procedure: string, what: string) -> Miniaudio_Error {
    return .{kind, code, tprint("%: %", procedure, what)};
}

not_open :: (procedure: string, type: string) -> Miniaudio_Error {
    return make_error(.NOT_OPEN, 0, procedure, tprint("the % is zero or closed", type));
}

// miniaudio's ma_result, as a kind and its own description.
from_result :: (code: s32, procedure: string) -> Miniaudio_Error {
    kind: Miniaudio_Error_Kind;
    if code == {
        case -2;    kind = .INVALID_ARGUMENT;       // MA_INVALID_ARGS
        case -3;    kind = .INVALID_ARGUMENT;       // MA_INVALID_OPERATION
        case -206;  kind = .INVALID_ARGUMENT;       // MA_INVALID_DEVICE_CONFIG
        case -4;    kind = .OUT_OF_MEMORY;
        case -203;  kind = .NO_BACKEND;             // MA_NO_BACKEND
        case -208;  kind = .NO_BACKEND;             // MA_BACKEND_NOT_ENABLED
        case -400;  kind = .NO_BACKEND;             // MA_FAILED_TO_INIT_BACKEND
        case -204;  kind = .NO_DEVICE;              // MA_NO_DEVICE
        case -7;    kind = .FILE;                   // MA_DOES_NOT_EXIST
        case -10;   kind = .FILE;                   // MA_INVALID_FILE
        case -33;   kind = .FILE;                   // MA_INVALID_DATA
        case -6;    kind = .FILE;                   // MA_ACCESS_DENIED
        case -15;   kind = .FILE;                   // MA_IS_DIRECTORY
        case -200;  kind = .FORMAT_NOT_SUPPORTED;
        case -201;  kind = .DEVICE_KIND_NOT_SUPPORTED;
        case -202;  kind = .SHARE_MODE_NOT_SUPPORTED;
        case -23;   kind = .DEVICE_IN_USE;          // MA_ALREADY_IN_USE
        case -19;   kind = .DEVICE_IN_USE;          // MA_BUSY
        case -401;  kind = .DEVICE_FAILED;
        case -402;  kind = .DEVICE_FAILED;
        case -403;  kind = .DEVICE_FAILED;
        case -300;  kind = .DEVICE_FAILED;
        case;       kind = .OTHER;
    }
    return make_error(kind, code, procedure, tprint("% (ma_result %)", to_string(C.result_text(code)), code));
}

// The same for what a device did. "Access denied" isn't about a file then. On Windows it's what recording gives if the privacy settings don't
// allow it, so the message says where they are.
from_device_result :: (code: s32, procedure: string, records := false) -> Miniaudio_Error {
    error := from_result(code, procedure);
    if code != -6 return error; // MA_ACCESS_DENIED
    error.kind = .DEVICE_FAILED;
    #if OS == .WINDOWS {
        if records error.message = tprint("%. Windows' settings may not allow programs to record: see Privacy & security, Microphone, \"Let desktop apps access your microphone\"", error.message);
    }
    return error;
}

flag :: (b: bool) -> s32 { return cast(s32) ifx b then 1 else 0; }

// The Jai enum is miniaudio's ma_backend plus one, so that zero can mean none.
to_c :: (b: Miniaudio_Backend) -> s32 { return cast(s32) b - 1; }
from_c :: (b: s32) -> Miniaudio_Backend { return cast(Miniaudio_Backend) (b + 1); }
