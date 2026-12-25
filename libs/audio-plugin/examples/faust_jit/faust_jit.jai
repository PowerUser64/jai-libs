// An effect whose DSP is a Faust program compiled when the plugin loads, by libfaust's LLVM JIT, which is linked in:
// the program comes from FaustJit.dsp beside the plugin, or, if there's none, the copy of FaustJit.dsp built in. Its
// sliders, number entries, checkboxes and buttons become the plugin's parameters, through the core's run-time
// parameter list (`runtime_params`). See the README for when compiling happens, what happens to state and
// automation when the program changes, and libfaust's license, which matters if you give a build of this to anyone.
#import "Basic";
#import "String";
#import "Math";
#import "File";
#import "File_Utilities";
#import "audio-plugin";
#import "faust";

FaustJit :: struct {
    INFO :: Plugin_Info.{
        id = "org.jai-libs.audio-plugin.faust-jit",
        name = "Jai Faust JIT",
        vendor = "jai-libs",
        version = "1.0.0",
        description = "Compiles a Faust program from FaustJit.dsp when it loads",
        url = "https://github.com/PowerUser64/jai-libs",
        features = .["stereo"],
    };

    // Where the run-time parameters live: control i of the program is values[i]. The core reads and writes these as
    // it does @Param fields, so they get its atomics, sample-accurate changes and saved state.
    values: [MAX_CONTROLS] float32;

    dsps: [2] Faust_Dsp;        // one, or one per channel for a mono program; made in activate
    dsp_count: int;
    inputs: [2] [] float32;     // copies of the block's input: Faust's code may not run in place
    zeros: [] float32;          // for program inputs beyond the plugin's two
    scratch: [] float32;        // for program outputs beyond the plugin's two

    // Called once per loaded library, on the host's main thread, before any instance: compiles the program to learn
    // its controls.
    runtime_params :: () -> [] Param_Info {
        return load_program();
    }

    activate :: (using f: *FaustJit, sample_rate: float64, max_frames: int) {
        dsp_count = 0;
        if !program.compiled return;
        // The same source as load_program compiled. While another instance is open, libfaust finds its factory
        // and this costs nothing; otherwise it compiles again, here on the main thread. See compile_program.
        factory, error := compile_program();
        defer close(*factory);      // each instance holds a reference of its own
        // A mono program runs once per channel, as a stereo effect is expected to.
        wanted := ifx program.inputs <= 1 && program.outputs == 1 then 2 else 1;
        for 0..wanted - 1 {
            if error break;
            dsp: Faust_Dsp;
            dsp, error = create_dsp(factory, cast(int) sample_rate);
            if error break;
            dsps[it] = dsp;
            dsp_count += 1;
        }
        if error {
            // All or nothing, so a mono program never runs on one channel only.
            for 0..dsp_count - 1 close(*dsps[it]);
            dsp_count = 0;
            print("FaustJit: % passes sound through: %\n", INFO.name, error, to_standard_error = true);
        }
        push_allocator(plugin_heap());
        for * inputs it.* = NewArray(max_frames, float32);
        zeros = NewArray(max_frames, float32);
        scratch = NewArray(max_frames, float32);
    }

    deactivate :: (using f: *FaustJit) {
        for 0..dsp_count - 1 close(*dsps[it]);
        dsp_count = 0;
        push_allocator(plugin_heap());
        for * inputs { array_free(it.*); it.* = .[]; }
        array_free(zeros);
        array_free(scratch);
        zeros, scratch = .[], .[];
    }

    reset :: (using f: *FaustJit) {
        for 0..dsp_count - 1 clear_state(*dsps[it]);
    }

    process :: (using f: *FaustJit, block: *Process_Block) {
        frames := block.frames;
        if !dsp_count {
            // No program (it didn't compile): pass the sound through unchanged.
            for c: 0..block.outputs.count - 1 {
                if block.outputs[c].data != block.inputs[c].data memcpy(block.outputs[c].data, block.inputs[c].data, frames * size_of(float32));
            }
            return;
        }
        for c: 0..1 memcpy(inputs[c].data, block.inputs[c].data, frames * size_of(float32));

        for k: 0..dsp_count - 1 {
            dsp := *dsps[k];
            // Events split the block, so a new value reaches the program at its own sample.
            for control, i: program.controls dsp.params[control.item].zone.* = values[i];
            ins: [MAX_PROGRAM_CHANNELS] *float32;
            outs: [MAX_PROGRAM_CHANNELS] *float32;
            if dsp_count == 2 {
                if dsp.num_inputs ins[0] = inputs[k].data;
                outs[0] = block.outputs[k].data;
            } else {
                for 0..dsp.num_inputs - 1  ins[it] = ifx it < 2 then inputs[it].data else zeros.data;
                for 0..dsp.num_outputs - 1 outs[it] = ifx it < 2 then block.outputs[it].data else scratch.data;
            }
            compute(dsp, frames, ins.data, outs.data);
        }
        // One output from one instance: both channels get it. No output at all: silence.
        if dsp_count == 1 && program.outputs == 1 memcpy(block.outputs[1].data, block.outputs[0].data, frames * size_of(float32));
        if program.outputs == 0 for c: 0..1 memset(block.outputs[c].data, 0, frames * size_of(float32));
    }
}

// The most controls that become parameters; more are left out, with a message.
MAX_CONTROLS :: 64;

// The plugin has two channels in and out; a program may have up to this many, the rest reading silence.
MAX_PROGRAM_CHANNELS :: 64;

// The file looked for beside the plugin, and the name of the program's top group in the control paths.
DSP_NAME :: "FaustJit";

// The program built in, used when there's no FaustJit.dsp beside the plugin.
DEFAULT_SOURCE :: #run -> string {
    text, ok := read_entire_file(tprint("%FaustJit.dsp", #filepath));
    assert(ok, "faust_jit: FaustJit.dsp should be beside faust_jit.jai");
    return text;
};

// What every instance shares, made once by load_program and only read after.
Program :: struct {
    compiled: bool;             // false if the program didn't compile
    source: string;             // what was compiled, kept so that activate compiles exactly the same
    folder: string;             // the .dsp's folder, searched for what it imports; "" for the built-in program
    inputs: int;
    outputs: int;
    controls: [..] Control;     // one per parameter, in order
    source_path: string;        // the file compiled, or "" for the built-in program
    error: string;              // why it didn't compile
}

Control :: struct {
    item: int;                  // which of a Faust_Dsp's `params` it is
}

program: Program;

// Finds and compiles the program and describes its controls as parameters. On the main thread, from runtime_params.
load_program :: () -> [] Param_Info {
    path := find_dsp_file();
    program.source_path = path;
    program.source = DEFAULT_SOURCE;
    error: string;
    if path {
        text, ok := read_entire_file(path, log_errors = false);
        if ok {
            program.source = text;
            program.folder = copy_string(path_strip_filename(path));
        } else {
            error = tprint("can't read %", path);
        }
    }
    factory: Faust_Factory;
    if !error factory, error = compile_program();
    defer close(*factory);
    probe: Faust_Dsp;
    if !error probe, error = create_dsp(factory, 48000);
    if !error && (probe.num_inputs > MAX_PROGRAM_CHANNELS || probe.num_outputs > MAX_PROGRAM_CHANNELS) {
        error = tprint("the program has % inputs and % outputs; at most % each are allowed", probe.num_inputs, probe.num_outputs, MAX_PROGRAM_CHANNELS);
    }
    error_file := ifx path then tprint("%.error.txt", path_strip_extension(path)) else "";
    if error {
        close(*probe);
        program.error = copy_string(error);
        where := ifx path then path else "the built-in program";
        print("FaustJit: % didn't compile, so the plugin passes sound through unchanged:\n%\n", where, error, to_standard_error = true);
        // Also beside the .dsp, since a host rarely shows a plugin's standard error.
        if error_file write_entire_file(error_file, tprint("% didn't compile:\n%\n", where, error));
        return .[];
    }
    if error_file && file_exists(error_file) file_delete(error_file);
    defer close(*probe);
    program.compiled = true;
    program.inputs = probe.num_inputs;
    program.outputs = probe.num_outputs;

    params: [..] Param_Info;
    for item, index: probe.params {
        if !is_input_control(item.*) continue;     // meters can't be set by the host, and soundfiles aren't loaded
        if params.count == MAX_CONTROLS {
            print("FaustJit: the program has more than % controls; % and those after it aren't parameters\n", MAX_CONTROLS, item.path, to_standard_error = true);
            break;
        }
        p: Param_Info;
        p.name = copy_string(control_name(probe, item));
        p.field = copy_string(item.path);
        p.unit = copy_string(meta_value(item.metadata, "unit"));
        p.kind = .FLOAT32;
        p.offset = start_of(type_info(FaustJit), "values") + params.count * size_of(float32);
        p.flags = .AUTOMATABLE | .MODULATABLE;      // the core takes the second away from switches and steps
        p.id = param_id(item.path);
        id_text := meta_value(item.metadata, "id");
        if id_text {
            n, ok, rest := string_to_int(id_text);
            if ok && !rest && n >= 0 && n < 0xFFFF_FFFF p.id = cast(u32) n;
            else print("FaustJit: % has [id:%], which isn't a whole number; its id is its path's hash\n", item.path, id_text, to_standard_error = true);
        }
        if item.kind == .BUTTON || item.kind == .CHECK_BUTTON {
            p.min, p.max, p.default_value = 0, 1, 0;
            p.flags |= .STEPPED;
        } else {
            p.min, p.max, p.default_value = item.min, item.max, item.init;
            whole :: (x: float64) -> bool { return x == floor(x); }
            // Faust's [scale:log] and [scale:exp] become the parameter's scale, so hosts' lanes and knobs follow it;
            // such a control is continuous even with step 1. One the core can't use (log with min 0) stays linear.
            scale_text := meta_value(item.metadata, "scale");
            if scale_text == "log" p.scale = .LOG;
            else if scale_text == "exp" p.scale = .EXP;
            if p.scale != .LINEAR {
                error := param_scale_error(p);
                if error { print("FaustJit: % has [scale:%], but %; it stays linear\n", item.path, scale_text, error, to_standard_error = true); p.scale = .LINEAR; }
            }
            if p.scale == .LINEAR && item.step == 1 && whole(p.min) && whole(p.max) && whole(p.default_value) p.flags |= .STEPPED;
            p.digits = 2;
            if item.step > 0 && item.step < 1 p.digits = cast(s32) clamp(ceil(-log(cast(float64) item.step) / log(10.0) - 1.0e-9), 0, 6);
            else if item.step >= 1 p.digits = 0;
        }
        array_add(*params, p);
        array_add(*program.controls, .{item = index});
    }
    return params;
}

// Compiles the program's source. A Faust_Factory isn't kept between instances on purpose: libfaust keeps every live
// factory in a global table, and the table's destructor, run when the host unloads the library, deletes what's left
// in it after LLVM's own globals have gone, which crashes (seen under clap-validator, which unloads it after each
// test). So factories live only as long as instances, and nothing is left when the library is unloaded.
compile_program :: () -> Faust_Factory, error: string {
    options: [..] string;
    options.allocator = temp;
    if program.folder array_add(*options, "-I", program.folder);
    factory, error := compile_factory(program.source, options, name = DSP_NAME);
    return factory, error;
}

// The control's label, or its path below the program's top group when another control has the same label.
control_name :: (dsp: Faust_Dsp, item: *Faust_Ui_Item) -> string {
    for dsp.params if it != item && it.label == item.label {
        path := item.path;
        if begins_with(path, "/") path = slice(path, 1, path.count - 1);
        slash := find_index_from_left(path, "/");
        if slash >= 0 path = slice(path, slash + 1, path.count - slash - 1);
        return path;
    }
    return item.label;
}

// FaustJit.dsp beside this plugin, or "" if there's none. For a library inside a bundle (FaustJit.vst3/Contents/
// x86_64-linux/FaustJit.so, FaustJit.clap/Contents/MacOS/FaustJit) the bundle's Contents/Resources and the folder
// holding the bundle are looked in too.
find_dsp_file :: () -> string {
    library := own_library_path();
    if !library return "";
    folder := path_strip_filename(library);
    while folder.count && (ends_with(folder, "/") || ends_with(folder, "\\")) folder.count -= 1;
    candidates: [..] string;
    candidates.allocator = temp;
    array_add(*candidates, tprint("%/%.dsp", folder, DSP_NAME));
    contents := path_strip_filename(folder);
    while contents.count && (ends_with(contents, "/") || ends_with(contents, "\\")) contents.count -= 1;
    if ends_with(contents, "/Contents") || ends_with(contents, "\\Contents") {
        array_add(*candidates, tprint("%/Resources/%.dsp", contents, DSP_NAME));
        bundle := slice(contents, 0, contents.count - "/Contents".count);
        array_add(*candidates, tprint("%%.dsp", path_strip_filename(bundle), DSP_NAME));
    }
    for candidates if file_exists(it) return copy_string(it);
    return "";
}

// The path of the shared library this code is in.
#if OS == .WINDOWS {
    #scope_file
    Utf8 :: #import "Windows_Utf8";
    faust_jit_kernel32 :: #system_library "kernel32";
    GetModuleHandleExW :: (flags: u32, name: *u16, module: **void) -> s32 #foreign faust_jit_kernel32;
    GetModuleFileNameW :: (module: *void, name: *u16, size: u32) -> u32 #foreign faust_jit_kernel32;
    FROM_ADDRESS :: 0x4;            // GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS
    UNCHANGED_REFCOUNT :: 0x2;      // GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT
    #scope_export

    own_library_path :: () -> string {
        module: *void;
        if !GetModuleHandleExW(FROM_ADDRESS | UNCHANGED_REFCOUNT, cast(*u16) cast(*void) own_library_path, *module) return "";
        buffer: [4096] u16;
        n := GetModuleFileNameW(module, buffer.data, buffer.count);
        if n == 0 || n >= buffer.count return "";
        path, ok := Utf8.wide_to_utf8(buffer.data, cast(s32) n);
        if !ok return "";
        return replace(path, "\\", "/");
    }
} else {
    #scope_file
    Posix :: #import "POSIX";
    #scope_export

    own_library_path :: () -> string {
        info: Posix.Dl_info;
        if !Posix.dladdr(cast(*void) own_library_path, *info) || !info.dli_fname return "";
        return copy_string(to_string(info.dli_fname));
    }
}

#run assert(MAX_CONTROLS * size_of(float32) <= size_of(type_of(FaustJit.values)));

#insert #run export_plugin(FaustJit, .{formats = .[.CLAP, .VST3, .AU]});

// Where a struct's member starts. The official compiler has no offset_of.
start_of :: (info: *Type_Info_Struct, field: string) -> int {
    for info.members if it.name == field return it.offset_in_bytes;
    assert(false, "% has no member %", info.name, field);
    return 0;
}
