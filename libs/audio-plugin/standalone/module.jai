// audio-plugin/standalone: any plugin as a program of its own, on the computer's audio devices through
// bindings/miniaudio, with its editor in a window, its state saved and loaded, and notes from a MIDI file or from
// MIDI devices (midi_input.jai).
//
// `.STANDALONE` in `export_plugin`'s formats is all it takes: build_plugin then also compiles the source as an
// executable, `<name>` (`<name>.exe` on Windows), beside the plugin files, whose `main` calls [run_standalone].
//
//     Gain --help
//     Gain --list
//     Gain --backend null --input-file in.wav --output-file out.wav --set Gain=-6 --seconds 2 --no-gui
//
// The plugin runs on miniaudio's audio thread, inside the same core as in every format (audio-plugin's
// begin_block/advance/finish_block, with its audio-thread allocator and flush-to-zero), and the editor on the main
// thread, as in a host. See STANDALONE.md. Tested by tests/standalone.jai, in CI on every platform
// through .github/workflows/audio-plugin-standalone.yml.

#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Math";
#import "Atomics";
#import "audio-plugin";
#import "audio-plugin/gui";
#import "miniaudio";
#import "Thread";

#scope_module
Midi :: #import "midi";
Rt :: #import "realtime";
#scope_export

#load "midi_input.jai";
#load "midi_alsa.jai";
#load "midi_winmm.jai";

// What the command line asked for. Zeros and empty strings mean the defaults.
Standalone_Options :: struct {
    backend := Miniaudio_Backend.NONE;  // NONE: miniaudio's own order for this platform
    input_device: string;               // an index from --list, or part of a name
    output_device: string;
    sample_rate := 0;                   // 0: the device's own
    period_frames := 256;
    periods := 0;
    input_file: string;                 // the plugin's input from this file instead of a capture device
    output_file: string;                // the plugin's output written here too, as 32-bit float WAV
    midi_file: string;                  // notes from this Standard MIDI File, from the start
    midi_inputs: [..] string;           // MIDI inputs to open: numbers from --list, parts of names, or "all"
    state_file: string;                 // loaded at start if it exists, saved at a clean exit
    sets: [..] string;                  // "Name=value" for parameters, after the state
    seconds: float64;                   // run this long, then exit cleanly; 0: until the window closes
    gui := true;
    list := false;
    help := false;
}

// Runs the plugin `class` as a program, with the command line's arguments: see [usage]. Returns the exit code.
run_standalone :: (class: *Plugin_Class) -> s32 {
    options, error := parse_options(get_command_line_arguments(), class);
    if error { print("%: %\n\n%", class.info.name, error, usage(class)); return 2; }
    if options.help { print("%", usage(class)); return 0; }
    if options.list return list_devices(options);
    return run(class, options);
}

// What a standalone program's `main` does: [run_standalone], then exits with its code.
standalone_main :: (class: *Plugin_Class) {
    exit(run_standalone(class));
}

// The help text, in temporary storage.
usage :: (class: *Plugin_Class) -> string {
    b: String_Builder;
    b.allocator = temp;
    print_to_builder(*b, "% % by %, as a program of its own.\n\n", class.info.name, class.info.version, class.info.vendor);
    append(*b, #string TEXT
Options:
  --list                 list the audio backends and devices, then exit
  --backend NAME         wasapi, dsound, winmm, coreaudio, pulseaudio, alsa, jack, null or null-loopback
                         (default: the first that starts; null plays into nothing, with no sound card)
  --output DEVICE        the output device: its number from --list, or part of its name
  --input DEVICE         the input device, likewise
  --rate HZ              the sample rate (default: the device's)
  --period FRAMES        frames per period, the latency's unit (default 256)
  --periods N            periods of buffering (default: the backend's)
  --input-file PATH      the plugin's input from a WAV, FLAC or MP3 file, then silence, instead of an input device
  --output-file PATH     also write the plugin's output to a 32-bit float WAV file
  --midi-file PATH       play the notes of a Standard MIDI File into the plugin, from the start
  --midi-in INPUT        take MIDI from an input: its number from --list, part of its name, or all;
                         repeat it for more. Inputs that come later, or come back, are opened too
  --state PATH           load the plugin's state from PATH at start if it's there, and save it there on exit
  --set NAME=VALUE       set a parameter, by its name or field, after the state: --set Gain=-6
  --seconds S            exit cleanly after S seconds (default: when the window closes)
  --no-gui               no editor window; then it runs for --seconds, or until it's stopped
  --help                 this

TEXT);
    if class.params.count {
        append(*b, "Parameters:\n");
        for class.params print_to_builder(*b, "  % (%): % to %, default %\n", it.name, it.field, param_to_text(it, it.min), param_to_text(it, it.max), param_to_text(it, it.default_value));
    }
    return builder_to_string(*b);
}

// Reads the command line, `args[0]` being the program. The error is temporary text.
parse_options :: (args: [] string, class: *Plugin_Class) -> Standalone_Options, error: string {
    o: Standalone_Options;
    error: string;
    i := 1;
    while i < args.count && !error {
        a := args[i];
        takes_value := a != "--help" && a != "-h" && a != "--list" && a != "--no-gui";
        value: string;
        if takes_value {
            if i + 1 >= args.count return o, tprint("% needs a value", a);
            i += 1;
            value = args[i];
        }
        if a == {
            case "--help"; #through;
            case "-h";              o.help = true;
            case "--list";          o.list = true;
            case "--no-gui";        o.gui = false;
            case "--backend";
                backend, ok := backend_named(value);
                if !ok return o, tprint("no backend called \"%\"", value);
                o.backend = backend;
            case "--output";        o.output_device = value;
            case "--input";         o.input_device = value;
            case "--rate";          o.sample_rate = number(value, *error, 1000, 768000);
            case "--period";        o.period_frames = number(value, *error, 16, 16384);
            case "--periods";       o.periods = number(value, *error, 1, 16);
            case "--input-file";    o.input_file = value;
            case "--output-file";   o.output_file = value;
            case "--midi-file";     o.midi_file = value;
            case "--midi-in";       array_add(*o.midi_inputs, value);
            case "--state";         o.state_file = value;
            case "--set";
                if find_index_from_left(value, #char "=") < 0 return o, tprint("--set takes NAME=VALUE, not \"%\"", value);
                array_add(*o.sets, value);
            case "--seconds";
                v, ok, rest := string_to_float64(value);
                if !ok || rest || !is_number(v) || v <= 0 return o, tprint("--seconds takes a positive number, not \"%\"", value);
                o.seconds = v;
            case;
                return o, tprint("unknown option \"%\"", a);
        }
        i += 1;
    }
    return o, error;
}

#scope_file

number :: (s: string, error: *string, low: int, high: int) -> int {
    if error.* return 0;
    v, ok, rest := string_to_int(s);
    if !ok || rest || v < low || v > high { error.* = tprint("\"%\" isn't a whole number from % to %", s, low, high); return 0; }
    return v;
}

BACKEND_NAMES :: struct { name: string; backend: Miniaudio_Backend; }.[
    .{"wasapi", .WASAPI}, .{"dsound", .DSOUND}, .{"winmm", .WINMM}, .{"coreaudio", .COREAUDIO},
    .{"pulseaudio", .PULSEAUDIO}, .{"alsa", .ALSA}, .{"jack", .JACK}, .{"null", .NULL}, .{"null-loopback", .NULL_LOOPBACK},
];

backend_named :: (name: string) -> Miniaudio_Backend, bool {
    for BACKEND_NAMES if it.name == to_lower_copy(name,, temp) return it.backend, true;
    return .NONE, false;
}

open_backend :: (backend: Miniaudio_Backend) -> Miniaudio_Context, Miniaudio_Error {
    if backend == .NONE { result, error := open_miniaudio(); return result, error; }
    result, error := open_miniaudio(backend);
    return result, error;
}

list_devices :: (o: Standalone_Options) -> s32 {
    print("Backends here:");
    for BACKEND_NAMES if backend_enabled(it.backend) print(" %", it.name);
    print("\n");
    audio, error := open_backend(o.backend);
    defer close(*audio);
    if error.kind != .NONE { print("%\n", error_text(error)); return 1; }
    print("\n%:\n", backend_name(audio.backend));
    outputs := playback_devices(*audio,, temp);
    inputs := capture_devices(*audio,, temp);
    print("Outputs:\n");
    for outputs print("  %1  %2%3\n", it_index, it.name, ifx it.is_default then " (default)" else "");
    print("Inputs:\n");
    for inputs print("  %1  %2%3\n", it_index, it.name, ifx it.is_default then " (default)" else "");
    live: Live_Midi;
    defer close_live_midi(*live);
    error_text := open_midi_backend(*live, "list");
    if error_text { print("MIDI inputs: none (%)\n", error_text); return 0; }
    ports: [..] Midi_Port;
    ports.allocator = temp;
    list_error := live.backend.list(live.backend.data, *ports);
    make_midi_names_unique(ports);
    print("MIDI inputs (%):\n", live.backend.name);
    if list_error print("  (%)\n", list_error);
    for ports print("  %1  %2%3\n", it_index, it.name, ifx it.detail then tprint("  [%]", it.detail) else "");
    return 0;
}

// Opens the platform's MIDI backend into `live`, as a client called `name` where that shows. The error is temporary.
open_midi_backend :: (live: *Live_Midi, name: string) -> error: string {
    #if OS == .LINUX {
        backend, error := open_alsa_midi(live, name);
    } else #if OS == .WINDOWS {
        backend, error := open_winmm_midi(live, name);
    } else {
        backend: Midi_Backend;
        error := "live MIDI input isn't there on this platform yet";
    }
    if error return error;
    live.backend = backend;
    live.have_backend = true;
    return "";
}

// The device `wanted` names among `devices`: its index, or the first whose name contains it.
pick_device :: (devices: [] Miniaudio_Device_Info, wanted: string) -> *Miniaudio_Device_Info {
    index, ok, rest := string_to_int(wanted);
    if ok && !rest && index >= 0 && index < devices.count return *devices[index];
    lower := to_lower_copy(wanted,, temp);
    for * devices if contains(to_lower_copy(it.name,, temp), lower) return it;
    return null;
}

// ---- The audio thread's side ---------------------------------------------------------------------------------

MAX_BLOCK :: 4096;
TAP_SECONDS :: 4;

// Everything the audio callback touches, allocated before the device starts.
Engine :: struct {
    instance: *Plugin_Instance;
    inputs: int;                    // the plugin's channels
    outputs: int;
    device_inputs: int;             // what the device gives and takes: the plugin's, unless it has none
    device_outputs: int;
    in_buffers: [MAX_CHANNELS] [] float;
    out_buffers: [MAX_CHANNELS] [] float;
    in_pointers: [MAX_CHANNELS] *float;
    out_pointers: [MAX_CHANNELS] *float;

    file: Decoded_Audio;            // the input file, at the device's rate and the plugin's input channels
    use_file: bool;
    file_frame: int;

    events: [] Timed_Event;         // from the MIDI file, in frame order
    next_event: int;
    live: *Live_Midi;               // MIDI inputs, or null

    frames_done: s64;               // frames processed, written by the audio thread only

    // What the plugin wrote, for --output-file: one writer (the audio thread), one reader (the main thread), counted
    // in samples ever written and read.
    tap: [] float;
    tap_written: u64;
    tap_read: u64;
    tap_dropped: s64;
    tapping: bool;
}

audio_callback :: (e: *Engine, output: [] float, input: [] float, frames: int) {
    with_audio_context(e.instance, #code {
        // Live MIDI is placed against the clock at the callback's start; see live_midi_frame.
        cursor: Live_Midi_Cursor;
        if e.live cursor = begin_live_midi(e.live, to_nanoseconds(current_time_monotonic()), frames, e.instance.sample_rate);
        callback_start := e.frames_done;
        done := 0;
        while done < frames {
            n := min(frames - done, MAX_BLOCK);
            for ch: 0..e.inputs - 1 {
                buffer := e.in_buffers[ch];
                if e.use_file {
                    for i: 0..n - 1 {
                        f := e.file_frame + i;
                        buffer[i] = ifx f < e.file.frames then e.file.samples[f * e.file.channels + ch] else 0;
                    }
                } else if input.count {
                    for i: 0..n - 1 buffer[i] = input[(done + i) * e.device_inputs + ch];
                } else {
                    for i: 0..n - 1 buffer[i] = 0;
                }
            }
            if e.use_file e.file_frame += n;

            ins: [] *float;
            ins.count = e.inputs;
            ins.data = e.in_pointers.data;
            outs: [] *float;
            outs.count = e.outputs;
            outs.data = e.out_pointers.data;
            runner := begin_block(e.instance, n, ins, outs, null, e.frames_done);
            deliver_due_events(*runner, done, n, e.events, *e.next_event, callback_start, ifx e.live then *cursor else null);
            finish_block(*runner);

            if output.count {
                for i: 0..n - 1 for ch: 0..e.device_outputs - 1 {
                    output[(done + i) * e.device_outputs + ch] = ifx ch < e.outputs then e.out_buffers[ch][i] else 0;
                }
            }
            if e.tapping tap(e, n);
            done += n;
            e.frames_done += n;
        }
    });
}

// Copies the block's output, interleaved, into the tap's ring. Drops what doesn't fit rather than waiting.
tap :: (e: *Engine, frames: int) {
    channels := max(e.outputs, 1);
    written := e.tap_written;
    read := atomic_read(*e.tap_read);
    free_samples := cast(u64) e.tap.count - (written - read);
    if cast(u64) (frames * channels) > free_samples { atomic_add(*e.tap_dropped, frames); return; }
    for i: 0..frames - 1 for ch: 0..channels - 1 {
        v := ifx ch < e.outputs then e.out_buffers[ch][i] else 0;
        e.tap[cast(s64) ((written + cast(u64) (i * channels + ch)) % cast(u64) e.tap.count)] = v;
    }
    atomic_write(*e.tap_written, written + cast(u64) (frames * channels));
}

// ---- The main thread's side ----------------------------------------------------------------------------------

run :: (class: *Plugin_Class, o: Standalone_Options) -> s32 {
    name := class.info.name;
    instance := create_instance(class);
    defer destroy_instance(instance);

    // State, then --set.
    if o.state_file && file_exists(o.state_file) {
        bytes, ok := read_entire_file(o.state_file);
        if !ok { print("%: can't read %\n", name, o.state_file); return 1; }
        error := load_state(instance, cast([] u8) bytes);
        free(bytes);
        if error { print("%: % isn't a state of this plugin: %\n", name, o.state_file, error); return 1; }
        print("%: loaded the state in %\n", name, o.state_file);
    }
    for o.sets {
        found, key, text := split_from_left(it, #char "=");
        index := -1;
        for p: class.params if p.name == key || p.field == key || to_lower_copy(p.name,, temp) == to_lower_copy(key,, temp) { index = it_index; break; }
        if index < 0 { print("%: no parameter called \"%\"; --help lists them\n", name, key); return 2; }
        value, ok := text_to_param(class.params[index], text);
        if !ok { print("%: \"%\" isn't a value for %\n", name, text, class.params[index].name); return 2; }
        request_param(instance, index, value);
    }

    e := New(Engine);
    defer free(e);
    e.instance = instance;
    e.inputs = class.info.audio_inputs;
    e.outputs = class.info.audio_outputs;
    e.use_file = o.input_file.count > 0;
    for 0..e.inputs - 1 { e.in_buffers[it] = NewArray(MAX_BLOCK, float); e.in_pointers[it] = e.in_buffers[it].data; }
    for 0..e.outputs - 1 { e.out_buffers[it] = NewArray(MAX_BLOCK, float); e.out_pointers[it] = e.out_buffers[it].data; }
    defer for 0..MAX_CHANNELS - 1 { array_free(e.in_buffers[it]); array_free(e.out_buffers[it]); }

    // The device: duplex for an effect, playback for an instrument or when the input is a file, capture for a plugin
    // with no outputs.
    config: Miniaudio_Device_Config;
    config.sample_rate = o.sample_rate;
    config.period_frames = o.period_frames;
    config.periods = o.periods;
    capture := e.inputs > 0 && !e.use_file;
    if e.outputs > 0 && capture   config.kind = .DUPLEX;
    else if capture               config.kind = .CAPTURE;
    else                          config.kind = .PLAYBACK;
    e.device_inputs = ifx capture then e.inputs else 0;
    e.device_outputs = ifx config.kind == .CAPTURE then 0 else max(e.outputs, 1);
    config.playback_channels = e.device_outputs;
    config.capture_channels = e.device_inputs;

    audio, audio_error := open_backend(o.backend);
    defer close(*audio);
    if audio_error.kind != .NONE { print("%: %\n", name, error_text(audio_error)); return 1; }
    outputs := playback_devices(*audio,, temp);
    inputs := capture_devices(*audio,, temp);
    if o.output_device {
        config.playback_device = pick_device(outputs, o.output_device);
        if !config.playback_device { print("%: no output device \"%\"; --list shows them\n", name, o.output_device); return 1; }
    }
    if o.input_device {
        config.capture_device = pick_device(inputs, o.input_device);
        if !config.capture_device { print("%: no input device \"%\"; --list shows them\n", name, o.input_device); return 1; }
    }

    device, device_error := open_device(*audio, config, e, audio_callback);
    defer close(*device);
    if device_error.kind != .NONE { print("%: %\n", name, error_text(device_error)); return 1; }
    rate := device.sample_rate;

    if e.use_file {
        file, file_error := decode_audio_file(o.input_file, channels = max(e.inputs, 1), sample_rate = rate);
        if file_error.kind != .NONE { print("%: %\n", name, error_text(file_error)); return 1; }
        e.file = file;
    }
    defer free_decoded_audio(*e.file);

    if o.midi_file {
        if !takes_notes(class) print("%: takes no notes, so % is ignored\n", name, o.midi_file);
        else {
            events, midi_error := read_midi_file(o.midi_file, cast(float64) rate);
            if midi_error { print("%: %: %\n", name, o.midi_file, midi_error); return 1; }
            e.events = events;
        }
    }
    defer array_free(e.events);

    live: Live_Midi;
    defer close_live_midi(*live);   // after the device has stopped: the audio thread reads the queues
    if o.midi_inputs.count {
        if !takes_notes(class) print("%: takes no notes, so --midi-in is ignored\n", name);
        else {
            error := start_live_midi(*live, o.midi_inputs, name);
            if error { print("%: %\n", name, error); return 1; }
            e.live = *live;
        }
    }

    wav: Wav_Writer;
    if o.output_file {
        e.tap = NewArray(TAP_SECONDS * rate * max(e.outputs, 1), float);
        e.tapping = true;
        if !open_wav(*wav, o.output_file, max(e.outputs, 1), rate) { print("%: can't write %\n", name, o.output_file); return 1; }
    }
    defer array_free(e.tap);

    activate(instance, cast(float64) rate, MAX_BLOCK);
    defer deactivate(instance);

    print("%: % on %; % Hz; periods of % frames", name, ifx device.playback_name then device.playback_name else device.capture_name, backend_name(device.backend), rate, device.period_frames);
    if device.capture_name && device.playback_name print("; input from %", device.capture_name);
    if e.use_file print("; input from %", o.input_file);
    print("\n");

    if start(*device).kind != .NONE { print("%: the device won't start\n", name); return 1; }

    window: Standalone_Window;
    if o.gui {
        error := open_editor_window(*window, instance, class);
        if error print("%: no editor window (%); running without one\n", name, error);
        else print("%1: editor open, %2 x %3, at %4%5\n", name, window.editor.width, window.editor.height, cast(int) floor(window.editor.scale * 100 + 0.5), "%");
    }

    // Until the window closes, or --seconds pass; with neither, until the program is stopped.
    start_time := seconds_since_init();
    while true {
        if window.open {
            if !poll_editor_window(*window) break;
        } else {
            sleep_milliseconds(10);
        }
        if o.output_file drain(e, *wav);
        if e.live update_midi_inputs(e.live, seconds_since_init(), print_midi_line, *name);
        if o.seconds && seconds_since_init() - start_time >= o.seconds break;
        if !is_started(device) { print("%: the device stopped\n", name); break; }
    }

    stop(*device);
    close_editor_window(*window);
    if o.output_file {
        drain(e, *wav);
        close_wav(*wav);
        dropped := atomic_read(*e.tap_dropped);
        print("%: wrote % frames to %%\n", name, wav.frames, o.output_file, ifx dropped then tprint(" (% dropped: the disk fell behind)", dropped) else "");
    }
    print("%: processed % frames\n", name, e.frames_done);

    if o.state_file {
        bytes: [..] u8;
        save_state(instance, *bytes);
        ok := write_entire_file(o.state_file, bytes.data, bytes.count);
        array_free(bytes);
        if !ok { print("%: can't write %\n", name, o.state_file); return 1; }
        print("%: saved the state in %\n", name, o.state_file);
    }
    return 0;
}

// Opens the MIDI backend and the inputs asked for, and says which were asked for and aren't there yet. The error is
// temporary text.
start_live_midi :: (live: *Live_Midi, wanted: [] string, name: string) -> error: string {
    error := open_midi_backend(live, name);
    if error return tprint("no MIDI input: %", error);
    ports: [..] Midi_Port;
    ports.allocator = temp;
    list_error := live.backend.list(live.backend.data, *ports);
    if list_error return tprint("no MIDI input: %", list_error);
    make_midi_names_unique(ports);
    resolved, wanted_error := resolve_midi_wanted(wanted, ports);
    if wanted_error return wanted_error;
    live.wanted = resolved;
    update_midi_inputs(live, seconds_since_init(), print_midi_line, *name, force = true);
    for w: live.wanted {
        found := false;
        for live.inputs if it_index < MAX_MIDI_INPUTS && it.in_use && midi_port_wanted(.[w], .{name = it.name, base = it.base}) { found = true; break; }
        if found continue;
        if w.all print("%: no MIDI inputs yet; each is opened when it appears\n", name);
        else print("%: no MIDI input \"%\" yet; it's opened when it appears\n", name, w.text);
    }
    return "";
}

print_midi_line :: (line: string, data: *void) {
    print("%: %\n", (cast(*string) data).*, line);
}

takes_notes :: (class: *Plugin_Class) -> bool {
    return class.info.note_input || class.info.kind == .INSTRUMENT || class.info.kind == .NOTE_EFFECT;
}

// Moves what the audio thread tapped into the file.
drain :: (e: *Engine, wav: *Wav_Writer) {
    written := atomic_read(*e.tap_written);
    read := e.tap_read;
    if written == read return;
    count := cast(s64) (written - read);
    start := cast(s64) (read % cast(u64) e.tap.count);
    first := min(count, e.tap.count - start);
    write_samples(wav, .{first, e.tap.data + start});
    if count > first write_samples(wav, .{count - first, e.tap.data});
    atomic_write(*e.tap_read, written);
}

// ---- WAV output ----------------------------------------------------------------------------------------------

Wav_Writer :: struct {
    file: File;
    open: bool;
    channels: int;
    rate: int;
    frames: int;
}

open_wav :: (w: *Wav_Writer, path: string, channels: int, rate: int) -> bool {
    file, ok := file_open(path, for_writing = true);
    if !ok return false;
    w.* = .{file = file, open = true, channels = channels, rate = rate};
    write_header(w);
    return true;
}

write_samples :: (w: *Wav_Writer, samples: [] float) {
    if !w.open || !samples.count return;
    file_write(*w.file, samples.data, samples.count * size_of(float));
    w.frames += samples.count / w.channels;
}

close_wav :: (w: *Wav_Writer) {
    if !w.open return;
    file_set_position(w.file, 0);
    write_header(w);
    file_close(*w.file);
    w.open = false;
}

// A WAVE_FORMAT_IEEE_FLOAT header for what's been written so far.
write_header :: (w: *Wav_Writer) {
    data := w.frames * w.channels * 4;
    b: String_Builder;
    b.allocator = temp;
    put32 :: (b: *String_Builder, v: int) { for 0..3 append(b, cast(u8) ((v >> (8 * it)) & 0xff)); }
    put16 :: (b: *String_Builder, v: int) { for 0..1 append(b, cast(u8) ((v >> (8 * it)) & 0xff)); }
    append(*b, "RIFF"); put32(*b, 36 + data); append(*b, "WAVE");
    append(*b, "fmt "); put32(*b, 16); put16(*b, 3); put16(*b, w.channels); put32(*b, w.rate);
    put32(*b, w.rate * w.channels * 4); put16(*b, w.channels * 4); put16(*b, 32);
    append(*b, "data"); put32(*b, data);
    file_write(*w.file, builder_to_string(*b,, temp));
}

// ---- MIDI files ----------------------------------------------------------------------------------------------

// The note and controller events of a Standard MIDI File (format 0 or 1), at frames of `sample_rate`, following
// its tempo changes, in time order. From the heap; the error is temporary text.
read_midi_file :: (path: string, sample_rate: float64) -> [] Timed_Event, error: string {
    bytes, ok := read_entire_file(path);
    if !ok return .[], "can't read it";
    defer free(bytes);
    result, error := parse_midi(cast([] u8) bytes, sample_rate);
    return result, error;
}

#scope_export

// An event and the frame it happens at, counted from the start.
Timed_Event :: struct {
    frame: s64;
    event: Plugin_Event;
}

// The events of a Standard MIDI File's bytes, as [read_midi_file] gives them. Notes on and off become NOTE_ON and
// NOTE_OFF (a note on with velocity 0 is an off), everything else of up to three bytes MIDI; sysex and meta events
// other than tempo are skipped.
parse_midi :: (bytes: [] u8, sample_rate: float64) -> [] Timed_Event, error: string {
    Raw :: struct { tick: s64; order: s64; data: [3] u8; tempo: s64; }   // tempo > 0 for a tempo change
    raws: [..] Raw;
    raws.allocator = temp;
    pos := 0;
    be :: (bytes: [] u8, pos: *int, n: int) -> s64 {
        v: s64;
        for 0..n - 1 v = (v << 8) | bytes[pos.* + it];
        pos.* += n;
        return v;
    }
    if bytes.count < 14 || cast(string) array_view(bytes, 0, 4) != "MThd" return .[], "not a Standard MIDI File";
    pos = 4;
    header_length := be(bytes, *pos, 4);
    format := be(bytes, *pos, 2);
    tracks := be(bytes, *pos, 2);
    division := be(bytes, *pos, 2);
    if format > 1 return .[], tprint("format % MIDI files aren't supported; 0 and 1 are", format);
    if division & 0x8000 return .[], "SMPTE time isn't supported; only ticks per quarter note";
    if division == 0 return .[], "zero ticks per quarter note";
    pos = 8 + cast(int) header_length;
    order := 0;
    for 1..tracks {
        if pos + 8 > bytes.count || cast(string) array_view(bytes, pos, 4) != "MTrk" return .[], "a track is missing or cut short";
        pos += 4;
        length := be(bytes, *pos, 4);
        end := pos + cast(int) length;
        if end > bytes.count return .[], "a track runs past the end of the file";
        tick: s64;
        running: u8;
        while pos < end {
            delta: s64;
            while true {
                if pos >= end return .[], "a delta time runs past its track";
                c := bytes[pos]; pos += 1;
                delta = (delta << 7) | (c & 0x7f);
                if (c & 0x80) == 0 break;
            }
            tick += delta;
            if pos >= end return .[], "an event runs past its track";
            status := bytes[pos];
            if status == 0xff {
                if pos + 2 > end return .[], "a meta event runs past its track";
                kind := bytes[pos + 1];
                pos += 2;
                meta_length: s64;
                while true {
                    if pos >= end return .[], "a meta event runs past its track";
                    c := bytes[pos]; pos += 1;
                    meta_length = (meta_length << 7) | (c & 0x7f);
                    if (c & 0x80) == 0 break;
                }
                if pos + meta_length > end return .[], "a meta event runs past its track";
                if kind == 0x51 && meta_length == 3 {
                    tempo := ((cast(s64) bytes[pos]) << 16) | ((cast(s64) bytes[pos + 1]) << 8) | bytes[pos + 2];
                    array_add(*raws, .{tick = tick, order = order, tempo = max(tempo, 1)});
                    order += 1;
                }
                pos += cast(int) meta_length;
                continue;
            }
            if status == 0xf0 || status == 0xf7 {
                pos += 1;
                sysex_length: s64;
                while true {
                    if pos >= end return .[], "a sysex event runs past its track";
                    c := bytes[pos]; pos += 1;
                    sysex_length = (sysex_length << 7) | (c & 0x7f);
                    if (c & 0x80) == 0 break;
                }
                pos += cast(int) sysex_length;
                continue;
            }
            if status & 0x80 { running = status; pos += 1; }
            else if !running return .[], "running status with no status before it";
            kind := running & 0xf0;
            size := ifx kind == 0xc0 || kind == 0xd0 then 1 else 2;
            if pos + size > end return .[], "a channel event runs past its track";
            r: Raw;
            r.tick = tick;
            r.order = order;
            r.data[0] = running;
            r.data[1] = bytes[pos] & 0x7f;
            if size == 2 r.data[2] = bytes[pos + 1] & 0x7f;
            pos += size;
            array_add(*raws, r);
            order += 1;
        }
        pos = end;
    }

    // In tick order, keeping the file's order within a tick, then ticks to frames through the tempo map.
    for i: 1..raws.count - 1 {
        j := i;
        while j > 0 && (raws[j - 1].tick > raws[j].tick || (raws[j - 1].tick == raws[j].tick && raws[j - 1].order > raws[j].order)) {
            t := raws[j]; raws[j] = raws[j - 1]; raws[j - 1] = t;
            j -= 1;
        }
    }
    result: [..] Timed_Event;
    tempo: float64 = 500000;    // microseconds a quarter note: 120 bpm until told otherwise
    seconds: float64;
    last_tick: s64;
    for raws {
        seconds += cast(float64) (it.tick - last_tick) * tempo / 1000000.0 / cast(float64) division;
        last_tick = it.tick;
        if it.tempo > 0 { tempo = cast(float64) it.tempo; continue; }
        e: Timed_Event;
        e.frame = cast(s64) floor(seconds * sample_rate + 0.5);
        e.event = midi_bytes_to_event(it.data);
        array_add(*result, e);
    }
    return result, "";
}

#scope_file

// ---- The editor's window -------------------------------------------------------------------------------------

Standalone_Window :: struct {
    editor: *Editor;
    instance: *Plugin_Instance;
    open: bool;
    #if OS == .LINUX {
        display: *void;
        parent: u64;
        delete_atom: u64;
    } else #if OS == .WINDOWS {
        hwnd: HWND;
    } else #if OS == .MACOS {
        window: *void;
    }
}

editor_host :: (w: *Standalone_Window) -> Editor_Host {
    h: Editor_Host;
    h.data = w;
    h.begin_edit = (data: *void, index: int) {};
    h.perform_edit = (data: *void, index: int, value: float64) { request_param((cast(*Standalone_Window) data).instance, index, value); };
    h.end_edit = (data: *void, index: int) {};
    h.value = (data: *void, index: int) -> float64 { return param_value((cast(*Standalone_Window) data).instance, index); };
    return h;
}

// The editor's scale changed, through its menu or the system: the window around it takes the editor's new size. Not on macOS, where sizes are
// points.
fit_window_to_editor :: (data: *void) {
    w := cast(*Standalone_Window) data;
    pw, ph := physical_size(w.editor);
    #if OS == .LINUX {
        if !w.display return;
        x11.ResizeWindow(w.display, w.parent, cast(u32) pw, cast(u32) ph);
        x11.Flush(w.display);
    } else #if OS == .WINDOWS {
        if !w.hwnd return;
        r := W_RECT.{0, 0, cast(s32) pw, cast(s32) ph};
        AdjustWindowRectEx(*r, WS_OVERLAPPEDWINDOW_FIXED, 0, 0);
        SetWindowPos(w.hwnd, null, 0, 0, r.right - r.left, r.bottom - r.top, SWP_NOMOVE | SWP_NOZORDER);
    }
}

// Opens the plugin's editor in a top-level window titled with its name. The error is temporary text.
open_editor_window :: (w: *Standalone_Window, instance: *Plugin_Instance, class: *Plugin_Class) -> error: string {
    w.instance = instance;
    w.editor = create_editor(instance, editor_host(w));
    w.editor.resized = fit_window_to_editor;
    title := tprint("% (%)", class.info.name, class.info.vendor);
    #if OS == .LINUX {
        if !load_x11() || !load_x11_extra() { destroy_editor(w.editor); w.editor = null; return "no libX11"; }
        d := x11.OpenDisplay(null);
        if !d { destroy_editor(w.editor); w.editor = null; return "no X display (DISPLAY isn't set, or the server is gone)"; }
        // The user's scale or the system's: there's no host to say one. Asked while this program has its own connection, as an X server may
        // start anew when its last client leaves.
        use_system_scale(w.editor);
        pw, ph := physical_size(w.editor);
        screen := x11.DefaultScreen(d);
        parent := x11.CreateSimpleWindow(d, x11.RootWindow(d, screen), 0, 0, cast(u32) pw, cast(u32) ph, 0, 0, 0);
        x11x.StoreName(d, parent, temp_c_string(title));
        atom := x11x.InternAtom(d, temp_c_string("WM_DELETE_WINDOW"), 0);
        x11x.SetWMProtocols(d, parent, *atom, 1);
        x11.MapWindow(d, parent);
        x11.Sync(d, 0);
        if !open_window(w.editor, cast(*void) parent) { x11.DestroyWindow(d, parent); x11.CloseDisplay(d); destroy_editor(w.editor); w.editor = null; return "the editor's window didn't open"; }
        w.display = d;
        w.parent = parent;
        w.delete_atom = atom;
    } else #if OS == .WINDOWS {
        if !standalone_class_registered {
            c: W_WNDCLASSEXW;
            c.cbSize = size_of(W_WNDCLASSEXW);
            c.lpfnWndProc = standalone_window_proc;
            c.lpszClassName = wide("JaiAudioPluginStandalone");
            c.hCursor = LoadCursorW(null, cast(*u16) IDC_ARROW);
            if !RegisterClassExW(*c) { destroy_editor(w.editor); w.editor = null; return "can't register the window class"; }
            standalone_class_registered = true;
        }
        use_system_scale(w.editor);
        pw, ph := physical_size(w.editor);
        // The outer size that gives a client area of pw x ph, for the usual frame.
        r := W_RECT.{0, 0, cast(s32) pw, cast(s32) ph};
        AdjustWindowRectEx(*r, WS_OVERLAPPEDWINDOW_FIXED, 0, 0);
        hwnd := CreateWindowExW(0, wide("JaiAudioPluginStandalone"), wide(title), WS_OVERLAPPEDWINDOW_FIXED | WS_VISIBLE, 100, 100, r.right - r.left, r.bottom - r.top, null, null, null, null);
        if !hwnd { destroy_editor(w.editor); w.editor = null; return "can't make a window"; }
        if !open_window(w.editor, hwnd) { DestroyWindow(hwnd); destroy_editor(w.editor); w.editor = null; return "the editor's window didn't open"; }
        w.hwnd = hwnd;
        standalone_window_closed = false;
        system_scale_changed(w.editor, hwnd);       // its monitor's may differ from the system's
    } else #if OS == .MACOS {
        app := send(cls("NSApplication"), "sharedApplication");
        set_policy := cast(#type (r: *void, s: *void, policy: s64) -> s8 #c_call) cast(*void) objc_msgSend;
        set_policy(app, sel("setActivationPolicy:"), 0);   // NSApplicationActivationPolicyRegular: a Dock icon and menus
        send(app, "finishLaunching");
        init := cast(#type (r: *void, s: *void, rect: NS_Rect, style: u64, backing: u64, defer_: s8) -> *void #c_call) cast(*void) objc_msgSend;
        // Titled, closable, miniaturizable; buffered.
        window := init(send(cls("NSWindow"), "alloc"), sel("initWithContentRect:styleMask:backing:defer:"), .{.{200, 200}, .{cast(float64) w.editor.width, cast(float64) w.editor.height}}, 1 | 2 | 4, 2, 0);
        if !window { destroy_editor(w.editor); w.editor = null; return "can't make an NSWindow"; }
        send_bool(window, "setReleasedWhenClosed:", false);
        ns_title := send(cls("NSString"), "stringWithUTF8String:", temp_c_string(title));
        send(window, "setTitle:", ns_title);
        send(window, "makeKeyAndOrderFront:", null);
        activate_app := cast(#type (r: *void, s: *void, flag: s8) #c_call) cast(*void) objc_msgSend;
        activate_app(app, sel("activateIgnoringOtherApps:"), 1);
        if !open_window(w.editor, send(window, "contentView")) { send(window, "close"); send(window, "release"); destroy_editor(w.editor); w.editor = null; return "the editor's view didn't open"; }
        w.window = window;
    } else {
        destroy_editor(w.editor);
        w.editor = null;
        return "no windows on this platform";
    }
    w.open = true;
    return "";
}

// Handles the window system's events for about 15 ms. False once the window is closed.
poll_editor_window :: (w: *Standalone_Window) -> bool {
    if !w.open return false;
    #if OS == .LINUX {
        while x11.Pending(w.display) {
            xe: X_Event;
            x11.NextEvent(w.display, *xe);
            // ClientMessage, WM_DELETE_WINDOW: the window manager's close button.
            if xe.type == 33 && (cast(*u64) ((cast(*u8) *xe) + 56)).* == w.delete_atom return false;
        }
        poll_window(w.editor);
        sleep_milliseconds(15);
    } else #if OS == .WINDOWS {
        msg: W_MSG;
        while PeekMessageW(*msg, null, 0, 0, PM_REMOVE) { TranslateMessage(*msg); DispatchMessageW(*msg); }
        if standalone_window_closed return false;
        sleep_milliseconds(15);
    } else #if OS == .MACOS {
        app := send(cls("NSApplication"), "sharedApplication");
        next := cast(#type (r: *void, s: *void, mask: u64, until: *void, mode: *void, dequeue: s8) -> *void #c_call) cast(*void) objc_msgSend;
        date_in := cast(#type (r: *void, s: *void, t: float64) -> *void #c_call) cast(*void) objc_msgSend;
        mode := send(cls("NSString"), "stringWithUTF8String:", temp_c_string("kCFRunLoopDefaultMode"));
        until := date_in(cls("NSDate"), sel("dateWithTimeIntervalSinceNow:"), 0.015);
        while true {
            event := next(app, sel("nextEventMatchingMask:untilDate:inMode:dequeue:"), 0xffff_ffff_ffff_ffff, until, mode, 1);
            if !event break;
            send(app, "sendEvent:", event);
            until = null;   // then only what's already queued
        }
        if !send_s8(w.window, "isVisible") return false;
    }
    return true;
}

close_editor_window :: (w: *Standalone_Window) {
    if !w.editor return;
    destroy_editor(w.editor);       // closes the editor's own window
    #if OS == .LINUX {
        if w.display { x11.DestroyWindow(w.display, w.parent); x11.CloseDisplay(w.display); }
    } else #if OS == .WINDOWS {
        if w.hwnd DestroyWindow(w.hwnd);
    } else #if OS == .MACOS {
        if w.window { send(w.window, "close"); send(w.window, "release"); }
    }
    w.* = .{};
}

#if OS == .LINUX {
    // What the window needs beyond audio-plugin/gui's Xlib calls: a title and the close button.
    X11_Extra :: struct {
        StoreName: (d: *void, w: u64, name: *u8) -> s32 #c_call;
        InternAtom: (d: *void, name: *u8, only_if_exists: s32) -> u64 #c_call;
        SetWMProtocols: (d: *void, w: u64, atoms: *u64, count: s32) -> s32 #c_call;
    }
    x11x: X11_Extra;
    x11x_loaded: bool;

    load_x11_extra :: () -> bool {
        if x11x_loaded return true;
        Posix :: #import "POSIX";
        lib := Posix.dlopen("libX11.so.6", Posix.RTLD_NOW | Posix.RTLD_LOCAL);
        if !lib return false;
        x11x.StoreName = xx Posix.dlsym(lib, "XStoreName");
        x11x.InternAtom = xx Posix.dlsym(lib, "XInternAtom");
        x11x.SetWMProtocols = xx Posix.dlsym(lib, "XSetWMProtocols");
        x11x_loaded = x11x.StoreName && x11x.InternAtom && x11x.SetWMProtocols;
        return x11x_loaded;
    }
}

#if OS == .WINDOWS {
    WM_CLOSE :: 0x0010;
    WS_OVERLAPPEDWINDOW_FIXED :: 0x00CA0000;    // WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX: no resizing, as the editor has one size
    AdjustWindowRectEx :: (rect: *W_RECT, style: u32, menu: s32, ex_style: u32) -> s32 #foreign user32_standalone;
    user32_standalone :: #system_library "user32";

    standalone_class_registered: bool;
    standalone_window_closed: bool;

    standalone_window_proc :: (hwnd: HWND, message: u32, wparam: u64, lparam: s64) -> s64 #c_call {
        if message == WM_CLOSE { standalone_window_closed = true; return 0; }
        return DefWindowProcW(hwnd, message, wparam, lparam);
    }
}
