// Faust: compile Faust DSP programs from Jai at run time and process audio with them.
//
//     #import "faust";
//
//     dsp, error := compile_dsp(#string END
//         import("stdfaust.lib");
//         freq = hslider("freq[unit:Hz]", 440, 20, 8000, 1);
//         process = os.osc(freq);
//     END);
//     if error { log_error("%", error); return; }
//     defer destroy(*dsp);
//
//     set_param(*dsp, "freq", 880);
//     left: [512] float32;
//     compute(*dsp, .[], .[left]);
//
// Faust's standard libraries are compiled into the archive, so `import("stdfaust.lib")` works with no install. Procedures
// that can fail return an error string last, empty on success. Strings a query returns are in temporary storage unless
// noted. The whole C API stays available as `C`. See README.md for threading rules.

#import "Basic";
#import "String";

C :: #import,file "c.jai";

FAUST_VERSION :: C.FAUSTVERSION;

// Which of libfaust's two compilers to use. Both take the same language and give the same results; the interpreter
// needs no executable memory (some platforms forbid JITs) and starts faster, the JIT runs far faster.
Faust_Backend :: enum u8 {
    LLVM;
    INTERPRETER;
}

// A compiled program, from which any number of instances are made. Compiling the same source with the same options
// again gives the same factory, with one more reference. `destroy` releases one reference.
Faust_Factory :: struct {
    handle: *void;
    backend: Faust_Backend;
}

// One running instance, with its own delay lines and parameter values.
Faust_Dsp :: struct {
    handle: *void;
    factory: Faust_Factory;     // this instance holds a reference of its own
    num_inputs: int;
    num_outputs: int;
    sample_rate: int;

    ui: [] Faust_Ui_Item;       // every widget and group, in declaration order
    params: [] *Faust_Ui_Item;  // the items of `ui` that have a value, which is all but groups and soundfiles
    metadata: [] Faust_Meta;    // the program's `declare` statements

    allocator: Allocator;
    owned: [] string;           // what `ui` and `metadata` point into
}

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

Faust_Meta :: struct {
    key: string;
    value: string;
}

// A group, a control or a meter. Strings live as long as the Faust_Dsp.
Faust_Ui_Item :: struct {
    kind: Faust_Ui_Kind;
    depth: int;                 // how many groups enclose this
    label: string;
    path: string;               // "/group/subgroup/label"
    init: float32;              // zero for buttons and bargraphs
    min: float32;
    max: float32;
    step: float32;
    zone: *float32;             // the live value. Null for groups and soundfiles.
    metadata: [] Faust_Meta;    // from `[unit:Hz]` in the label
    url: string;                // soundfiles only
}

// A value DSP code reads: everything but meters. Meters are written by `compute`.
is_input_control :: (item: Faust_Ui_Item) -> bool {
    return item.kind >= .BUTTON && item.kind <= .NUM_ENTRY;
}

is_group :: (item: Faust_Ui_Item) -> bool {
    return item.kind <= .OPEN_VERTICAL_BOX;
}

// ---- Compiling ------------------------------------------------------------------------------------------------------

// Compiles Faust source into a running instance in one call. `options` are the arguments of the `faust` command, such
// as "-I", "folder" or "-vec". Returns a Faust_Dsp with a null handle and the compiler's message on failure.
// `opt_level` -1 is LLVM's highest; `target` "" is this machine.
compile_dsp :: (source: string, sample_rate := 48000, options: [] string = .[], name := "faust", backend := Faust_Backend.LLVM, target := "", opt_level := -1) -> Faust_Dsp, error: string {
    factory, error := compile_factory(source, options, name, backend, target, opt_level);
    if error return .{}, error;
    defer destroy(*factory); // the instance took its own reference
    dsp, instance_error := create_dsp(factory, sample_rate);
    return dsp, instance_error;
}

compile_factory :: (source: string, options: [] string = .[], name := "faust", backend := Faust_Backend.LLVM, target := "", opt_level := -1) -> Faust_Factory, error: string {
    if !trim(source) return .{}, "empty Faust program";
    error := check_can_compile(options);
    if error return .{}, error;
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    argc, argv := c_arguments(options);
    handle: *void;
    if #complete backend == {
        case .LLVM;
            handle = C.createCDSPFactoryFromString(temp_c_string(name), temp_c_string(source), argc, argv, temp_c_string(target), message.data, cast(s32) opt_level);
        case .INTERPRETER;
            handle = C.createCInterpreterDSPFactoryFromString(temp_c_string(name), temp_c_string(source), argc, argv, message.data);
    }
    return factory_or_error(handle, backend, message.data);
}

// As compile_factory, from a .dsp file. The file's folder is searched for what it imports.
compile_factory_from_file :: (path: string, options: [] string = .[], backend := Faust_Backend.LLVM, target := "", opt_level := -1) -> Faust_Factory, error: string {
    error := check_can_compile(options);
    if error return .{}, error;
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    argc, argv := c_arguments(options);
    handle: *void;
    if #complete backend == {
        case .LLVM;
            handle = C.createCDSPFactoryFromFile(temp_c_string(path), argc, argv, temp_c_string(target), message.data, cast(s32) opt_level);
        case .INTERPRETER;
            handle = C.createCInterpreterDSPFactoryFromFile(temp_c_string(path), argc, argv, message.data);
    }
    return factory_or_error(handle, backend, message.data);
}

// Releases this reference and zeroes the struct. Instances hold references of their own, so the order of `destroy`
// calls does not matter.
destroy :: (factory: *Faust_Factory) {
    if !factory.handle return;
    C.faustjai_start();
    if #complete factory.backend == {
        case .LLVM;        C.deleteCDSPFactory(factory.handle);
        case .INTERPRETER; C.deleteCInterpreterDSPFactory(factory.handle);
    }
    factory.* = .{};
}

// Another reference to the same factory, to be destroyed separately.
retain :: (factory: Faust_Factory) -> Faust_Factory {
    if !factory.handle return .{};
    found, ok := factory_from_sha_key(sha_key(factory), factory.backend);
    assert(ok, "faust: a live factory is missing from upstream's table");
    return found;
}

// Finds a factory by its sha_key in the table of those alive in this process, with one more reference.
factory_from_sha_key :: (key: string, backend := Faust_Backend.LLVM) -> Faust_Factory, found: bool {
    C.faustjai_start();
    handle: *void;
    if #complete backend == {
        case .LLVM;        handle = C.getCDSPFactoryFromSHAKey(temp_c_string(key));
        case .INTERPRETER; handle = C.getCInterpreterDSPFactoryFromSHAKey(temp_c_string(key));
    }
    if !handle return .{}, false;
    return .{handle, backend}, true;
}

// The sha_key of every factory alive in this process.
all_factory_keys :: (backend := Faust_Backend.LLVM) -> [] string {
    C.faustjai_start();
    if #complete backend == {
        case .LLVM;        return take_string_list(C.getAllCDSPFactories());
        case .INTERPRETER; return take_string_list(C.getAllCInterpreterDSPFactories());
    }
}

// ---- Factory queries ------------------------------------------------------------------------------------------------

// A key for this program and these options, the same across runs.
sha_key :: (factory: Faust_Factory) -> string {
    if factory.backend == .INTERPRETER return take_string(C.faustjai_interpreter_sha_key(factory.handle));
    return take_string(C.getCSHAKey(factory.handle));
}

factory_name :: (factory: Faust_Factory) -> string {
    if factory.backend == .INTERPRETER return take_string(C.faustjai_interpreter_name(factory.handle));
    return take_string(C.getCName(factory.handle));
}

// The program's UI and metadata as Faust's JSON description.
factory_json :: (factory: Faust_Factory) -> string {
    if #complete factory.backend == {
        case .LLVM;        return take_string(C.getCDSPFactoryJSON(factory.handle));
        case .INTERPRETER; return take_string(C.getCInterpreterDSPFactoryJSON(factory.handle));
    }
}

// The .lib files the program used.
factory_libraries :: (factory: Faust_Factory) -> [] string {
    if #complete factory.backend == {
        case .LLVM;        return take_string_list(C.getCDSPFactoryLibraryList(factory.handle));
        case .INTERPRETER; return take_string_list(C.getCInterpreterDSPFactoryLibraryList(factory.handle));
    }
}

// The compiler's warnings. LLVM only; empty for the interpreter, whose C API has no such call.
factory_warnings :: (factory: Faust_Factory) -> [] string {
    if factory.backend != .LLVM return .[];
    return take_string_list(C.getCWarningMessages(factory.handle));
}

// The options the program was compiled with, normalized. LLVM only.
factory_compile_options :: (factory: Faust_Factory) -> string {
    if factory.backend != .LLVM return "";
    return take_string(C.getCDSPFactoryCompileOptions(factory.handle));
}

// The LLVM target ("triple:cpu") the factory was compiled for. LLVM only.
factory_target :: (factory: Faust_Factory) -> string {
    if factory.backend != .LLVM return "";
    return take_string(C.getCTarget(factory.handle));
}

// The expanded program: libraries inlined, one definition per line. LLVM only.
factory_dsp_code :: (factory: Faust_Factory) -> string {
    if factory.backend != .LLVM return "";
    return take_string(C.getCDSPCode(factory.handle));
}

// ---- Saving and loading factories -----------------------------------------------------------------------------------
//
// Compiling a large program can take seconds; loading a saved one takes milliseconds. Bitcode and IR are portable
// across CPUs of the same family, machine code only between identical targets. The interpreter has bitcode only.

// Bitcode as text (LLVM: base64), safe to store anywhere.
write_bitcode :: (factory: Faust_Factory) -> string {
    C.faustjai_start();
    if #complete factory.backend == {
        case .LLVM;        return take_string(C.writeCDSPFactoryToBitcode(factory.handle));
        case .INTERPRETER; return take_string(C.writeCInterpreterDSPFactoryToBitcode(factory.handle));
    }
}

read_bitcode :: (data: string, backend := Faust_Backend.LLVM, target := "", opt_level := -1) -> Faust_Factory, error: string {
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    handle: *void;
    if #complete backend == {
        case .LLVM;        handle = C.readCDSPFactoryFromBitcode(temp_c_string(data), temp_c_string(target), message.data, cast(s32) opt_level);
        case .INTERPRETER; handle = C.readCInterpreterDSPFactoryFromBitcode(temp_c_string(data), message.data);
    }
    return factory_or_error(handle, backend, message.data);
}

save_bitcode :: (factory: Faust_Factory, path: string) -> bool {
    C.faustjai_start();
    if #complete factory.backend == {
        case .LLVM;        return C.writeCDSPFactoryToBitcodeFile(factory.handle, temp_c_string(path));
        case .INTERPRETER; return C.writeCInterpreterDSPFactoryToBitcodeFile(factory.handle, temp_c_string(path));
    }
}

load_bitcode :: (path: string, backend := Faust_Backend.LLVM, target := "", opt_level := -1) -> Faust_Factory, error: string {
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    handle: *void;
    if #complete backend == {
        case .LLVM;        handle = C.readCDSPFactoryFromBitcodeFile(temp_c_string(path), temp_c_string(target), message.data, cast(s32) opt_level);
        case .INTERPRETER; handle = C.readCInterpreterDSPFactoryFromBitcodeFile(temp_c_string(path), message.data);
    }
    return factory_or_error(handle, backend, message.data);
}

// LLVM IR as text. LLVM only.
write_ir :: (factory: Faust_Factory) -> string {
    C.faustjai_start();
    assert(factory.backend == .LLVM);
    return take_string(C.writeCDSPFactoryToIR(factory.handle));
}

read_ir :: (ir: string, target := "", opt_level := -1) -> Faust_Factory, error: string {
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    handle := C.readCDSPFactoryFromIR(temp_c_string(ir), temp_c_string(target), message.data, cast(s32) opt_level);
    return factory_or_error(handle, .LLVM, message.data);
}

save_ir :: (factory: Faust_Factory, path: string) -> bool {
    C.faustjai_start();
    assert(factory.backend == .LLVM);
    return C.writeCDSPFactoryToIRFile(factory.handle, temp_c_string(path));
}

load_ir :: (path: string, target := "", opt_level := -1) -> Faust_Factory, error: string {
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    handle := C.readCDSPFactoryFromIRFile(temp_c_string(path), temp_c_string(target), message.data, cast(s32) opt_level);
    return factory_or_error(handle, .LLVM, message.data);
}

// Machine code as text (base64) for `target`, "" for this machine. Loads without running LLVM's optimizer. LLVM only.
write_machine_code :: (factory: Faust_Factory, target := "") -> string {
    C.faustjai_start();
    assert(factory.backend == .LLVM);
    return take_string(C.writeCDSPFactoryToMachine(factory.handle, temp_c_string(target)));
}

read_machine_code :: (data: string, target := "") -> Faust_Factory, error: string {
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    handle := C.readCDSPFactoryFromMachine(temp_c_string(data), temp_c_string(target), message.data);
    return factory_or_error(handle, .LLVM, message.data);
}

save_machine_code :: (factory: Faust_Factory, path: string, target := "") -> bool {
    C.faustjai_start();
    assert(factory.backend == .LLVM);
    return C.writeCDSPFactoryToMachineFile(factory.handle, temp_c_string(path), temp_c_string(target));
}

load_machine_code :: (path: string, target := "") -> Faust_Factory, error: string {
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    handle := C.readCDSPFactoryFromMachineFile(temp_c_string(path), temp_c_string(target), message.data);
    return factory_or_error(handle, .LLVM, message.data);
}

// ---- Instances ------------------------------------------------------------------------------------------------------

// A new instance of `factory`, initialized for `sample_rate`. It keeps the factory alive until destroyed.
create_dsp :: (factory: Faust_Factory, sample_rate := 48000) -> Faust_Dsp, error: string {
    if !factory.handle return .{}, "null factory";
    C.faustjai_start();
    handle: *void;
    if #complete factory.backend == {
        case .LLVM;        handle = C.createCDSPInstance(factory.handle);
        case .INTERPRETER; handle = C.createCInterpreterDSPInstance(factory.handle);
    }
    if !handle return .{}, "cannot create an instance";
    dsp := make_dsp(handle, factory);
    init(*dsp, sample_rate);
    return dsp, "";
}

// A new instance of the same program, with its own state, in the state of a freshly initialized one with the same
// sample rate and parameter defaults.
clone :: (dsp: *Faust_Dsp) -> Faust_Dsp, error: string {
    return create_dsp(dsp.factory, dsp.sample_rate);
}

// Frees the instance and its reference to the factory, and zeroes the struct. Null is ignored, so `defer destroy(*dsp)`
// straight after `compile_dsp` is fine whether or not it failed.
destroy :: (dsp: *Faust_Dsp) {
    if !dsp.handle return;
    C.faustjai_start();
    if #complete dsp.factory.backend == {
        case .LLVM;        C.deleteCDSPInstance(dsp.handle);
        case .INTERPRETER; C.deleteCInterpreterDSPInstance(dsp.handle);
    }
    destroy(*dsp.factory);
    push_allocator(dsp.allocator);
    for * item: dsp.ui array_free(item.metadata);
    array_free(dsp.ui);
    array_free(dsp.params);
    array_free(dsp.metadata);
    for dsp.owned free(it);
    array_free(dsp.owned);
    dsp.* = .{};
}

// Everything: constants for the sample rate, static tables, parameters to their defaults, and silence in the state.
init :: (dsp: *Faust_Dsp, sample_rate: int) {
    if #complete dsp.factory.backend == {
        case .LLVM;        C.initCDSPInstance(dsp.handle, cast(s32) sample_rate);
        case .INTERPRETER; C.initCInterpreterDSPInstance(dsp.handle, cast(s32) sample_rate);
    }
    dsp.sample_rate = sample_rate;
}

// Clears delay lines and other state, keeping parameters. For the next note or the next file.
clear_state :: (dsp: *Faust_Dsp) {
    if #complete dsp.factory.backend == {
        case .LLVM;        C.instanceClearCDSPInstance(dsp.handle);
        case .INTERPRETER; C.instanceClearCInterpreterDSPInstance(dsp.handle);
    }
}

// Sets every parameter back to its default. State is kept.
reset_params :: (dsp: *Faust_Dsp) {
    if #complete dsp.factory.backend == {
        case .LLVM;        C.instanceResetUserInterfaceCDSPInstance(dsp.handle);
        case .INTERPRETER; C.instanceResetUserInterfaceCInterpreterDSPInstance(dsp.handle);
    }
}

// ---- Audio ----------------------------------------------------------------------------------------------------------

// Runs the program over one block. Every channel must have the same length, and there must be exactly dsp.num_inputs
// and dsp.num_outputs of them; otherwise this returns false and touches nothing. Input and output may not overlap unless
// the program has been checked to allow it. Does not allocate or lock for up to MAX_STACK_CHANNELS channels, so it can
// run on an audio thread.
compute :: (dsp: *Faust_Dsp, inputs: [] [] float32, outputs: [] [] float32) -> bool {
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
    if frames <= 0 return frames == 0 || (inputs.count == 0 && outputs.count == 0);

    in_stack: [MAX_STACK_CHANNELS] *float32 = ---;
    out_stack: [MAX_STACK_CHANNELS] *float32 = ---;
    in_pointers := in_stack.data;
    out_pointers := out_stack.data;
    if inputs.count > MAX_STACK_CHANNELS in_pointers = cast(**float32) talloc(inputs.count * size_of(*float32));
    if outputs.count > MAX_STACK_CHANNELS out_pointers = cast(**float32) talloc(outputs.count * size_of(*float32));
    for inputs in_pointers[it_index] = it.data;
    for outputs out_pointers[it_index] = it.data;
    compute(dsp, frames, in_pointers, out_pointers);
    return true;
}

// As above, with no checks: arrays of num_inputs and num_outputs pointers to `frames` samples each.
compute :: (dsp: *Faust_Dsp, frames: int, inputs: **float32, outputs: **float32) {
    if #complete dsp.factory.backend == {
        case .LLVM;        C.computeCDSPInstance(dsp.handle, cast(s32) frames, inputs, outputs);
        case .INTERPRETER; C.computeCInterpreterDSPInstance(dsp.handle, cast(s32) frames, inputs, outputs);
    }
}

MAX_STACK_CHANNELS :: 64;

// Runs a program for `frames` samples and returns its outputs, allocated with the context's allocator as one block, so
// free them with free_channels. Inputs, if the program has any, read silence.
render :: (dsp: *Faust_Dsp, frames: int) -> [] [] float32 {
    outputs := alloc_channels(dsp.num_outputs, frames);
    inputs := alloc_channels(dsp.num_inputs, frames);
    defer free_channels(inputs);
    compute(dsp, inputs, outputs);
    return outputs;
}

// `channels` buffers of `frames` zeroed samples each, in one allocation.
alloc_channels :: (channels: int, frames: int) -> [] [] float32 {
    result: [] [] float32;
    if channels <= 0 return result;
    bytes := channels * size_of([] float32) + channels * frames * size_of(float32);
    memory := alloc(bytes);
    memset(memory, 0, bytes);
    result.data = cast(*[] float32) memory;
    result.count = channels;
    samples := cast(*float32) (result.data + channels);
    for * result {
        it.data = samples + it_index * frames;
        it.count = frames;
    }
    return result;
}

free_channels :: (channels: [] [] float32) {
    if channels.data free(channels.data);
}

// ---- Parameters -----------------------------------------------------------------------------------------------------

// Finds a parameter by label ("freq"), by full path ("/synth/osc/freq"), or by the end of its path ("osc/freq").
// Returns null if nothing matches, or if more than one does: two oscillators may each have a "freq", and silently
// choosing one of them would be worse.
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
}

// Sets a control by name. False if there is no such control, the name is ambiguous, or it names a meter. Values outside
// the declared range are clamped, as a slider would clamp them, unless `clamp` is false. The linear search is meant for
// control-rate use; keep the result of find_param if you do this per block.
set_param :: (dsp: *Faust_Dsp, name: string, value: float32, clamp := true) -> bool {
    param := find_param(dsp, name);
    if !param || !is_input_control(param.*) return false;
    set_param(param, value, clamp);
    return true;
}

set_param :: (param: *Faust_Ui_Item, value: float32, clamp := true) {
    v := value;
    if clamp && param.kind != .BUTTON && param.kind != .CHECK_BUTTON {
        if v < param.min v = param.min;
        if v > param.max v = param.max;
    }
    param.zone.* = v;
}

// Reads a control, or the value a meter was given by the last `compute`.
get_param :: (dsp: *Faust_Dsp, name: string) -> value: float32, found: bool {
    param := find_param(dsp, name);
    if !param return 0, false;
    return param.zone.*, true;
}

get_param :: (param: *Faust_Ui_Item) -> float32 {
    return param.zone.*;
}

// The value of a metadata key, "" if absent, as in meta_value(param.metadata, "unit").
meta_value :: (metadata: [] Faust_Meta, key: string) -> string {
    for metadata if it.key == key return it.value;
    return "";
}

// ---- Tools ----------------------------------------------------------------------------------------------------------

// Libfaust's version, as text.
version :: () -> string {
    return to_string(C.getCLibFaustVersion());
}

// This machine's LLVM target, "triple:cpu".
machine_target :: () -> string {
    return take_string(C.getCDSPMachineTarget());
}

// The .lib files compiled into the archive, as `import` names them. Valid for the life of the program.
embedded_libraries :: () -> [] string {
    count := cast(int) C.faustjai_embedded_library_count();
    names := cast(*string) talloc(count * size_of(string));
    names_view: [] string; names_view.data = names; names_view.count = count;
    for * names_view it.* = to_string(C.faustjai_embedded_library_name(cast(s32) it_index));
    return names_view;
}

// The text of an embedded .lib file, "" if there is no such file.
embedded_library :: (name: string) -> string {
    data := C.faustjai_embedded_library(temp_c_string(name));
    if !data return "";
    return to_string(data);
}

// The program as one self-contained text, with imported libraries inlined, and the key of that text.
expand_source :: (source: string, options: [] string = .[], name := "faust") -> expanded: string, key: string, error: string {
    error := check_no_lib_context();
    if error return "", "", error;
    C.faustjai_start();
    message: [ERROR_BUFFER] u8;
    key: [SHA_BUFFER] u8;
    argc, argv := c_arguments(options);
    result := C.expandCDSPFromString(temp_c_string(name), temp_c_string(source), argc, argv, key.data, message.data);
    if !result || message[0] return "", "", clean_error(message.data);
    return take_string(result), copy_temporary_string(to_string(key.data)), "";
}

// SHA-1 of a text as lower-case hex, the way libfaust computes keys.
sha1 :: (text: string) -> string {
    key: [SHA_BUFFER] u8;
    C.generateCSHA1(temp_c_string(text), key.data);
    return copy_temporary_string(to_string(key.data));
}

// Translates a program to source code in another language: "c", "cpp" or "interp" in this archive.
translate :: (source: string, language: string, options: [] string = .[], name := "faust") -> code: string, error: string {
    error := check_no_lib_context();
    if error return "", error;
    begin_lib_context();
    defer end_lib_context();
    message: [ERROR_BUFFER] u8;
    argc, argv := c_arguments(options);
    inputs, outputs: s32;
    box := C.CDSPToBoxes(temp_c_string(name), temp_c_string(source), argc, argv, *inputs, *outputs, message.data);
    if !box return "", clean_error(message.data);
    code := C.CcreateSourceFromBoxes(temp_c_string(name), box, temp_c_string(language), argc, argv, message.data);
    if !code return "", clean_error(message.data);
    return take_string(code), "";
}

// ---- Building programs from signals and boxes -------------------------------------------------------------------------
//
// C.CsigInt, C.CboxAdd and the rest of libfaust-signal-c.h and libfaust-box-c.h build programs as data structures in a
// global compiler state, which needs a scope:
//
//     begin_lib_context();
//     defer end_lib_context();
//     out := C.CsigMul(C.CsigInput(0), C.CsigReal(0.5));
//     factory, error := compile_factory_from_signals("half", .[out]);
//
// The scope holds libfaust's global lock, so other threads' compiles wait until it ends. Keep it short. Inside a scope
// compile_factory() and friends fail with an error instead of wiping the state you are building in. Factories outlive
// the scope; signals and boxes do not.

begin_lib_context :: () {
    C.faustjai_start();
    C.faustjai_lock();
    C.createLibContext();
    context.faust_in_lib_context = true;
}

end_lib_context :: () {
    context.faust_in_lib_context = false;
    C.destroyLibContext();
    C.faustjai_unlock();
}

// `signals` are the program's outputs. Call inside a begin_lib_context scope.
compile_factory_from_signals :: (name: string, signals: [] C.Signal, options: [] string = .[], backend := Faust_Backend.LLVM, target := "", opt_level := -1) -> Faust_Factory, error: string {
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
        case .LLVM;        handle = C.createCDSPFactoryFromSignals(temp_c_string(name), list.data, argc, argv, temp_c_string(target), message.data, cast(s32) opt_level);
        case .INTERPRETER; handle = C.createCInterpreterDSPFactoryFromSignals(temp_c_string(name), list.data, argc, argv, message.data);
    }
    return factory_or_error(handle, backend, message.data);
}

// Call inside a begin_lib_context scope.
compile_factory_from_box :: (name: string, box: C.Box, options: [] string = .[], backend := Faust_Backend.LLVM, target := "", opt_level := -1) -> Faust_Factory, error: string {
    precision_error := check_sample_format(options);
    if precision_error return .{}, precision_error;
    message: [ERROR_BUFFER] u8;
    argc, argv := c_arguments(options);
    handle: *void;
    if #complete backend == {
        case .LLVM;        handle = C.createCDSPFactoryFromBoxes(temp_c_string(name), box, argc, argv, temp_c_string(target), message.data, cast(s32) opt_level);
        case .INTERPRETER; handle = C.createCInterpreterDSPFactoryFromBoxes(temp_c_string(name), box, argc, argv, message.data);
    }
    return factory_or_error(handle, backend, message.data);
}

// ---- Internals --------------------------------------------------------------------------------------------------------

#scope_file

// Upstream asks for 4096 and copies with strncpy(..., 4096), which leaves off the terminator on a long message.
ERROR_BUFFER :: 4097;
// generateCSHA1 and friends: "a 64 characters buffer".
SHA_BUFFER :: 65;

#add_context faust_in_lib_context: bool;

check_no_lib_context :: () -> string {
    if context.faust_in_lib_context return "this call would replace the global compiler state of the open begin_lib_context scope";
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
    if handle return .{handle, backend}, "";
    error := clean_error(message);
    if !error error = "libfaust failed without a message";
    return .{}, error;
}

clean_error :: (message: *u8) -> string {
    return copy_temporary_string(trim(to_string(message)));
}

// Copies a C string libfaust allocated into temporary storage, and frees the original.
take_string :: (text: *u8) -> string {
    if !text return "";
    result := copy_temporary_string(to_string(text));
    C.freeCMemory(text);
    return result;
}

// As take_string, for a null-terminated array of them.
take_string_list :: (list: **u8) -> [] string {
    if !list return .[];
    count := 0;
    while list[count] count += 1;
    result: [] string;
    result.data = cast(*string) talloc(count * size_of(string));
    result.count = count;
    for * result it.* = take_string(list[it_index]);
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
    for * dsp.ui if it.kind >= .BUTTON && it.kind <= .VERTICAL_BARGRAPH array_add(*params, it);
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
    for walk.path if it { append(*b, "/"); append(*b, it); }
    if text != ANONYMOUS { append(*b, "/"); append(*b, text); }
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
    push_context walk.caller_context.* { open_group(walk, .OPEN_TAB_BOX, label); }
}

ui_open_horizontal :: (user: *void, label: *u8) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* { open_group(walk, .OPEN_HORIZONTAL_BOX, label); }
}

ui_open_vertical :: (user: *void, label: *u8) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* { open_group(walk, .OPEN_VERTICAL_BOX, label); }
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
    push_context walk.caller_context.* { add_item(walk, .BUTTON, label, zone, max = 1, step = 1); }
}

ui_check_button :: (user: *void, label: *u8, zone: *float32) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* { add_item(walk, .CHECK_BUTTON, label, zone, max = 1, step = 1); }
}

ui_vertical_slider :: (user: *void, label: *u8, zone: *float32, init: float32, min: float32, max: float32, step: float32) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* { add_item(walk, .VERTICAL_SLIDER, label, zone, init, min, max, step); }
}

ui_horizontal_slider :: (user: *void, label: *u8, zone: *float32, init: float32, min: float32, max: float32, step: float32) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* { add_item(walk, .HORIZONTAL_SLIDER, label, zone, init, min, max, step); }
}

ui_num_entry :: (user: *void, label: *u8, zone: *float32, init: float32, min: float32, max: float32, step: float32) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* { add_item(walk, .NUM_ENTRY, label, zone, init, min, max, step); }
}

ui_horizontal_bargraph :: (user: *void, label: *u8, zone: *float32, min: float32, max: float32) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* { add_item(walk, .HORIZONTAL_BARGRAPH, label, zone, min = min, max = max); }
}

ui_vertical_bargraph :: (user: *void, label: *u8, zone: *float32, min: float32, max: float32) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* { add_item(walk, .VERTICAL_BARGRAPH, label, zone, min = min, max = max); }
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
        array_add(*walk.pending, .{keep(walk, to_string(key)), keep(walk, to_string(value))});
    }
}

meta_declare :: (user: *void, key: *u8, value: *u8) #c_call {
    walk := cast(*Ui_Walk) user;
    push_context walk.caller_context.* {
        array_add(*walk.metadata, .{keep(walk, to_string(key)), keep(walk, to_string(value))});
    }
}
