// export_plugin: the one line that turns an author's struct into a plugin a host can load.

// The plugin formats. CLAP, VST3, LV2 and AU (version 2, macOS only: skipped elsewhere) have adapters; asking
// for another stops the build with a message. STANDALONE isn't a plugin format but a program of its own, on the audio
// devices, which build_plugin compiles separately as an executable: see audio-plugin/standalone.
Plugin_Format :: enum u8 {
    CLAP;
    VST3;
    AU;
    LV2;
    STANDALONE;
}

Export_Options :: struct {
    formats: [] Plugin_Format = .[.CLAP];
}

// Writes the code that exports plugin `T` in each of `options.formats`. Use it once per library, at the top level
// of the program's main file, or a file it #loads (not in an imported module):
//
// ```jai,ignore
// #insert export_plugin(Gain, .{formats = .[.CLAP]});
// ```
//
// `T` must have, inside its struct:
// - `INFO :: Plugin_Info.{...}`, its descriptor;
// - `process :: (plugin: *T, block: *Process_Block)`, run on the audio thread for each stretch of audio.
// It may have, also inside it:
// - `event :: (plugin: *T, event: *Plugin_Event)`, for notes and MIDI, run on the audio thread at the event's sample; PARAM
//   events arrive too, after the field has its new value, whether the host, the editor or a loaded state changed it. It
//   may take a third parameter, `block: *Process_Block`, to [send_event] from the hook;
// - `setup :: (plugin: *T)`, `teardown :: (plugin: *T)`, on the main thread, when the instance is made and destroyed,
//   for what lasts across activations, such as a worker thread or a loaded sample. They aren't called `init` and
//   `deinit` because a procedure in the struct hides the dsp and realtime modules' `init` from the struct's own code;
// - `save_state :: (plugin: *T, out: *[..] u8)`, `load_state :: (plugin: *T, bytes: [] u8, version: u32) -> error: string`,
//   on the main thread, for what a state holds besides parameters;
// - `migrate_state :: (version: u32, saved: *Plugin_Saved_State)`, on the main thread, to bring an older state's parameters up
//   to date (see state.jai);
// - `activate :: (plugin: *T, sample_rate: float64, max_frames: int)`, `deactivate :: (plugin: *T)`, on the main
//   thread, to allocate and free what processing needs;
// - `reset :: (plugin: *T)`, on the audio thread, to clear voices and delay lines;
// - `latency :: (plugin: *T, sample_rate: float64) -> int`, on the main thread, the samples its output lags its input
//   at that rate, for hosts to compensate. Hosts may ask before `activate`, so it must depend on the rate and nothing
//   that changes while active; the core asks once per activation and reports that until the next;
// - `runtime_params :: () -> [] Param_Info`, parameters known only at run time, after the @Param ones (see
//   join_runtime_params in params.jai);
// - `PRESETS :: Plugin_Preset(T).[.{"Warm", .{cutoff = 800}}, ...];`, factory presets (see presets.jai);
// - `HANDLES_BYPASS :: true;`, for a plugin whose `@Param(bypass)` it handles itself in `process`, rather than the core
//   passing its input through (see Bypass_State in instance.jai).
// Fields with `@Param` notes are its parameters (see params.jai), saved and loaded as its state (see state.jai).
export_plugin :: ($T: Type, options: Export_Options = .{}) -> string {
    _ := collect_params(T);   // stops the build here, naming the field, if a @Param note is wrong

    // The exported procedures are in files this #loads: Jacket 0.44.0 exports a procedure only if it's declared in a
    // file of the program's own, and not if it comes from an #insert or an imported module.
    here := replace(#filepath, "\\", "/");
    b: String_Builder;
    print_to_builder(*b, "__AUDIO_PLUGIN_TYPE :: %;\n#load \"%export_class.jai\";\n", T, here);

    // Compiled as an executable with .STANDALONE asked for, the program is the standalone app and exports no plugin
    // format; compiled as a library, .STANDALONE only leaves a marker for build_plugin, which then builds the app.
    if array_find(options.formats, .STANDALONE) {
        Compiler :: #import "Compiler";
        if Compiler.get_build_options().output_type == .EXECUTABLE {
            print_to_builder(*b, "#load \"%standalone/export_standalone.jai\";\n", here);
            return builder_to_string(*b);
        }
        print_to_builder(*b, "#run __Audio_Plugin.note_exported_format(\"STANDALONE\");\n");
    }
    for format: options.formats {
        if format == {
            case .CLAP; print_to_builder(*b, "#load \"%clap/export_clap.jai\";\n", here);
            case .VST3; print_to_builder(*b, "#load \"%vst3/export_vst3.jai\";\n", here);
            case .LV2;  print_to_builder(*b, "#load \"%lv2/export_lv2.jai\";\n", here);
            // Audio Units exist only on macOS; elsewhere .AU is skipped, so one formats list builds everywhere.
            case .AU;   #if OS == .MACOS print_to_builder(*b, "#load \"%au/export_au.jai\";\n", here);
            case .STANDALONE;   // above
            case;       print_to_builder(*b, "#assert false \"audio-plugin.export_plugin: there's no % adapter yet; CLAP, VST3, LV2 and AU have one\";\n", format);
        }
    }
    return builder_to_string(*b);
}

// Stops the build if `info` lacks what every format needs. Runs at compile time.
check_info :: (info: Plugin_Info) {
    assert(info.id.count > 0, "audio-plugin: Plugin_Info needs an id, such as \"org.example.gain\"");
    assert(info.name.count > 0, "audio-plugin: Plugin_Info % needs a name", info.id);
    assert(info.vendor.count > 0, "audio-plugin: Plugin_Info % needs a vendor", info.id);
    assert(info.audio_inputs >= 0 && info.audio_inputs <= MAX_CHANNELS, "audio-plugin: % has % input channels; 0 to % are allowed", info.id, info.audio_inputs, MAX_CHANNELS);
    assert(info.audio_outputs >= 0 && info.audio_outputs <= MAX_CHANNELS, "audio-plugin: % has % output channels; 0 to % are allowed", info.id, info.audio_outputs, MAX_CHANNELS);
    assert(info.sidechain_inputs >= 0 && info.sidechain_inputs <= MAX_CHANNELS, "audio-plugin: % has % sidechain channels; 0 to % are allowed", info.id, info.sidechain_inputs, MAX_CHANNELS);
    assert(info.sidechain_inputs == 0 || info.audio_inputs > 0, "audio-plugin: % has a sidechain with no main audio input; formats treat a sidechain as a second input, so give it audio_inputs, or make the key the main input", info.id);
    for info.features assert(it.count > 0 && !contains(it, " "), "audio-plugin: % has feature \"%\"; features are single words such as \"utility\"", info.id, it);
}

// Stops the build for a `per_voice` parameter in a plugin that has no voices, or nothing that hears of a voice's offset.
check_per_voice :: (params: [] Param_Info, info: Plugin_Info, has_event: bool) {
    count := 0;
    for params {
        if !(it.flags & .PER_VOICE) continue;
        assert(has_event, "audio-plugin: % is marked per_voice, so the plugin needs an `event` procedure, which gets each voice's offset as a PARAM_MOD", it.field);
        assert(info.note_input || info.kind == .INSTRUMENT || info.kind == .NOTE_EFFECT, "audio-plugin: % is marked per_voice, and % takes no notes; set note_input, or kind = .INSTRUMENT", it.field, info.name);
        count += 1;
    }
    assert(count <= MAX_VOICE_OFFSETS, "audio-plugin: % has % per_voice parameters; a Voice_Modulation holds %", info.name, count, MAX_VOICE_OFFSETS);
}

// The same for parameters from `runtime_params`, when it's too late to stop a build: those that can't be per voice are for all voices only, and
// standard error says why. The fixed ones come first, and have been checked.
limit_per_voice :: (params: [] Param_Info, info: Plugin_Info, has_event: bool) {
    takes_notes := info.note_input || info.kind == .INSTRUMENT || info.kind == .NOTE_EFFECT;
    count := 0;
    for * params {
        if !(it.flags & .PER_VOICE) continue;
        count += 1;
        why := ifx !has_event then "the plugin has no `event` procedure" else ifx !takes_notes then "the plugin takes no notes" else ifx count > MAX_VOICE_OFFSETS then tprint("% is the most", MAX_VOICE_OFFSETS) else "";
        if !why continue;
        it.flags &= ~.PER_VOICE;
        print("audio-plugin: % can't have \"%\" per voice: %\n", info.name, it.name, why, to_standard_error = true);
    }
}

// The heap that instances and authors' structs come from: the default heap, whatever `context.allocator` is.
plugin_heap :: () -> Allocator {
    return heap();
}

// A new `T` with its defaults, from [plugin_heap]: what a Plugin_Class's `create` does.
new_plugin_struct :: ($T: Type) -> *void {
    return New(T,, heap());
}

// Frees what [new_plugin_struct] made.
free_plugin_struct :: (user: *void) {
    free(user,, heap());
}

// The Plugin_Class of `T`, which must have what [export_plugin] asks for. export_plugin uses this; a test can too,
// to run a plugin in its own program with no format in between.
make_plugin_class :: ($T: Type) -> Plugin_Class {
    #assert #exists(T.INFO) "audio-plugin.make_plugin_class: the plugin needs INFO :: Plugin_Info.{id = ..., name = ..., vendor = ...}; inside its struct";
    #assert #exists(T.process) "audio-plugin.make_plugin_class: the plugin needs process :: (plugin: *T, block: *Process_Block) inside its struct";
    PARAMS :: #run collect_params(T);
    #run check_info(T.INFO);
    #run check_per_voice(PARAMS, T.INFO, #exists(T.event));
    c: Plugin_Class;
    c.info = T.INFO;
    c.params = PARAMS;
    #if #exists(T.runtime_params) {
        // Known only now, at run time: see join_runtime_params in params.jai. The hook gets a context of its own.
        extra: [] Param_Info;
        with_main_context(#code { extra = T.runtime_params(); });
        c.params = join_runtime_params(PARAMS, extra, size_of(T), T.INFO.name);
        limit_per_voice(c.params, T.INFO, #exists(T.event));
    }
    #if #exists(T.PRESETS) {
        PRESETS_LIST :: #run collect_presets(T);
        c.presets = PRESETS_LIST;
    }
    c.create = () -> *void { return new_plugin_struct(T); };
    c.destroy = free_plugin_struct;
    c.process = (user: *void, block: *Process_Block) { T.process(cast(*T) user, block); };
    #if #exists(T.event) {
        // `event` may take the block as well, to send events from the hook.
        #if #run type_info(type_of(T.event)).argument_types.count == 3
            c.handle_event = (user: *void, event: *Plugin_Event, block: *Process_Block) { T.event(cast(*T) user, event, block); };
        else
            c.handle_event = (user: *void, event: *Plugin_Event, block: *Process_Block) { T.event(cast(*T) user, event); };
    }
    #if #exists(T.setup) c.setup = (user: *void) { T.setup(cast(*T) user); };
    #if #exists(T.teardown) c.teardown = (user: *void) { T.teardown(cast(*T) user); };
    #if #exists(T.save_state) c.save_extra = (user: *void, out: *[..] u8) { T.save_state(cast(*T) user, out); };
    #if #exists(T.load_state) c.load_extra = (user: *void, bytes: [] u8, version: u32) -> error: string { return T.load_state(cast(*T) user, bytes, version); };
    #if #exists(T.migrate_state) c.migrate = (version: u32, saved: *Plugin_Saved_State) { T.migrate_state(version, saved); };
    #if #exists(T.activate) c.activate = (user: *void, sample_rate: float64, max_frames: int) { T.activate(cast(*T) user, sample_rate, max_frames); };
    #if #exists(T.deactivate) c.deactivate = (user: *void) { T.deactivate(cast(*T) user); };
    #if #exists(T.reset) c.reset = (user: *void) { T.reset(cast(*T) user); };
    #if #exists(T.latency) c.latency = (user: *void, sample_rate: float64) -> int { return T.latency(cast(*T) user, sample_rate); };
    #if #exists(T.voice_count) c.voice_count = (user: *void) -> count: int, capacity: int { count, capacity := T.voice_count(cast(*T) user); return count, capacity; };
    #if #exists(T.editor) {
        #assert #exists(T.EDITOR_SIZE) "audio-plugin.make_plugin_class: a plugin with an editor procedure needs EDITOR_SIZE :: int.[width, height]; in logical pixels";
        c.editor = (user: *void, ui: *void) { T.editor(cast(*T) user, xx ui); };
        c.editor_width = T.EDITOR_SIZE[0];
        c.editor_height = T.EDITOR_SIZE[1];
        #if #exists(T.EDITOR_LIMITS) {
            #assert T.EDITOR_LIMITS[0] <= T.EDITOR_SIZE[0] && T.EDITOR_SIZE[0] <= T.EDITOR_LIMITS[2] && T.EDITOR_LIMITS[1] <= T.EDITOR_SIZE[1] && T.EDITOR_SIZE[1] <= T.EDITOR_LIMITS[3] "audio-plugin.make_plugin_class: EDITOR_LIMITS :: int.[min_width, min_height, max_width, max_height]; must hold EDITOR_SIZE";
            c.editor_min_width = T.EDITOR_LIMITS[0];
            c.editor_min_height = T.EDITOR_LIMITS[1];
            c.editor_max_width = T.EDITOR_LIMITS[2];
            c.editor_max_height = T.EDITOR_LIMITS[3];
        }
    }
    #if #exists(T.EDITOR_SCALE_MENU) c.no_scale_menu = !T.EDITOR_SCALE_MENU;
    #if #exists(T.HANDLES_BYPASS) c.handles_bypass = T.HANDLES_BYPASS;
    return c;
}

// The library's name without its ending, from [Build_Options.output_executable_name], which has one for Jacket on Linux and macOS and
// none otherwise. Only the system's own ending goes: the name may have dots of its own.
library_base_name :: (name: string) -> string {
    #if OS == .WINDOWS      ENDING :: ".dll";
    else #if OS == .MACOS   ENDING :: ".dylib";
    else                    ENDING :: ".so";
    result := name;
    if name.count > ENDING.count && ends_with(name, ENDING) result.count -= ENDING.count;
    return result;
}

// At compile time, in a plugin's own build: leaves `<format>.format` beside the shared library, which tells
// build_plugin to package it for that format. Each `<format>/export_<format>.jai` calls it.
note_exported_format :: (format: string) {
    Compiler :: #import "Compiler";
    File :: #import "File";
    o := Compiler.get_build_options();
    if o.output_type != .DYNAMIC_LIBRARY || !o.output_path return;
    File.write_entire_file(tprint("%/%.format", o.output_path, format), format);
}
