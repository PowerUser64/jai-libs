// Faust: compile Faust DSP programs from Jai at run time and process audio with them.
//
// ```jai
// dsp, error := compile_dsp(#string END
//     import("stdfaust.lib");
//     gain = hslider("gain", 0.5, 0, 1, 0.01);
//     process = *(gain);
// END);
// defer close(*dsp);
// assert(error == "", error);
//
// assert(set_param(*dsp, "gain", 0.25));
// input := float32.[4, 8];
// output: [2] float32;
// assert(compute(*dsp, .[input], .[output]));
// assert(output[0] == 1 && output[1] == 2);
// ```
//
// Faust's standard libraries are compiled into the archive, so `import("stdfaust.lib")` works with no install. Procedures
// that can fail return an error string last, empty on success and in temporary storage.
//
// Memory: libfaust and LLVM allocate factories and instances themselves, not from `context.allocator`, and [close] gives
// that memory back. Everything else you get comes from `context.allocator`, so `,, temp` works on any call, unless its
// comment says it's static or lasts as long as the [Faust_Dsp].
//
// A call on a closed or zero [Faust_Factory] or [Faust_Dsp] returns its error or `false`; where it has neither, it fails
// an assertion saying so.
//
// libfaust can't run at compile time: in `#run`, these calls stop the build and say so. See README.md for why, and for
// the threading rules.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "faust/c";`, which is the module this one
// uses, so `dsp.handle` passes straight to it.

#import "Basic";
#import "String";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

#scope_file
#import "File_Utilities";
#import "Math";
#scope_export

#load "target.jai";

// The Faust version of the headers this binding was generated from. [faust_version] asks the linked library.
FAUST_VERSION :: C.FAUSTVERSION;

// Which of libfaust's two compilers to use. Both take the same language and give the same results; the interpreter
// needs no executable memory (some platforms forbid JITs) and starts faster, the JIT runs far faster.
Faust_Backend :: enum u8 {
    LLVM;
    INTERPRETER;
}

// A compiled program, from which any number of instances are made. Compiling the same source with the same options
// again gives the same factory, with one more reference. [close] releases one reference.
Faust_Factory :: struct {
    handle: *void;
    backend: Faust_Backend;
}

// One running instance, with its own delay lines and parameter values. Release it with [close], which may run under
// another allocator than the one it was made with.
Faust_Dsp :: struct {
    handle: *void;
    factory: Faust_Factory; // This instance holds a reference of its own.
    num_inputs: int;
    num_outputs: int;
    sample_rate: int;

    ui: [] Faust_Ui_Item; // Every widget and group, in declaration order.
    params: [] *Faust_Ui_Item; // The items of `ui` that have a value, which is all but groups and soundfiles.
    metadata: [] Faust_Meta; // The program's `declare` statements.

    allocator: Allocator;
    owned: [] string; // What `ui` and `metadata` point into.
}

// What a [Faust_Ui_Item] is.
Faust_Ui_Kind :: enum u8 {
    OPEN_TAB_BOX;
    OPEN_HORIZONTAL_BOX;
    OPEN_VERTICAL_BOX;
    CLOSE_BOX;
    BUTTON;
    CHECK_BUTTON;
    VERTICAL_SLIDER;
    HORIZONTAL_SLIDER;
    NUM_ENTRY;
    HORIZONTAL_BARGRAPH;
    VERTICAL_BARGRAPH;
    SOUNDFILE;
}

// One `[key:value]` from a label, or one `declare` statement. Lasts as long as the [Faust_Dsp].
Faust_Meta :: struct {
    key: string;
    value: string;
}

// A group, a control or a meter. Strings live as long as the [Faust_Dsp].
Faust_Ui_Item :: struct {
    kind: Faust_Ui_Kind;
    depth: int; // How many groups enclose this.
    label: string;
    path: string; // "/group/subgroup/label"
    init: float32; // Zero for buttons and bargraphs.
    min: float32;
    max: float32;
    step: float32;
    zone: *float32; // The live value. Null for groups and soundfiles.
    metadata: [] Faust_Meta; // From `[unit:Hz]` in the label.
    url: string; // Soundfiles only.
}

// Whether this is a value DSP code reads: everything but meters. Meters are written by [compute].
is_input_control :: (item: Faust_Ui_Item) -> bool {
    return item.kind >= .BUTTON && item.kind <= .NUM_ENTRY;
} @UseResult

// Whether this item opens a group, which a [Faust_Ui_Kind.CLOSE_BOX] item later closes.
is_group :: (item: Faust_Ui_Item) -> bool {
    return item.kind <= .OPEN_VERTICAL_BOX;
} @UseResult

// ---- Compiling ------------------------------------------------------------------------------------------------------

// Compiles Faust source into a running instance in one call. `options` are the arguments of the `faust` command, such
// as "-I", "folder" or "-vec". Returns a zero [Faust_Dsp] and the compiler's message on failure, and [close] accepts
// that too. `opt_level` -1 is LLVM's highest; `target` "" is [faust_runnable_target], and anything else, as "triple:cpu", is
// used as given.
//
// ```jai
// #import "String";
//
// dsp, error := compile_dsp("process = *(2);", sample_rate = 44100);
// defer close(*dsp);
// assert(error == "" && dsp.num_inputs == 1 && dsp.sample_rate == 44100);
//
// _, syntax_error := compile_dsp("process = oops;");
// assert(contains(syntax_error, "oops"));
// ```
compile_dsp :: (source: string, sample_rate := 48000, options: [] string = .[], name := "faust", backend := Faust_Backend.LLVM, target := "", opt_level := -1) -> Faust_Dsp, error: string {
    factory, error := compile_factory(source, options, name, backend, target, opt_level);
    if error return .{}, error;
    defer close(*factory); // The instance took its own reference.
    dsp, instance_error := create_dsp(factory, sample_rate);
    return dsp, instance_error;
} @Opens

// Compiles Faust source into a [Faust_Factory], for making instances with [create_dsp]. Release it with [close].
compile_factory :: (source: string, options: [] string = .[], name := "faust", backend := Faust_Backend.LLVM, target := "", opt_level := -1) -> Faust_Factory, error: string {
    refuse_compile_time("compile_factory");
    if !trim(source) return .{}, "empty Faust program";
    error := check_can_compile(options);
    if error return .{}, error;
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    argc, argv := c_arguments(options);
    handle: *void;
    if #complete backend == {
        case .LLVM;
            handle = C.createCDSPFactoryFromString(temp_c_string(name), temp_c_string(source), argc, argv, temp_c_string(jit_target(target)), message.data, cast(s32) opt_level);
        case .INTERPRETER;
            handle = C.createCInterpreterDSPFactoryFromString(temp_c_string(name), temp_c_string(source), argc, argv, message.data);
    }
    result, the_error := factory_or_error(handle, backend, message.data);
    return result, the_error;
} @Opens

// As [compile_factory], from a .dsp file. The file's folder is searched for what it imports.
compile_factory_from_file :: (path: string, options: [] string = .[], backend := Faust_Backend.LLVM, target := "", opt_level := -1) -> Faust_Factory, error: string {
    refuse_compile_time("compile_factory_from_file");
    error := check_can_compile(options);
    if error return .{}, error;
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    argc, argv := c_arguments(options);
    handle: *void;
    if #complete backend == {
        case .LLVM;
            handle = C.createCDSPFactoryFromFile(temp_c_string(path), argc, argv, temp_c_string(jit_target(target)), message.data, cast(s32) opt_level);
        case .INTERPRETER;
            handle = C.createCInterpreterDSPFactoryFromFile(temp_c_string(path), argc, argv, message.data);
    }
    // Upstream gives no message for a missing file.
    if !handle && !message[0] && !file_exists(path) return .{}, tprint("faust.compile_factory_from_file: no such file: %", path);
    result, the_error := factory_or_error(handle, backend, message.data);
    return result, the_error;
} @Opens

// Releases this reference and zeroes the struct. Instances hold references of their own, so the order of [close] calls
// doesn't matter. Safe twice, and on a zero value.
close :: (factory: *Faust_Factory) {
    if !factory.handle return;
    C.faustjai_start();
    if #complete factory.backend == {
        case .LLVM; C.deleteCDSPFactory(factory.handle);
        case .INTERPRETER; C.deleteCInterpreterDSPFactory(factory.handle);
    }
    factory.* = .{};
}

// Another reference to the same factory, to be closed separately. A zero factory gives a zero factory.
retain :: (factory: Faust_Factory) -> Faust_Factory {
    if !factory.handle return .{};
    found, ok := factory_from_sha_key(sha_key(factory,, temp), factory.backend);
    assert(ok, "faust.retain: a live factory is missing from upstream's table");
    return found;
} @Opens

// Finds a factory by its [sha_key] in the table of those alive in this process, with one more reference.
factory_from_sha_key :: (key: string, backend := Faust_Backend.LLVM) -> Faust_Factory, found: bool {
    refuse_compile_time("factory_from_sha_key");
    C.faustjai_start();
    handle: *void;
    if #complete backend == {
        case .LLVM; handle = C.getCDSPFactoryFromSHAKey(temp_c_string(key));
        case .INTERPRETER; handle = C.getCInterpreterDSPFactoryFromSHAKey(temp_c_string(key));
    }
    if !handle return .{}, false;
    return .{ handle, backend }, true;
} @Opens

// The [sha_key] of every factory alive in this process. From `context.allocator` as one block, so `array_free` it.
all_factory_keys :: (backend := Faust_Backend.LLVM) -> [] string {
    refuse_compile_time("all_factory_keys");
    C.faustjai_start();
    if #complete backend == {
        case .LLVM; return take_string_list(C.getAllCDSPFactories());
        case .INTERPRETER; return take_string_list(C.getAllCInterpreterDSPFactories());
    }
} @UseResult

// ---- Factory queries ------------------------------------------------------------------------------------------------
//
// Strings come from `context.allocator`, so `free` them or call these with `,, temp`. Lists come as one block, so
// `array_free` frees the strings too.

// A key for this program and these options, the same across runs.
sha_key :: (factory: Faust_Factory) -> string {
    if !is_open(factory, "sha_key") return "";
    if factory.backend == .INTERPRETER return take_string(C.faustjai_interpreter_sha_key(factory.handle));
    return take_string(C.getCSHAKey(factory.handle));
} @UseResult

// The name given when compiling.
factory_name :: (factory: Faust_Factory) -> string {
    if !is_open(factory, "factory_name") return "";
    if factory.backend == .INTERPRETER return take_string(C.faustjai_interpreter_name(factory.handle));
    return take_string(C.getCName(factory.handle));
} @UseResult

// The program's UI and metadata as Faust's JSON description.
factory_json :: (factory: Faust_Factory) -> string {
    if !is_open(factory, "factory_json") return "";
    if #complete factory.backend == {
        case .LLVM; return take_string(C.getCDSPFactoryJSON(factory.handle));
        case .INTERPRETER; return take_string(C.getCInterpreterDSPFactoryJSON(factory.handle));
    }
} @UseResult

// The .lib files the program used.
factory_libraries :: (factory: Faust_Factory) -> [] string {
    if !is_open(factory, "factory_libraries") return .[];
    if #complete factory.backend == {
        case .LLVM; return take_string_list(C.getCDSPFactoryLibraryList(factory.handle));
        case .INTERPRETER; return take_string_list(C.getCInterpreterDSPFactoryLibraryList(factory.handle));
    }
} @UseResult

// The compiler's warnings. LLVM only; empty for the interpreter, whose C API has no such call.
factory_warnings :: (factory: Faust_Factory) -> [] string {
    if !is_open(factory, "factory_warnings") return .[];
    if factory.backend != .LLVM return .[];
    return take_string_list(C.getCWarningMessages(factory.handle));
} @UseResult

// The options the program was compiled with, normalized. LLVM only; "" for the interpreter.
factory_compile_options :: (factory: Faust_Factory) -> string {
    if !is_open(factory, "factory_compile_options") return "";
    if factory.backend != .LLVM return "";
    return take_string(C.getCDSPFactoryCompileOptions(factory.handle));
} @UseResult

// The LLVM target ("triple:cpu") the factory was compiled for. LLVM only; "" for the interpreter.
factory_target :: (factory: Faust_Factory) -> string {
    if !is_open(factory, "factory_target") return "";
    if factory.backend != .LLVM return "";
    return take_string(C.getCTarget(factory.handle));
} @UseResult

// The expanded program: libraries inlined, one definition per line. LLVM only; "" for the interpreter.
factory_dsp_code :: (factory: Faust_Factory) -> string {
    if !is_open(factory, "factory_dsp_code") return "";
    if factory.backend != .LLVM return "";
    return take_string(C.getCDSPCode(factory.handle));
} @UseResult

// ---- Saving and loading factories -----------------------------------------------------------------------------------
//
// Compiling a large program can take seconds; loading a saved one takes milliseconds. Bitcode and IR are portable
// across CPUs of the same family, machine code only between identical targets. The interpreter has bitcode only.
// `write_*` return text from `context.allocator`, so `free` it or call them with `,, temp`.

// Bitcode as text (LLVM: base64), safe to store anywhere.
//
// ```jai
// factory, error := compile_factory("process = *(3);");
// defer close(*factory);
// assert(error == "", error);
//
// text := write_bitcode(factory);
// defer free(text);
// loaded, load_error := read_bitcode(text);
// defer close(*loaded);
// assert(load_error == "" && loaded.handle != null, load_error);
// ```
write_bitcode :: (factory: Faust_Factory) -> string {
    if !is_open(factory, "write_bitcode") return "";
    C.faustjai_start();
    if #complete factory.backend == {
        case .LLVM; return take_string(C.writeCDSPFactoryToBitcode(factory.handle));
        case .INTERPRETER; return take_string(C.writeCInterpreterDSPFactoryToBitcode(factory.handle));
    }
} @UseResult

// A factory from [write_bitcode]'s text.
read_bitcode :: (data: string, backend := Faust_Backend.LLVM, target := "", opt_level := -1) -> Faust_Factory, error: string {
    refuse_compile_time("read_bitcode");
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    handle: *void;
    if #complete backend == {
        case .LLVM; handle = C.readCDSPFactoryFromBitcode(temp_c_string(data), temp_c_string(jit_target(target)), message.data, cast(s32) opt_level);
        case .INTERPRETER; handle = C.readCInterpreterDSPFactoryFromBitcode(temp_c_string(data), message.data);
    }
    result, error := factory_or_error(handle, backend, message.data);
    return result, error;
} @Opens

// Writes bitcode to a file, and says whether that worked. [load_bitcode] wants an interpreter factory's file to end in
// `.fbc`.
save_bitcode :: (factory: Faust_Factory, path: string) -> ok: bool {
    if !factory.handle return false;
    C.faustjai_start();
    if #complete factory.backend == {
        case .LLVM; return C.writeCDSPFactoryToBitcodeFile(factory.handle, temp_c_string(path));
        case .INTERPRETER; return C.writeCInterpreterDSPFactoryToBitcodeFile(factory.handle, temp_c_string(path));
    }
}

// A factory from a file [save_bitcode] wrote.
load_bitcode :: (path: string, backend := Faust_Backend.LLVM, target := "", opt_level := -1) -> Faust_Factory, error: string {
    refuse_compile_time("load_bitcode");
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    handle: *void;
    if #complete backend == {
        case .LLVM; handle = C.readCDSPFactoryFromBitcodeFile(temp_c_string(path), temp_c_string(jit_target(target)), message.data, cast(s32) opt_level);
        case .INTERPRETER; handle = C.readCInterpreterDSPFactoryFromBitcodeFile(temp_c_string(path), message.data);
    }
    result, error := factory_or_error(handle, backend, message.data);
    return result, error;
} @Opens

// LLVM IR as text. LLVM only: asserts on an interpreter factory.
write_ir :: (factory: Faust_Factory) -> string {
    if !is_llvm(factory, "write_ir") return "";
    C.faustjai_start();
    return take_string(C.writeCDSPFactoryToIR(factory.handle));
} @UseResult

// A factory from [write_ir]'s text.
read_ir :: (ir: string, target := "", opt_level := -1) -> Faust_Factory, error: string {
    refuse_compile_time("read_ir");
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    handle := C.readCDSPFactoryFromIR(temp_c_string(ir), temp_c_string(jit_target(target)), message.data, cast(s32) opt_level);
    result, error := factory_or_error(handle, .LLVM, message.data);
    return result, error;
} @Opens

// Writes IR to a file, and says whether that worked. LLVM only: asserts on an interpreter factory.
save_ir :: (factory: Faust_Factory, path: string) -> ok: bool {
    if !is_llvm(factory, "save_ir") return false;
    C.faustjai_start();
    return C.writeCDSPFactoryToIRFile(factory.handle, temp_c_string(path));
}

// A factory from a file [save_ir] wrote.
load_ir :: (path: string, target := "", opt_level := -1) -> Faust_Factory, error: string {
    refuse_compile_time("load_ir");
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    handle := C.readCDSPFactoryFromIRFile(temp_c_string(path), temp_c_string(jit_target(target)), message.data, cast(s32) opt_level);
    result, error := factory_or_error(handle, .LLVM, message.data);
    return result, error;
} @Opens

// Machine code as text (base64) for `target`, "" for this machine. Loads without running LLVM's optimizer. LLVM only:
// asserts on an interpreter factory.
write_machine_code :: (factory: Faust_Factory, target := "") -> string {
    if !is_llvm(factory, "write_machine_code") return "";
    C.faustjai_start();
    return take_string(C.writeCDSPFactoryToMachine(factory.handle, temp_c_string(target)));
} @UseResult

// A factory from [write_machine_code]'s text.
read_machine_code :: (data: string, target := "") -> Faust_Factory, error: string {
    refuse_compile_time("read_machine_code");
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    handle := C.readCDSPFactoryFromMachine(temp_c_string(data), temp_c_string(jit_target(target)), message.data);
    result, error := factory_or_error(handle, .LLVM, message.data);
    return result, error;
} @Opens

// Writes machine code to a file, and says whether that worked. LLVM only: asserts on an interpreter factory.
save_machine_code :: (factory: Faust_Factory, path: string, target := "") -> ok: bool {
    if !is_llvm(factory, "save_machine_code") return false;
    C.faustjai_start();
    return C.writeCDSPFactoryToMachineFile(factory.handle, temp_c_string(path), temp_c_string(target));
}

// A factory from a file [save_machine_code] wrote.
load_machine_code :: (path: string, target := "") -> Faust_Factory, error: string {
    refuse_compile_time("load_machine_code");
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    handle := C.readCDSPFactoryFromMachineFile(temp_c_string(path), temp_c_string(jit_target(target)), message.data);
    result, error := factory_or_error(handle, .LLVM, message.data);
    return result, error;
} @Opens

// ---- Instances ------------------------------------------------------------------------------------------------------

// A new instance of `factory`, initialized for `sample_rate`. It keeps the factory alive until closed. Its `ui`,
// `params` and `metadata` come from `context.allocator`; [close] frees them under that same allocator.
create_dsp :: (factory: Faust_Factory, sample_rate := 48000) -> Faust_Dsp, error: string {
    if !factory.handle return .{}, "faust.create_dsp: this Faust_Factory isn't open; get one from compile_factory";
    if !is_valid_sample_rate(sample_rate) return .{}, tprint("faust.create_dsp: % isn't a sample rate", sample_rate);
    C.faustjai_start();
    handle: *void;
    if #complete factory.backend == {
        case .LLVM; handle = C.createCDSPInstance(factory.handle);
        case .INTERPRETER; handle = C.createCInterpreterDSPInstance(factory.handle);
    }
    if !handle return .{}, "faust.create_dsp: libfaust couldn't create an instance";
    dsp := make_dsp(handle, factory);
    init(*dsp, sample_rate);
    return dsp, "";
} @Opens

// A new instance of the same program, with its own state, in the state of a freshly initialized one with the same
// sample rate and parameter defaults.
clone :: (dsp: *Faust_Dsp) -> Faust_Dsp, error: string {
    if !dsp.handle return .{}, "faust.clone: this Faust_Dsp isn't open; get one from compile_dsp";
    result, error := create_dsp(dsp.factory, dsp.sample_rate);
    return result, error;
} @Opens

// Frees the instance and its reference to the factory, under the allocator it was made with, and zeroes the struct. Safe
// twice, and on a zero value, so `defer close(*dsp)` straight after [compile_dsp] is fine whether or not it failed.
close :: (dsp: *Faust_Dsp) {
    if !dsp.handle return;
    C.faustjai_start();
    if #complete dsp.factory.backend == {
        case .LLVM; C.deleteCDSPInstance(dsp.handle);
        case .INTERPRETER; C.deleteCInterpreterDSPInstance(dsp.handle);
    }
    close(*dsp.factory);
    push_allocator(dsp.allocator);
    for *item: dsp.ui array_free(item.metadata);
    array_free(dsp.ui);
    array_free(dsp.params);
    array_free(dsp.metadata);
    for dsp.owned free(it);
    array_free(dsp.owned);
    dsp.* = .{};
}

// Everything: constants for the sample rate, static tables, parameters to their defaults, and silence in the state.
init :: (dsp: *Faust_Dsp, sample_rate: int) {
    if !is_open(dsp, "init") return;
    if !is_valid_sample_rate(sample_rate) {
        assert(false, "faust.init: % isn't a sample rate", sample_rate);
        return;
    }
    if #complete dsp.factory.backend == {
        case .LLVM; C.initCDSPInstance(dsp.handle, cast(s32) sample_rate);
        case .INTERPRETER; C.initCInterpreterDSPInstance(dsp.handle, cast(s32) sample_rate);
    }
    dsp.sample_rate = sample_rate;
}

// Clears delay lines and other state, keeping parameters. For the next note or the next file.
clear_state :: (dsp: *Faust_Dsp) {
    if !is_open(dsp, "clear_state") return;
    if #complete dsp.factory.backend == {
        case .LLVM; C.instanceClearCDSPInstance(dsp.handle);
        case .INTERPRETER; C.instanceClearCInterpreterDSPInstance(dsp.handle);
    }
}

// Sets every parameter back to its default. State is kept.
reset_params :: (dsp: *Faust_Dsp) {
    if !is_open(dsp, "reset_params") return;
    if #complete dsp.factory.backend == {
        case .LLVM; C.instanceResetUserInterfaceCDSPInstance(dsp.handle);
        case .INTERPRETER; C.instanceResetUserInterfaceCInterpreterDSPInstance(dsp.handle);
    }
}

// ---- Audio ----------------------------------------------------------------------------------------------------------

// Runs the program over one block. Every channel must have the same length, and there must be exactly dsp.num_inputs
// and dsp.num_outputs of them; otherwise, or on a closed [Faust_Dsp], this returns false and touches nothing. Input and
// output may not overlap unless the program has been checked to allow it. Doesn't allocate or lock for up to
// [FAUST_MAX_STACK_CHANNELS] channels, so it can run on an audio thread; above that it uses temporary storage.
compute :: (dsp: *Faust_Dsp, inputs: [][] float32, outputs: [][] float32) -> bool {
    if !dsp.handle return false;
    if inputs.count != dsp.num_inputs || outputs.count != dsp.num_outputs return false;
    frames := -1;
    for inputs {
        if frames == -1 frames = it.count;
        else if it.count != frames return false;
    }
    for outputs {
        if frames == -1 frames = it.count;
        else if it.count != frames return false;
    }
    if frames > S32_MAX return false;
    if frames <= 0 return true;

    in_stack: [FAUST_MAX_STACK_CHANNELS] *float32 = ---;
    out_stack: [FAUST_MAX_STACK_CHANNELS] *float32 = ---;
    in_pointers := in_stack.data;
    out_pointers := out_stack.data;
    if inputs.count > FAUST_MAX_STACK_CHANNELS in_pointers = cast(**float32) talloc(inputs.count * size_of(*float32));
    if outputs.count > FAUST_MAX_STACK_CHANNELS out_pointers = cast(**float32) talloc(outputs.count * size_of(*float32));
    for inputs in_pointers[it_index] = it.data;
    for outputs out_pointers[it_index] = it.data;
    compute(dsp, frames, in_pointers, out_pointers);
    return true;
}

// As above, with no checks but for a closed [Faust_Dsp]: arrays of num_inputs and num_outputs pointers to `frames`
// samples each.
compute :: (dsp: *Faust_Dsp, frames: int, inputs: **float32, outputs: **float32) {
    if !is_open(dsp, "compute") return;
    if #complete dsp.factory.backend == {
        case .LLVM; C.computeCDSPInstance(dsp.handle, cast(s32) frames, inputs, outputs);
        case .INTERPRETER; C.computeCInterpreterDSPInstance(dsp.handle, cast(s32) frames, inputs, outputs);
    }
}

// How many channels [compute] handles without temporary storage.
FAUST_MAX_STACK_CHANNELS :: 64;

// Runs a program for `frames` samples and returns its outputs, from `context.allocator` as one block: release them with
// [free_channels]. Inputs, if the program has any, read silence.
//
// ```jai
// dsp, error := compile_dsp("process = 0.5, 0.25;");
// defer close(*dsp);
// assert(error == "", error);
//
// channels := render(*dsp, 16);
// defer free_channels(channels);
// assert(channels.count == 2 && channels[0].count == 16);
// assert(channels[0][15] == 0.5 && channels[1][15] == 0.25);
// ```
render :: (dsp: *Faust_Dsp, frames: int) -> [][] float32 {
    empty: [][] float32;
    if !is_open(dsp, "render") return empty;
    outputs := alloc_channels(dsp.num_outputs, frames);
    inputs := alloc_channels(dsp.num_inputs, frames);
    defer free_channels(inputs);
    ok := compute(dsp, inputs, outputs);
    assert(ok, "faust.render: % frames is too many for one call", frames);
    return outputs;
} @UseResult

// `channels` buffers of `frames` zeroed samples each, in one allocation from `context.allocator`. Release them with
// [free_channels].
alloc_channels :: (channels: int, frames: int) -> [][] float32 {
    result: [][] float32;
    assert(frames >= 0, "faust.alloc_channels: % frames", frames);
    if channels <= 0 || frames < 0 return result;
    bytes := channels * size_of([] float32) + channels * frames * size_of(float32);
    memory := alloc(bytes);
    memset(memory, 0, bytes);
    result.data = cast(*[] float32) memory;
    result.count = channels;
    samples := cast(*float32) (result.data + channels);
    for *result {
        it.data = samples + it_index * frames;
        it.count = frames;
    }
    return result;
} @UseResult

// Frees what [render] or [alloc_channels] returned, under the allocator they used.
free_channels :: (channels: [][] float32) {
    if channels.data free(channels.data);
}

// ---- Parameters -----------------------------------------------------------------------------------------------------

// Finds a parameter by label ("freq"), by full path ("/synth/osc/freq"), or by the end of its path ("osc/freq").
// Returns null if nothing matches, or if more than one does: two oscillators may each have a "freq", and silently
// choosing one of them would be worse. The result lasts as long as the [Faust_Dsp].
find_param :: (dsp: *Faust_Dsp, name: string) -> *Faust_Ui_Item {
    found: *Faust_Ui_Item;
    count := 0;
    for dsp.params {
        if it.path == name return it;
        if path_ends_with(it.path, name) {
            found = it;
            count += 1;
        }
    }
    return ifx count == 1 then found else null;
} @UseResult

// Sets a control by name. False if there is no such control, the name is ambiguous, or it names a meter. Values outside
// the declared range are clamped, as a slider would clamp them, unless `clamp` is false. The linear search is meant for
// control-rate use; keep the result of [find_param] if you do this per block.
set_param :: (dsp: *Faust_Dsp, name: string, value: float32, clamp := true) -> bool {
    param := find_param(dsp, name);
    if !param || !is_input_control(param.*) return false;
    set_param(param, value, clamp);
    return true;
}

// Sets a control found earlier. Asserts on a null item, a group or a meter.
set_param :: (param: *Faust_Ui_Item, value: float32, clamp := true) {
    if !param || !is_input_control(param.*) {
        assert(false, "faust.set_param: that isn't a control; find_param returns null for a name it can't find");
        return;
    }
    v := value;
    if clamp && param.kind != .BUTTON && param.kind != .CHECK_BUTTON {
        if v < param.min v = param.min;
        if v > param.max v = param.max;
    }
    param.zone.* = v;
}

// Reads a control, or the value a meter was given by the last [compute].
get_param :: (dsp: *Faust_Dsp, name: string) -> value: float32, found: bool {
    param := find_param(dsp, name);
    if !param return 0, false;
    return param.zone.*, true;
} @UseResult

// Reads a control or meter found earlier. Asserts on a null item, or on a group or soundfile, which have no value.
get_param :: (param: *Faust_Ui_Item) -> float32 {
    if !param || !param.zone {
        assert(false, "faust.get_param: that has no value; find_param returns null for a name it can't find");
        return 0;
    }
    return param.zone.*;
} @UseResult

// The value of a metadata key, "" if absent, as in meta_value(param.metadata, "unit"). It lasts as long as `metadata`.
meta_value :: (metadata: [] Faust_Meta, key: string) -> string {
    for metadata if it.key == key return it.value;
    return "";
} @UseResult

// ---- Tools ----------------------------------------------------------------------------------------------------------

// Libfaust's version, as static text.
//
// ```jai
// #import "String";
//
// assert(begins_with(faust_version(), FAUST_VERSION));
// ```
faust_version :: () -> string {
    refuse_compile_time("faust_version");
    return to_string(C.getCLibFaustVersion());
} @UseResult

// libfaust's own choice of target for this machine, "triple:cpu", from `context.allocator`. On x64 this is LLVM's name for
// the CPU, which may imply instructions it can't run: [faust_runnable_target] is what compiling uses by default. Passing
// this as `target` gets libfaust's choice regardless.
faust_machine_target :: () -> string {
    refuse_compile_time("faust_machine_target");
    return take_string(C.getCDSPMachineTarget());
} @UseResult

// The .lib files compiled into the archive, as `import` names them. The list comes from `context.allocator`, so
// `array_free` it; the names in it are static.
//
// ```jai
// names := faust_embedded_libraries();
// defer array_free(names);
// assert(array_find(names, "stdfaust.lib"));
// ```
faust_embedded_libraries :: () -> [] string {
    refuse_compile_time("faust_embedded_libraries");
    names := NewArray(C.faustjai_embedded_library_count(), string);
    for *names it.* = to_string(C.faustjai_embedded_library_name(cast(s32) it_index));
    return names;
} @UseResult

// The static text of an embedded .lib file, "" if there is no such file.
faust_embedded_library :: (name: string) -> string {
    refuse_compile_time("faust_embedded_library");
    data := C.faustjai_embedded_library(temp_c_string(name));
    if !data return "";
    return to_string(data);
} @UseResult

// The program as one self-contained text, with imported libraries inlined, and the key of that text. Both come from
// `context.allocator`, so `free` them.
faust_expand_source :: (source: string, options: [] string = .[], name := "faust") -> expanded: string, key: string, error: string {
    refuse_compile_time("faust_expand_source");
    error := check_no_lib_context();
    if error return "", "", error;
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    key: [SHA_BUFFER] u8;
    argc, argv := c_arguments(options);
    result := C.expandCDSPFromString(temp_c_string(name), temp_c_string(source), argc, argv, key.data, message.data);
    if !result || message[0] {
        if result C.freeCMemory(result);
        return "", "", clean_error(message.data);
    }
    return take_string(result), copy_string(to_string(key.data)), "";
} @UseResult

// SHA-1 of a text as lower-case hex, the way libfaust computes keys. From `context.allocator`.
//
// ```jai
// #import "String";
//
// key := faust_sha1("abc");
// defer free(key);
// assert(to_upper_copy(key,, temp) == "A9993E364706816ABA3E25717850C26C9CD0D89D");
// ```
faust_sha1 :: (text: string) -> string {
    refuse_compile_time("faust_sha1");
    key: [SHA_BUFFER] u8;
    C.generateCSHA1(temp_c_string(text), key.data);
    return copy_string(to_string(key.data));
} @UseResult

// Translates a program to source code in another language: "c", "cpp" or "interp" in this archive. The code comes from
// `context.allocator`, so `free` it.
//
// ```jai
// #import "String";
//
// code, error := faust_translate("process = *(0.5);", "c");
// defer free(code);
// assert(error == "" && contains(code, "compute"), error);
// ```
faust_translate :: (source: string, language: string, options: [] string = .[], name := "faust") -> code: string, error: string {
    refuse_compile_time("faust_translate");
    error := check_no_lib_context();
    if error return "", error;
    faust_lib_context();
    message: [ERROR_BUFFER] u8;
    argc, argv := c_arguments(options);
    inputs, outputs: s32;
    box := C.CDSPToBoxes(temp_c_string(name), temp_c_string(source), argc, argv, *inputs, *outputs, message.data);
    if !box return "", clean_error(message.data);
    code := C.CcreateSourceFromBoxes(temp_c_string(name), box, temp_c_string(language), argc, argv, message.data);
    if !code return "", clean_error(message.data);
    return take_string(code), "";
} @UseResult

// ---- Building programs from signals and boxes -------------------------------------------------------------------------
//
// An advanced API, and the one place public signatures name raw C types. `C.CsigInt`, `C.CboxAdd` and the rest of
// libfaust-signal-c.h and libfaust-box-c.h, reached with `C :: #import "faust/c";`, build programs as data structures in
// a global compiler state, which needs a [faust_lib_context] scope.

// Opens a scope for building programs from signals and boxes, until the end of the block it's called in. The scope holds
// libfaust's global lock, so other threads' compiles wait until it ends. Keep it short. Inside it [compile_factory] and
// friends fail with an error instead of wiping the state you're building in. Factories outlive the scope; signals and
// boxes don't. Scopes don't nest: opening a second one on a thread fails an assertion.
//
// ```jai
// C :: #import "faust/c";
//
// faust_lib_context();
// out := C.CsigMul(C.CsigInput(0), C.CsigReal(0.5));
// factory, error := compile_factory_from_signals("half", .[out]);
// defer close(*factory);
// assert(error == "", error);
// ```
faust_lib_context :: (caller := #scope_caller) #expand {
    entered := begin_lib_context();
    defer,scope(caller) if entered end_lib_context();
}

// A factory whose outputs are `signals`. Call inside a [faust_lib_context] scope; outside one, this returns an error.
compile_factory_from_signals :: (name: string, signals: [] C.Signal, options: [] string = .[], backend := Faust_Backend.LLVM, target := "", opt_level := -1) -> Faust_Factory, error: string {
    scope_error := check_in_lib_context("compile_factory_from_signals");
    if scope_error return .{}, scope_error;
    if !signals.count return .{}, "faust.compile_factory_from_signals: a program needs at least one output signal";
    for signals if !it return .{}, tprint("faust.compile_factory_from_signals: signal % is null", it_index);
    precision_error := check_sample_format(options);
    if precision_error return .{}, precision_error;
    list: [] C.Signal;
    list.data = cast(*C.Signal) talloc((signals.count + 1) * size_of(C.Signal));
    list.count = signals.count + 1;
    for signals list[it_index] = it;
    list[signals.count] = null;
    message: [ERROR_BUFFER] u8;
    argc, argv := c_arguments(options);
    handle: *void;
    if #complete backend == {
        case .LLVM; handle = C.createCDSPFactoryFromSignals(temp_c_string(name), list.data, argc, argv, temp_c_string(jit_target(target)), message.data, cast(s32) opt_level);
        case .INTERPRETER; handle = C.createCInterpreterDSPFactoryFromSignals(temp_c_string(name), list.data, argc, argv, message.data);
    }
    result, error := factory_or_error(handle, backend, message.data);
    return result, error;
} @Opens

// A factory from a box. Call inside a [faust_lib_context] scope; outside one, this returns an error.
compile_factory_from_box :: (name: string, box: C.Box, options: [] string = .[], backend := Faust_Backend.LLVM, target := "", opt_level := -1) -> Faust_Factory, error: string {
    scope_error := check_in_lib_context("compile_factory_from_box");
    if scope_error return .{}, scope_error;
    if !box return .{}, "faust.compile_factory_from_box: the box is null";
    precision_error := check_sample_format(options);
    if precision_error return .{}, precision_error;
    message: [ERROR_BUFFER] u8;
    argc, argv := c_arguments(options);
    handle: *void;
    if #complete backend == {
        case .LLVM; handle = C.createCDSPFactoryFromBoxes(temp_c_string(name), box, argc, argv, temp_c_string(jit_target(target)), message.data, cast(s32) opt_level);
        case .INTERPRETER; handle = C.createCInterpreterDSPFactoryFromBoxes(temp_c_string(name), box, argc, argv, message.data);
    }
    result, error := factory_or_error(handle, backend, message.data);
    return result, error;
} @Opens

// ---- Internals --------------------------------------------------------------------------------------------------------

#scope_file

// Upstream asks for 4096 and copies with strncpy(..., 4096), which leaves off the terminator on a long message.
ERROR_BUFFER :: 4097;

// generateCSHA1 and friends: "a 64 characters buffer".
SHA_BUFFER :: 65;

#add_context faust_in_lib_context: bool;

// A shared libfaust aborts while loading (LLVM registers its command-line options twice), so `#run` can't reach it. These
// are the ways in that need no handle; everything else needs a factory or an instance from one of them.
refuse_compile_time :: (procedure: string) {
    if #compile_time {
        assert(false, "faust.%: libfaust can't run at compile time, so call this from a compiled program, not from #run", procedure);
    }
}

// The lock comes first and goes last: createLibContext replaces the global compiler state that other threads' compiles
// use. The lock is recursive, so a second scope on this thread wouldn't block, and would replace the state of the first.
begin_lib_context :: () -> entered: bool {
    refuse_compile_time("faust_lib_context");
    if context.faust_in_lib_context {
        assert(false, "faust.faust_lib_context: a scope is already open on this thread, and they don't nest");
        return false;
    }
    C.faustjai_start();
    C.faustjai_lock();
    C.createLibContext();
    context.faust_in_lib_context = true;
    return true;
}

end_lib_context :: () {
    context.faust_in_lib_context = false;
    C.destroyLibContext();
    C.faustjai_unlock();
}

check_in_lib_context :: (procedure: string) -> string {
    if !context.faust_in_lib_context return tprint("faust.%: this has to be inside a faust_lib_context scope", procedure);
    return "";
}

is_open :: (factory: Faust_Factory, procedure: string) -> bool {
    if factory.handle return true;
    assert(false, "faust.%: this Faust_Factory isn't open; get one from compile_factory", procedure);
    return false;
}

is_open :: (dsp: *Faust_Dsp, procedure: string) -> bool {
    if dsp.handle return true;
    assert(false, "faust.%: this Faust_Dsp isn't open; get one from compile_dsp", procedure);
    return false;
}

is_llvm :: (factory: Faust_Factory, procedure: string) -> bool {
    if !is_open(factory, procedure) return false;
    if factory.backend == .LLVM return true;
    assert(false, "faust.%: this needs the LLVM backend, and this factory uses the interpreter", procedure);
    return false;
}

is_valid_sample_rate :: (sample_rate: int) -> bool {
    return sample_rate > 0 && sample_rate <= S32_MAX;
}

check_no_lib_context :: () -> string {
    if context.faust_in_lib_context return "this call would replace the global compiler state of the open faust_lib_context scope";
    return "";
}

check_can_compile :: (options: [] string) -> string {
    error := check_no_lib_context();
    if error return error;
    return check_sample_format(options);
}

// These change the type of the sample buffers and of every parameter zone, and libfaust's C interface is built for
// float32. It accepts them and then reads float32 buffers as float64, giving garbage with no error.
check_sample_format :: (options: [] string) -> string {
    for string.["-double", "--double-precision-floats", "-quad", "--quad-precision-floats", "-fx", "--fixed-point"]
        for option: options if option == it return tprint("% is not supported: this binding passes float32 samples", it);
    return "";
}

// In temporary storage. Null becomes a null argv, which upstream accepts with argc 0.
c_arguments :: (options: [] string) -> argc: s32, argv: **u8 {
    if !options.count return 0, null;
    argv := cast(**u8) talloc((options.count + 1) * size_of(*u8));
    for options argv[it_index] = temp_c_string(it);
    argv[options.count] = null;
    return cast(s32) options.count, argv;
}

factory_or_error :: (handle: *void, backend: Faust_Backend, message: *u8) -> Faust_Factory, error: string {
    if handle return .{ handle, backend }, "";
    error := clean_error(message);
    if !error error = "libfaust failed without a message";
    return .{}, error;
}

// In temporary storage, as all errors are.
clean_error :: (message: *u8) -> string {
    return copy_temporary_string(trim(to_string(message)));
}

// Copies a C string libfaust allocated into `context.allocator`, and frees the original.
take_string :: (text: *u8) -> string {
    if !text return "";
    result := copy_string(to_string(text));
    C.freeCMemory(text);
    return result;
}

// As take_string, for a null-terminated array of them. One block, array and text together, so `array_free` frees it all.
take_string_list :: (list: **u8) -> [] string {
    if !list return .[];
    count := 0;
    bytes := 0;
    while list[count] {
        bytes += to_string(list[count]).count;
        count += 1;
    }
    result: [] string;
    if count {
        result.data = cast(*string) alloc(count * size_of(string) + bytes);
        result.count = count;
        text := cast(*u8) (result.data + count);
        for *result {
            source := to_string(list[it_index]);
            memcpy(text, source.data, source.count);
            it.* = .{ source.count, text };
            text += source.count;
            C.freeCMemory(list[it_index]);
        }
    }
    C.freeCMemory(list);
    return result;
}

path_ends_with :: (path: string, name: string) -> bool {
    if !name || !ends_with(path, name) return false;
    if name.count == path.count return true;
    return path[path.count - name.count - 1] == #char "/";
}

make_dsp :: (handle: *void, factory: Faust_Factory) -> Faust_Dsp {
    dsp: Faust_Dsp;
    dsp.handle = handle;
    dsp.factory = retain(factory);
    dsp.allocator = context.allocator;

    if #complete factory.backend == {
        case .LLVM;
            dsp.num_inputs = C.getNumInputsCDSPInstance(handle);
            dsp.num_outputs = C.getNumOutputsCDSPInstance(handle);
        case .INTERPRETER;
            dsp.num_inputs = C.getNumInputsCInterpreterDSPInstance(handle);
            dsp.num_outputs = C.getNumOutputsCInterpreterDSPInstance(handle);
    }

    walk: Ui_Walk;
    walk.caller_context = *context;
    glue := C.UIGlue.{
        uiInterface = *walk,
        openTabBox = ui_open_tab,
        openHorizontalBox = ui_open_horizontal,
        openVerticalBox = ui_open_vertical,
        closeBox = ui_close,
        addButton = ui_button,
        addCheckButton = ui_check_button,
        addVerticalSlider = ui_vertical_slider,
        addHorizontalSlider = ui_horizontal_slider,
        addNumEntry = ui_num_entry,
        addHorizontalBargraph = ui_horizontal_bargraph,
        addVerticalBargraph = ui_vertical_bargraph,
        addSoundfile = ui_soundfile,
        declare = ui_declare,
    };
    meta := C.MetaGlue.{ metaInterface = *walk, declare = meta_declare };
    if #complete factory.backend == {
        case .LLVM;
            C.buildUserInterfaceCDSPInstance(handle, *glue);
            C.metadataCDSPInstance(handle, *meta);
        case .INTERPRETER;
            C.buildUserInterfaceCInterpreterDSPInstance(handle, *glue);
            C.metadataCInterpreterDSPInstance(handle, *meta);
    }

    dsp.ui = walk.items;
    dsp.metadata = walk.metadata;
    dsp.owned = walk.strings;
    params: [..] *Faust_Ui_Item;
    for *dsp.ui if it.kind >= .BUTTON && it.kind <= .VERTICAL_BARGRAPH array_add(*params, it);
    dsp.params = params;
    array_free(walk.pending);
    array_free(walk.path);
    return dsp;
}

Ui_Walk :: struct {
    caller_context: *#Context;
    items: [..] Faust_Ui_Item;
    metadata: [..] Faust_Meta;
    strings: [..] string;
    path: [..] string;
    pending: [..] Faust_Meta;
}

keep :: (walk: *Ui_Walk, text: string) -> string {
    copy := copy_string(text);
    array_add(*walk.strings, copy);
    return copy;
}

// Faust gives anonymous groups this name, which is not worth showing or matching.
ANONYMOUS :: "0x00";

add_item :: (walk: *Ui_Walk, kind: Faust_Ui_Kind, label: *u8, zone: *float32, init: float32 = 0, min: float32 = 0, max: float32 = 0, step: float32 = 0) {
    text := to_string(label);
    b: String_Builder;
    for walk.path if it {
        append(*b, "/");
        append(*b, it);
    }
    if text != ANONYMOUS {
        append(*b, "/");
        append(*b, text);
    }
    path := builder_to_string(*b);
    array_add(*walk.strings, path);

    item: Faust_Ui_Item;
    item.kind = kind;
    item.depth = walk.path.count;
    item.label = keep(walk, text);
    item.path = path;
    item.init, item.min, item.max, item.step = init, min, max, step;
    item.zone = zone;
    // Upstream declares a widget's metadata just before the widget, and a group's just before the group.
    item.metadata = array_copy(walk.pending);
    walk.pending.count = 0;
    array_add(*walk.items, item);
}

open_group :: (walk: *Ui_Walk, kind: Faust_Ui_Kind, label: *u8) {
    add_item(walk, kind, label, null);
    text := walk.items[walk.items.count - 1].label;
    array_add(*walk.path, ifx text == ANONYMOUS then "" else text);
}

ui_open_tab :: (user: *void, label: *u8) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* {
        open_group(walk, .OPEN_TAB_BOX, label);
    }
}

ui_open_horizontal :: (user: *void, label: *u8) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* {
        open_group(walk, .OPEN_HORIZONTAL_BOX, label);
    }
}

ui_open_vertical :: (user: *void, label: *u8) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* {
        open_group(walk, .OPEN_VERTICAL_BOX, label);
    }
}

ui_close :: (user: *void) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* {
        item: Faust_Ui_Item;
        item.kind = .CLOSE_BOX;
        if walk.path.count walk.path.count -= 1;
        item.depth = walk.path.count;
        array_add(*walk.items, item);
    }
}

ui_button :: (user: *void, label: *u8, zone: *float32) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* {
        add_item(walk, .BUTTON, label, zone, max = 1, step = 1);
    }
}

ui_check_button :: (user: *void, label: *u8, zone: *float32) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* {
        add_item(walk, .CHECK_BUTTON, label, zone, max = 1, step = 1);
    }
}

ui_vertical_slider :: (user: *void, label: *u8, zone: *float32, init: float32, min: float32, max: float32, step: float32) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* {
        add_item(walk, .VERTICAL_SLIDER, label, zone, init, min, max, step);
    }
}

ui_horizontal_slider :: (user: *void, label: *u8, zone: *float32, init: float32, min: float32, max: float32, step: float32) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* {
        add_item(walk, .HORIZONTAL_SLIDER, label, zone, init, min, max, step);
    }
}

ui_num_entry :: (user: *void, label: *u8, zone: *float32, init: float32, min: float32, max: float32, step: float32) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* {
        add_item(walk, .NUM_ENTRY, label, zone, init, min, max, step);
    }
}

ui_horizontal_bargraph :: (user: *void, label: *u8, zone: *float32, min: float32, max: float32) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* {
        add_item(walk, .HORIZONTAL_BARGRAPH, label, zone, min = min, max = max);
    }
}

ui_vertical_bargraph :: (user: *void, label: *u8, zone: *float32, min: float32, max: float32) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* {
        add_item(walk, .VERTICAL_BARGRAPH, label, zone, min = min, max = max);
    }
}

ui_soundfile :: (user: *void, label: *u8, url: *u8, sf_zone: **C.Soundfile) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* {
        add_item(walk, .SOUNDFILE, label, null);
        walk.items[walk.items.count - 1].url = keep(walk, to_string(url));
    }
}

ui_declare :: (user: *void, zone: *float32, key: *u8, value: *u8) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* {
        array_add(*walk.pending, .{ keep(walk, to_string(key)), keep(walk, to_string(value)) });
    }
}

meta_declare :: (user: *void, key: *u8, value: *u8) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* {
        array_add(*walk.metadata, .{ keep(walk, to_string(key)), keep(walk, to_string(value)) });
    }
}
