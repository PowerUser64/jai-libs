// ONNX Runtime: runs machine-learning models saved as ONNX, on the CPU. Open a model as an [Ort_Session], make input
// tensors from Jai slices with [make_tensor], [run] it, and read the outputs with [tensor_data].
//
// ```jai,no_run
// session, error := open_session("model.onnx");
// defer close(*session);
// assert(!error.kind, error_text(error));
//
// x := float32.[1, 2, 3, 4];
// input:, error = make_tensor(x, shape = .[1, 4]);
// defer close(*input);
//
// outputs:, error = run(session, .[.{ "x", input }]);
// defer close(*outputs);
// assert(!error.kind, error_text(error));
// y:, error = tensor_data(outputs[0], float32);
// print("% %\n", outputs[0].shape, y);
// ```
//
// Memory: ONNX Runtime allocates sessions, its tensors and run outputs with its own allocators (C++ `new` and its CPU
// arena), not `context.allocator`, and this module doesn't hook them; what this module hands you (names, shapes, arrays
// of outputs, string copies) comes from `context.allocator`, as each procedure says.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "onnxruntime/c";`, which is the module this
// one uses, so `session.handle` and `tensor.value` pass straight to it; [onnxruntime_api] gives its function table.

#import "Basic";

#scope_module
#load "raw.jai";
#if OS == .WINDOWS Utf8 :: #import "Windows_Utf8";
#scope_export

// ---- Errors -------------------------------------------------------------------------------------------------------

// What went wrong, as ONNX Runtime's own error code (`OrtErrorCode`), in the same order. Checks this module makes before
// calling ONNX Runtime use the kind ONNX Runtime would: `.INVALID_ARGUMENT` for a bad argument or a closed value, and
// `.NOT_IMPLEMENTED` for an execution provider this build lacks.
Ort_Error_Kind :: enum u8 {
    NONE;
    FAIL;
    INVALID_ARGUMENT; // A wrong input name, shape or element type, or a bad option.
    NO_SUCH_FILE; // The model file isn't there.
    NO_MODEL;
    ENGINE_ERROR;
    RUNTIME_EXCEPTION; // Something failed while running, such as a shape mismatch deep inside the graph.
    INVALID_PROTOBUF; // The model's bytes aren't a valid ONNX file.
    MODEL_LOADED;
    NOT_IMPLEMENTED; // An operator, type or execution provider that this build doesn't have.
    INVALID_GRAPH; // The model parsed but doesn't make a valid graph.
    EP_FAIL; // An execution provider failed.
    MODEL_LOAD_CANCELED;
    MODEL_REQUIRES_COMPILATION;
    NOT_FOUND;
    DEVICE_RESET;
}

// An error from ONNX Runtime or from this module. Never needs freeing.
Ort_Error :: struct {
    kind: Ort_Error_Kind;
    code: s32; // ONNX Runtime's own number, which `kind` names.
    message: string; // In temporary storage. Empty when `kind` is `.NONE`.
}

// One line, in temporary storage: "no error", or the kind and message, such as "INVALID_ARGUMENT: Invalid input name: z".
//
// ```jai
// assert(error_text(.{}) == "no error");
// assert(error_text(.{ kind = .NO_SUCH_FILE, code = 3, message = "x.onnx" }) == "NO_SUCH_FILE: x.onnx");
// ```
error_text :: (error: Ort_Error) -> string {
    if error.kind == .NONE return "no error";
    return tprint("%: %", error.kind, error.message);
} @UseResult

// ---- The library --------------------------------------------------------------------------------------------------

// ONNX Runtime's version, such as "1.28.2". Static.
//
// ```jai
// assert(onnxruntime_version() == "1.28.2");
// ```
onnxruntime_version :: () -> string {
    return to_string(C.OrtJaiGetApiBase().GetVersionString());
} @UseResult

// How much ONNX Runtime logs. `.WARNING` is the default.
Ort_Log_Level :: enum u32 {
    VERBOSE :: 0;
    INFO :: 1;
    WARNING :: 2;
    ERROR :: 3;
    FATAL :: 4;
}

// Sets how much ONNX Runtime logs from now on, process-wide. Fails only if ONNX Runtime can't start.
//
// ```jai
// assert(set_onnxruntime_log_level(.ERROR).kind == .NONE);
// assert(set_onnxruntime_log_level(.WARNING).kind == .NONE);
// ```
set_onnxruntime_log_level :: (level: Ort_Log_Level) -> Ort_Error {
    log_level = level;
    error := ensure_started();
    if error.kind return error;
    return check(api.UpdateEnvWithCustomLogLevel(environment, cast(C.OrtLoggingLevel) level));
}

// Sends ONNX Runtime's log to `context.logger`, from now on and process-wide, instead of to stderr, where it goes by
// default. Errors arrive as `.ERROR`, warnings as `.WARNING`, information as `.VERBOSE_ONLY` and verbose messages as
// `.VERY_VERBOSE_ONLY`, each starting "onnxruntime: ". Messages may come from ONNX Runtime's own threads.
use_onnxruntime_context_logger :: () {
    log_target = context.logger;
    log_target_data = context.logger_data;
    atomic_store(*log_routed, true);
}

// Which execution provider a [Ort_Provider] asks for. This build has `.CPU` only: see [available_providers]. The others
// are here so that code naming them keeps compiling as builds with them are added; asking for one this build lacks
// fails with `.NOT_IMPLEMENTED`.
Ort_Provider_Kind :: enum u8 {
    CPU;
    XNNPACK;
    CUDA;
    TENSORRT;
    ROCM;
    MIGRAPHX;
    DIRECTML;
    COREML;
    VITIS_AI; // AMD Ryzen AI
    QNN; // Qualcomm
    OPENVINO;
    WEBGPU;
}

// ONNX Runtime's name for a provider, such as "XnnpackExecutionProvider". Static.
//
// ```jai
// assert(provider_name(.CPU) == "CPUExecutionProvider");
// ```
provider_name :: (kind: Ort_Provider_Kind) -> string {
    return PROVIDER_NAMES[kind];
} @UseResult

// The execution providers this build of ONNX Runtime has, from `context.allocator`, best first. Free it with `array_free`.
//
// ```jai
// providers, error := available_providers();
// defer array_free(providers);
// assert(error.kind == .NONE);
// assert(array_find(providers, .CPU));
// ```
available_providers :: () -> [] Ort_Provider_Kind, Ort_Error {
    names, error := provider_names_from_ort();
    if error.kind return .[], error;
    result: [..] Ort_Provider_Kind;
    for name: names for PROVIDER_NAMES if it == name array_add(*result, cast(Ort_Provider_Kind) it_index);
    return result, .{};
} @UseResult

// Options for the default CPU provider, which ONNX Runtime always has and always uses last, for whatever the providers
// before it don't take.
Ort_Cpu_Options :: struct {
    use_arena := true; // Keep freed memory in ONNX Runtime's arena for reuse, rather than returning it.
}

// Options for XNNPACK, which speeds up some float operators on ARM and x86. Not in this build.
Ort_Xnnpack_Options :: struct {
    threads := 0; // Threads in XNNPACK's own pool. 0 lets it choose.
}

// One option passed to a provider as text, as ONNX Runtime's documentation for that provider names it.
Ort_Option :: struct {
    key: string;
    value: string;
}

// One execution provider to use, with its options. Make one with [cpu_provider] or [xnnpack_provider], or fill one in
// yourself. Only the options for `kind` are read; `extra` goes to ONNX Runtime as it is.
//
// ```jai
// options := Ort_Session_Options.{ providers = .[cpu_provider(use_arena = false)] };
// assert(options.providers[0].kind == .CPU && !options.providers[0].cpu.use_arena);
// ```
Ort_Provider :: struct {
    kind: Ort_Provider_Kind;
    cpu: Ort_Cpu_Options;
    xnnpack: Ort_Xnnpack_Options;
    extra: [] Ort_Option;
}

// The CPU provider. Listing it changes only its options: ONNX Runtime always adds it last.
cpu_provider :: (use_arena := true) -> Ort_Provider {
    return .{ kind = .CPU, cpu = .{ use_arena = use_arena } };
} @UseResult

// The XNNPACK provider. Opening a session with it fails with `.NOT_IMPLEMENTED` unless [available_providers] lists it.
// ONNX Runtime advises 1 intra-op thread for the session when XNNPACK has its own.
xnnpack_provider :: (threads := 0) -> Ort_Provider {
    return .{ kind = .XNNPACK, xnnpack = .{ threads = threads } };
} @UseResult

// How hard ONNX Runtime rewrites the graph before running it. `.ALL` is the default.
Ort_Graph_Optimization :: enum u32 {
    DISABLE_ALL :: 0;
    BASIC :: 1;
    EXTENDED :: 2;
    LAYOUT :: 3;
    ALL :: 99;
}

// Whether independent parts of the graph run one after another or at the same time, on `inter_op_threads` threads.
Ort_Execution_Mode :: enum u32 {
    SEQUENTIAL :: 0;
    PARALLEL :: 1;
}

// How to open a session. The zero value is the default.
Ort_Session_Options :: struct {
    intra_op_threads := 0; // Threads within one operator. 0 lets ONNX Runtime choose, one per physical core.
    inter_op_threads := 0; // Threads across operators, in `.PARALLEL` mode. 0 lets ONNX Runtime choose.
    execution_mode := Ort_Execution_Mode.SEQUENTIAL;
    graph_optimization := Ort_Graph_Optimization.ALL;
    providers: [] Ort_Provider; // Best first. The CPU provider is always added last, so empty means CPU only.
    config: [] Ort_Option; // Session configuration entries, as in onnxruntime_session_options_config_keys.h.
    log_id := ""; // Names this session in ONNX Runtime's log.
}

// ---- Sessions -----------------------------------------------------------------------------------------------------

// The type of an ONNX value. Most models take and give tensors only.
Ort_Value_Kind :: enum u32 {
    UNKNOWN :: 0;
    TENSOR :: 1;
    SEQUENCE :: 2;
    MAP :: 3;
    OPAQUE :: 4;
    SPARSE_TENSOR :: 5;
    OPTIONAL :: 6;
}

// The type of a tensor's elements, as ONNX numbers them. [make_tensor] and [tensor_data] take the Jai types beside them.
Ort_Element_Type :: enum u32 {
    UNDEFINED :: 0;
    FLOAT :: 1; // float32
    UINT8 :: 2; // u8
    INT8 :: 3; // s8
    UINT16 :: 4; // u16
    INT16 :: 5; // s16
    INT32 :: 6; // s32
    INT64 :: 7; // s64, or int
    STRING :: 8; // string
    BOOL :: 9; // bool
    FLOAT16 :: 10; // float16
    DOUBLE :: 11; // float64
    UINT32 :: 12; // u32
    UINT64 :: 13; // u64
    COMPLEX64 :: 14;
    COMPLEX128 :: 15;
    BFLOAT16 :: 16;
    FLOAT8E4M3FN :: 17;
    FLOAT8E4M3FNUZ :: 18;
    FLOAT8E5M2 :: 19;
    FLOAT8E5M2FNUZ :: 20;
    UINT4 :: 21;
    INT4 :: 22;
    FLOAT4E2M1 :: 23;
    UINT2 :: 24;
    INT2 :: 25;
    FLOAT8E8M0 :: 26;
}

// One dimension of a declared shape: a fixed `size`, or -1 when it varies, in which case `symbol` may name it, such as
// "batch". Dimensions with the same symbol have the same size.
Ort_Dimension :: struct {
    size: int;
    symbol: string;
}

// A model's input or output, as the model declares it.
Ort_Value_Info :: struct {
    name: string;
    kind: Ort_Value_Kind;
    element_type: Ort_Element_Type; // For a tensor; `.UNDEFINED` for anything else.
    shape: [] Ort_Dimension; // For a tensor. Empty for a scalar.
}

// A model loaded and ready to run. Open it with [open_session] and release it with [close]. `inputs` and `outputs` say
// what the model takes and gives, and last until [close].
//
// [run] may be called on one session from several threads at once.
Ort_Session :: struct {
    handle: *C.OrtSession;
    inputs: [] Ort_Value_Info;
    outputs: [] Ort_Value_Info;
    allocator: Allocator;
}

// Loads a model from an `.onnx` file. Fails with `.NO_SUCH_FILE` if it isn't there, `.INVALID_PROTOBUF` if it isn't
// ONNX, and `.NOT_IMPLEMENTED` for a provider this build lacks. Release it with [close], which is safe after a failure.
// `inputs` and `outputs` come from `context.allocator`.
//
// ```jai
// session, error := open_session("no such model.onnx");
// defer close(*session);
// assert(error.kind == .NO_SUCH_FILE);
// ```
open_session :: (path: string, options := Ort_Session_Options.{}) -> Ort_Session, Ort_Error {
    error := ensure_started();
    if error.kind return .{}, error;
    c_options: *C.OrtSessionOptions;
    error = make_c_options(options, *c_options);
    defer if c_options api.ReleaseSessionOptions(c_options);
    if error.kind return .{}, error;
    handle: *C.OrtSession;
    #if OS == .WINDOWS {
        wide := Utf8.utf8_to_wide(path,, temp);
        error = check(api.CreateSession(environment, cast(*u8) wide, c_options, *handle));
    } else {
        error = check(api.CreateSession(environment, temp_c_string(path), c_options, *handle));
    }
    if error.kind return .{}, error;
    result, the_error := finish_session(handle);
    return result, the_error;
} @Opens

// Loads a model from its bytes, which may be freed once this returns. Fails with `.INVALID_PROTOBUF` if they aren't
// ONNX. Release it with [close].
//
// ```jai
// session, error := open_session(cast([] u8) "not a model");
// defer close(*session);
// assert(error.kind == .INVALID_PROTOBUF);
// ```
open_session :: (model: [] u8, options := Ort_Session_Options.{}) -> Ort_Session, Ort_Error {
    error := ensure_started();
    if error.kind return .{}, error;
    c_options: *C.OrtSessionOptions;
    error = make_c_options(options, *c_options);
    defer if c_options api.ReleaseSessionOptions(c_options);
    if error.kind return .{}, error;
    handle: *C.OrtSession;
    error = check(api.CreateSessionFromArray(environment, model.data, cast(u64) model.count, c_options, *handle));
    if error.kind return .{}, error;
    result, the_error := finish_session(handle);
    return result, the_error;
} @Opens

// Releases a session and its `inputs` and `outputs`, under the allocator it was opened with, and zeroes it. Safe twice,
// and on a zero or failed one. Tensors from [run] stay valid.
close :: (session: *Ort_Session) {
    if !session.handle return;
    api.ReleaseSession(session.handle);
    push_allocator(session.allocator);
    free_value_infos(session.inputs);
    free_value_infos(session.outputs);
    session.* = .{};
}

// The input or output called `name`, or null. Borrowed from the session.
find_value_info :: (infos: [] Ort_Value_Info, name: string) -> *Ort_Value_Info {
    for *infos if it.name == name return it;
    return null;
} @UseResult

// ---- Tensors ------------------------------------------------------------------------------------------------------

// A tensor: an input made with [make_tensor], or an output from [run]. Release it with [close].
//
// `shape` comes from `context.allocator`, as it was when the tensor was made.
Ort_Tensor :: struct {
    value: *C.OrtValue;
    kind: Ort_Value_Kind; // `.TENSOR`, unless a model gave something else, which [tensor_data] can't read.
    element_type: Ort_Element_Type;
    shape: [] int;
    allocator: Allocator;
}

// Makes a tensor of `shape` from `data`, in row-major order, whose element count must be the product of `shape`.
// `T` is float32, float64, float16, s8, u8, s16, u16, s32, u32, s64 (or int) or bool; strings have their own [make_tensor].
//
// By default the tensor borrows `data`: ONNX Runtime reads it in place, so it must outlive the tensor and not move.
// With `copy = true`, ONNX Runtime makes its own copy and `data` may go at once. Release it with [close].
//
// ```jai
// data := float32.[1, 2, 3, 4, 5, 6];
// t, error := make_tensor(data, shape = .[2, 3]);
// defer close(*t);
// assert(error.kind == .NONE && t.element_type == .FLOAT);
// view:, error = tensor_data(t, float32);
// assert(view.data == data.data && view[5] == 6);
//
// _, wrong := make_tensor(data, shape = .[4]);
// assert(wrong.kind == .INVALID_ARGUMENT);
// ```
make_tensor :: (data: [] $T, shape: [] int, copy := false) -> Ort_Tensor, Ort_Error
#modify {
    if element_type_of(T) != .UNDEFINED && T != string return true;
    return false, tprint("onnxruntime.make_tensor: no ONNX element type for %; use float32, float64, float16, s8, u8, s16, u16, s32, u32, s64, bool or string", T);
} {
    type :: #run element_type_of(T);
    error := check_shape(data.count, shape);
    if error.kind return .{}, error;
    error = ensure_started();
    if error.kind return .{}, error;
    value: *C.OrtValue;
    if copy {
        error = check(api.CreateTensorAsOrtValue(default_allocator, shape.data, cast(u64) shape.count, cast(C.ONNXTensorElementDataType) type, *value));
        if error.kind return .{}, error;
        if data.count {
            target: *void;
            error = check(api.GetTensorMutableData(value, *target));
            if error.kind {
                api.ReleaseValue(value);
                return .{}, error;
            }
            memcpy(target, data.data, data.count * size_of(T));
        }
    } else {
        bytes := cast(u64) (data.count * size_of(T));
        error = check(api.CreateTensorWithDataAsOrtValue(cpu_memory, data.data, bytes, shape.data, cast(u64) shape.count, cast(C.ONNXTensorElementDataType) type, *value));
        if error.kind return .{}, error;
    }
    result, the_error := wrap_tensor(value, type, shape);
    return result, the_error;
} @Opens

// Makes a string tensor of `shape` from `data`. ONNX Runtime copies the text, so `data` may go at once. Release it with
// [close], and read it back with [tensor_strings].
//
// ```jai
// t, error := make_tensor(.["a", "bc"], shape = .[2]);
// defer close(*t);
// assert(error.kind == .NONE && t.element_type == .STRING);
// ```
make_tensor :: (data: [] string, shape: [] int) -> Ort_Tensor, Ort_Error {
    error := check_shape(data.count, shape);
    if error.kind return .{}, error;
    error = ensure_started();
    if error.kind return .{}, error;
    value: *C.OrtValue;
    error = check(api.CreateTensorAsOrtValue(default_allocator, shape.data, cast(u64) shape.count, .STRING, *value));
    if error.kind return .{}, error;
    for data {
        error = check(api.FillStringTensorElement(value, temp_c_string(it), cast(u64) it_index));
        if error.kind {
            api.ReleaseValue(value);
            return .{}, error;
        }
    }
    result, the_error := wrap_tensor(value, .STRING, shape);
    return result, the_error;
} @Opens

// Releases a tensor and its `shape`, and zeroes it. Safe twice, and on a zero or failed one. Data from [tensor_data]
// is gone after this.
close :: (tensor: *Ort_Tensor) {
    if !tensor.value return;
    api.ReleaseValue(tensor.value);
    push_allocator(tensor.allocator);
    array_free(tensor.shape);
    tensor.* = .{};
}

// Releases every tensor in a list from [run] or [bound_outputs], then the list, under the allocator it came from, and
// empties it. Safe twice. Only for those lists: it frees the list with the first tensor's allocator.
close :: (tensors: *[] Ort_Tensor) {
    if !tensors.count {
        tensors.* = .[];
        return;
    }
    allocator := tensors.*[0].allocator;
    for *tensors.* close(it);
    push_allocator(allocator);
    array_free(tensors.*);
    tensors.* = .[];
}

// The number of elements in a tensor: the product of its shape, and 1 for a scalar.
element_count :: (tensor: Ort_Tensor) -> int {
    n := 1;
    for tensor.shape n *= it;
    return n;
} @UseResult

// A tensor's elements, in row-major order, viewed in place: borrowed from the tensor until [close]. Writing to them
// changes the tensor. Fails with `.INVALID_ARGUMENT` unless `T` is the tensor's element type (as in [make_tensor]) and
// it is a tensor; use [tensor_strings] for text.
//
// ```jai
// t, error := make_tensor(s64.[7, 8], shape = .[2], copy = true);
// defer close(*t);
// v:, error = tensor_data(t, s64);
// assert(error.kind == .NONE && v.count == 2 && v[1] == 8);
// _, wrong := tensor_data(t, float32);
// assert(wrong.kind == .INVALID_ARGUMENT);
// ```
tensor_data :: (tensor: Ort_Tensor, $T: Type) -> [] T, Ort_Error
#modify {
    if element_type_of(T) != .UNDEFINED && T != string return true;
    return false, tprint("onnxruntime.tensor_data: no ONNX element type for %; use float32, float64, float16, s8, u8, s16, u16, s32, u32, s64 or bool, and tensor_strings for text", T);
} {
    type :: #run element_type_of(T);
    if !tensor.value return .[], wrapper_error(.INVALID_ARGUMENT, "onnxruntime.tensor_data: the tensor is closed or was never made");
    if tensor.kind != .TENSOR return .[], wrapper_error(.INVALID_ARGUMENT, tprint("onnxruntime.tensor_data: the value is a %, not a tensor", tensor.kind));
    if tensor.element_type != type {
        return .[], wrapper_error(.INVALID_ARGUMENT, tprint("onnxruntime.tensor_data: the tensor holds %, not % (%)", tensor.element_type, type, T));
    }
    data: *void;
    error := check(api.GetTensorMutableData(tensor.value, *data));
    if error.kind return .[], error;
    result: [] T;
    result.data = cast(*T) data;
    result.count = element_count(tensor);
    return result, .{};
} @UseResult

// A string tensor's elements, copied into one allocation from `context.allocator`: free it with `array_free`, which
// frees the text too. Fails with `.INVALID_ARGUMENT` for any other element type.
//
// ```jai
// t, error := make_tensor(.["hello", "", "world"], shape = .[3]);
// defer close(*t);
// text:, error = tensor_strings(t);
// defer array_free(text);
// assert(error.kind == .NONE && text.count == 3 && text[0] == "hello" && text[1] == "" && text[2] == "world");
// ```
tensor_strings :: (tensor: Ort_Tensor) -> [] string, Ort_Error {
    if !tensor.value return .[], wrapper_error(.INVALID_ARGUMENT, "onnxruntime.tensor_strings: the tensor is closed or was never made");
    if tensor.element_type != .STRING return .[], wrapper_error(.INVALID_ARGUMENT, tprint("onnxruntime.tensor_strings: the tensor holds %, not STRING", tensor.element_type));
    count := element_count(tensor);
    total: u64;
    error := check(api.GetStringTensorDataLength(tensor.value, *total));
    if error.kind return .[], error;
    // One block: the string headers, then the offsets ONNX Runtime fills, then the text.
    block := cast(*u8) alloc(count * size_of(string) + count * size_of(u64) + cast(int) total + 1);
    result: [] string;
    result.data = cast(*string) block;
    result.count = count;
    offsets := cast(*u64) (block + count * size_of(string));
    text := cast(*u8) (offsets + count);
    error = check(api.GetStringTensorContent(tensor.value, text, total, offsets, cast(u64) count));
    if error.kind {
        free(block);
        return .[], error;
    }
    for i: 0..count - 1 {
        start := cast(int) offsets[i];
        end := ifx i + 1 < count then cast(int) offsets[i + 1] else cast(int) total;
        result[i] = .{ count = end - start, data = text + start };
    }
    return result, .{};
} @UseResult

// ---- Running ------------------------------------------------------------------------------------------------------

// One named input to [run]. The tensor is borrowed for the call.
Ort_Input :: struct {
    name: string;
    tensor: Ort_Tensor;
}

// Runs the model on `inputs` and returns the outputs named in `output_names`, in that order, or all of them in the
// session's order when it's empty. Fails with `.INVALID_ARGUMENT` for a wrong input name, shape or element type, a
// missing input or an unknown output name.
//
// The list comes from `context.allocator`, and each tensor's data is ONNX Runtime's. Release it all with
// `close(*outputs)`. Safe to call on one session from several threads at once.
run :: (session: Ort_Session, inputs: [] Ort_Input, output_names: [] string = .[]) -> [] Ort_Tensor, Ort_Error {
    if !session.handle return .[], wrapper_error(.INVALID_ARGUMENT, "onnxruntime.run: the session is closed or was never opened");
    names := output_names;
    if !names.count {
        all := NewArray(session.outputs.count, string,, temp);
        for session.outputs all[it_index] = it.name;
        names = all;
    }
    c_input_names := NewArray(inputs.count, *u8,, temp);
    c_inputs := NewArray(inputs.count, *C.OrtValue,, temp);
    for inputs {
        if !it.tensor.value return .[], wrapper_error(.INVALID_ARGUMENT, tprint("onnxruntime.run: the tensor for input \"%\" is closed or was never made", it.name));
        c_input_names[it_index] = temp_c_string(it.name);
        c_inputs[it_index] = it.tensor.value;
    }
    c_output_names := NewArray(names.count, *u8,, temp);
    for names c_output_names[it_index] = temp_c_string(it);
    c_outputs := NewArray(names.count, *C.OrtValue,, temp);

    error := check(api.Run(session.handle, null, c_input_names.data, c_inputs.data, cast(u64) inputs.count, c_output_names.data, cast(u64) names.count, c_outputs.data));
    if error.kind return .[], error;
    return wrap_outputs(c_outputs), .{};
}

// Inputs and outputs bound ahead of time, for running one session repeatedly without naming them each time. Outputs
// bound by name only are allocated by ONNX Runtime on each run. Make one with [make_io_binding], bind with [bind_input]
// and [bind_output], then [run] it and read [bound_outputs]. Release it with [close].
Ort_Io_Binding :: struct {
    handle: *C.OrtIoBinding;
    session: *C.OrtSession;
}

// Makes an empty binding for `session`, which must outlive it. Release it with [close].
make_io_binding :: (session: Ort_Session) -> Ort_Io_Binding, Ort_Error {
    if !session.handle return .{}, wrapper_error(.INVALID_ARGUMENT, "onnxruntime.make_io_binding: the session is closed or was never opened");
    handle: *C.OrtIoBinding;
    error := check(api.CreateIoBinding(session.handle, *handle));
    if error.kind return .{}, error;
    return .{ handle, session.handle }, .{};
} @Opens

// Releases a binding, not the tensors bound to it, and zeroes it. Safe twice, and on a zero value.
close :: (binding: *Ort_Io_Binding) {
    if binding.handle api.ReleaseIoBinding(binding.handle);
    binding.* = .{};
}

// Binds `tensor` to the input `name`. The tensor is borrowed until the binding is closed or the input rebound.
bind_input :: (binding: *Ort_Io_Binding, name: string, tensor: Ort_Tensor) -> Ort_Error {
    if !binding.handle return wrapper_error(.INVALID_ARGUMENT, "onnxruntime.bind_input: the binding is closed or was never made");
    if !tensor.value return wrapper_error(.INVALID_ARGUMENT, "onnxruntime.bind_input: the tensor is closed or was never made");
    return check(api.BindInput(binding.handle, temp_c_string(name), tensor.value));
}

// Binds the output `name`, to be allocated by ONNX Runtime in CPU memory on each run.
bind_output :: (binding: *Ort_Io_Binding, name: string) -> Ort_Error {
    if !binding.handle return wrapper_error(.INVALID_ARGUMENT, "onnxruntime.bind_output: the binding is closed or was never made");
    return check(api.BindOutputToDevice(binding.handle, temp_c_string(name), cpu_memory));
}

// Binds the output `name` to `tensor`, which each run writes into, so it must have the output's shape and element type.
// The tensor is borrowed until the binding is closed or the output rebound.
bind_output :: (binding: *Ort_Io_Binding, name: string, tensor: Ort_Tensor) -> Ort_Error {
    if !binding.handle return wrapper_error(.INVALID_ARGUMENT, "onnxruntime.bind_output: the binding is closed or was never made");
    if !tensor.value return wrapper_error(.INVALID_ARGUMENT, "onnxruntime.bind_output: the tensor is closed or was never made");
    return check(api.BindOutput(binding.handle, temp_c_string(name), tensor.value));
}

// Runs the session `binding` was made for, on what it holds. Read the outputs with [bound_outputs].
run :: (binding: *Ort_Io_Binding) -> Ort_Error {
    if !binding.handle return wrapper_error(.INVALID_ARGUMENT, "onnxruntime.run: the binding is closed or was never made");
    return check(api.RunWithBinding(binding.session, null, binding.handle));
}

// The outputs of the last [run] of `binding`, in the order they were bound, as new references: release them with
// `close(*outputs)`, as for [run]. The list comes from `context.allocator`.
bound_outputs :: (binding: *Ort_Io_Binding) -> [] Ort_Tensor, Ort_Error {
    if !binding.handle return .[], wrapper_error(.INVALID_ARGUMENT, "onnxruntime.bound_outputs: the binding is closed or was never made");
    values: **C.OrtValue;
    count: u64;
    error := check(api.GetBoundOutputValues(binding.handle, default_allocator, *values, *count));
    if error.kind return .[], error;
    if !count return .[], .{};
    list: [] *C.OrtValue;
    list.data = values;
    list.count = cast(int) count;
    result := wrap_outputs(list);
    api.AllocatorFree(default_allocator, values);
    return result, .{};
}

// ---- Advanced -----------------------------------------------------------------------------------------------------

// ONNX Runtime's function table, for the raw C API: `C :: #import "onnxruntime/c";`, then calls such as
// `api.SessionGetModelMetadata(session.handle, *metadata)`. Null if ONNX Runtime couldn't start, with the reason.
onnxruntime_api :: () -> *C.OrtApi, Ort_Error {
    error := ensure_started();
    return api, error;
}

// ---- Inside -------------------------------------------------------------------------------------------------------

#scope_file

PROVIDER_NAMES :: string.[
    "CPUExecutionProvider", "XnnpackExecutionProvider", "CUDAExecutionProvider", "TensorrtExecutionProvider",
    "ROCMExecutionProvider", "MIGraphXExecutionProvider", "DmlExecutionProvider", "CoreMLExecutionProvider",
    "VitisAIExecutionProvider", "QNNExecutionProvider", "OpenVINOExecutionProvider", "WebGpuExecutionProvider",
];

// The names ONNX Runtime's generic SessionOptionsAppendExecutionProvider takes, or "" for providers that need their own
// call, which this module doesn't make yet.
GENERIC_PROVIDER_NAMES :: string.["", "XNNPACK", "", "", "", "", "", "CoreML", "VitisAI", "QNN", "OpenVINO", "WebGPU"];

#assert(PROVIDER_NAMES.count == enum_highest_value(Ort_Provider_Kind) + 1);
#assert(GENERIC_PROVIDER_NAMES.count == PROVIDER_NAMES.count);
// The function table generated from the header has every entry of ORT_API_VERSION 28: 424 pointers.
#assert(size_of(C.OrtApi) == 3392);

api: *C.OrtApi;
environment: *C.OrtEnv;
cpu_memory: *C.OrtMemoryInfo;
default_allocator: *C.OrtAllocator;
log_level := Ort_Log_Level.WARNING;
log_routed: bool;
log_target: Logger;
log_target_data: *void;

// 0 not started, 1 starting, 2 started, 3 failed.
start_state: s32;
start_failure: [512] u8;
start_failure_count: int;
start_failure_code: s32;

// Starts ONNX Runtime once per process: the function table, the environment, CPU memory info and the default allocator.
// Safe from any thread. Nothing is released before the process ends.
ensure_started :: () -> Ort_Error {
    state := atomic_load(*start_state);
    if state == 0 {
        swapped, _ := compare_and_swap(*start_state, 0, 1);
        if swapped {
            error := start();
            if error.kind {
                n := min(error.message.count, start_failure.count);
                memcpy(start_failure.data, error.message.data, n);
                start_failure_count = n;
                start_failure_code = error.code;
                atomic_store(*start_state, 3);
            } else {
                atomic_store(*start_state, 2);
            }
        }
    }
    while true {
        state = atomic_load(*start_state);
        if state == 2 return .{};
        if state == 3 return .{ kind = cast(Ort_Error_Kind) start_failure_code, code = start_failure_code, message = copy_temporary_string(to_string(start_failure.data, start_failure_count)) };
    }
    return .{};
}

start :: () -> Ort_Error {
    base := C.OrtJaiGetApiBase();
    table := base.GetApi(C.ORT_API_VERSION);
    if !table return wrapper_error(.FAIL, tprint("onnxruntime: this ONNX Runtime (%) doesn't offer API version %", to_string(base.GetVersionString()), C.ORT_API_VERSION));
    api = table;
    error := check(api.CreateEnvWithCustomLogger(ort_log, null, cast(C.OrtLoggingLevel) log_level, "onnxruntime", *environment));
    if error.kind return error;
    error = check(api.CreateCpuMemoryInfo(.OrtDeviceAllocator, .OrtMemTypeDefault, *cpu_memory));
    if error.kind return error;
    return check(api.GetAllocatorWithDefaultOptions(*default_allocator));
}

// Turns a status into an error, releasing it. Null is success.
check :: (status: *C.OrtStatus) -> Ort_Error {
    if !status return .{};
    code := api.GetErrorCode(status);
    message := copy_temporary_string(to_string(api.GetErrorMessage(status)));
    api.ReleaseStatus(status);
    kind := ifx cast(u32) code <= enum_highest_value(Ort_Error_Kind) then cast(Ort_Error_Kind) code else .FAIL;
    return .{ kind = kind, code = cast(s32) code, message = message };
}

wrapper_error :: (kind: Ort_Error_Kind, message: string) -> Ort_Error {
    return .{ kind = kind, code = cast(s32) kind, message = message };
}

// The element type for a Jai type, or .UNDEFINED. Used at compile time by #modify.
element_type_of :: (T: Type) -> Ort_Element_Type {
    if T == float32 return .FLOAT;
    if T == float64 return .DOUBLE;
    #if #exists(float16) { if T == float16 return .FLOAT16; } // Jacket has the type, and the official compiler doesn't.
    if T == s8 return .INT8;
    if T == u8 return .UINT8;
    if T == s16 return .INT16;
    if T == u16 return .UINT16;
    if T == s32 return .INT32;
    if T == u32 return .UINT32;
    if T == s64 return .INT64;
    if T == u64 return .UINT64;
    if T == bool return .BOOL;
    if T == string return .STRING;
    return .UNDEFINED;
}

check_shape :: (count: int, shape: [] int) -> Ort_Error {
    n := 1;
    for shape {
        if it < 0 return wrapper_error(.INVALID_ARGUMENT, tprint("onnxruntime.make_tensor: dimension % of shape % is negative", it_index, shape));
        n *= it;
    }
    if n != count return wrapper_error(.INVALID_ARGUMENT, tprint("onnxruntime.make_tensor: shape % holds % elements, but the data has %", shape, n, count));
    return .{};
}

wrap_tensor :: (value: *C.OrtValue, type: Ort_Element_Type, shape: [] int) -> Ort_Tensor, Ort_Error {
    t: Ort_Tensor;
    t.value = value;
    t.kind = .TENSOR;
    t.element_type = type;
    t.shape = array_copy(shape);
    t.allocator = context.allocator;
    return t, .{};
}

// Fills in a tensor around a value ONNX Runtime made: its kind, element type and shape.
describe_value :: (value: *C.OrtValue) -> Ort_Tensor {
    t: Ort_Tensor;
    t.value = value;
    t.allocator = context.allocator;
    if !value return t;
    kind: C.ONNXType;
    if check(api.GetValueType(value, *kind)).kind return t;
    t.kind = cast(Ort_Value_Kind) kind;
    if t.kind != .TENSOR return t;
    info: *C.OrtTensorTypeAndShapeInfo;
    if check(api.GetTensorTypeAndShape(value, *info)).kind return t;
    defer api.ReleaseTensorTypeAndShapeInfo(info);
    type: C.ONNXTensorElementDataType;
    check(api.GetTensorElementType(info, *type));
    t.element_type = cast(Ort_Element_Type) type;
    count: u64;
    check(api.GetDimensionsCount(info, *count));
    t.shape = NewArray(cast(int) count, int);
    if count check(api.GetDimensions(info, t.shape.data, count));
    return t;
}

// The tensors around values from a run, in a list from `context.allocator`.
wrap_outputs :: (values: [] *C.OrtValue) -> [] Ort_Tensor {
    result := NewArray(values.count, Ort_Tensor);
    for values result[it_index] = describe_value(it);
    return result;
}

finish_session :: (handle: *C.OrtSession) -> Ort_Session, Ort_Error {
    s: Ort_Session;
    s.handle = handle;
    s.allocator = context.allocator;
    error: Ort_Error;
    s.inputs, error = value_infos(handle, inputs = true);
    if !error.kind s.outputs, error = value_infos(handle, inputs = false);
    if error.kind {
        close(*s);
        return .{}, error;
    }
    return s, .{};
}

value_infos :: (handle: *C.OrtSession, inputs: bool) -> [] Ort_Value_Info, Ort_Error {
    count: u64;
    error := check(ifx inputs then api.SessionGetInputCount(handle, *count) else api.SessionGetOutputCount(handle, *count));
    if error.kind return .[], error;
    infos := NewArray(cast(int) count, Ort_Value_Info);
    for *info: infos {
        index := cast(u64) it_index;
        name: *u8;
        error = check(ifx inputs then api.SessionGetInputName(handle, index, default_allocator, *name) else api.SessionGetOutputName(handle, index, default_allocator, *name));
        if error.kind break;
        info.name = copy_string(to_string(name));
        api.AllocatorFree(default_allocator, name);

        c_type_info: *C.OrtTypeInfo;
        error = check(ifx inputs then api.SessionGetInputTypeInfo(handle, index, *c_type_info) else api.SessionGetOutputTypeInfo(handle, index, *c_type_info));
        if error.kind break;
        defer api.ReleaseTypeInfo(c_type_info);
        kind: C.ONNXType;
        error = check(api.GetOnnxTypeFromTypeInfo(c_type_info, *kind));
        if error.kind break;
        info.kind = cast(Ort_Value_Kind) kind;
        if info.kind != .TENSOR continue;

        tensor_info: *C.OrtTensorTypeAndShapeInfo; // Owned by c_type_info.
        error = check(api.CastTypeInfoToTensorInfo(c_type_info, *tensor_info));
        if error.kind break;
        type: C.ONNXTensorElementDataType;
        error = check(api.GetTensorElementType(tensor_info, *type));
        if error.kind break;
        info.element_type = cast(Ort_Element_Type) type;
        dims_count: u64;
        error = check(api.GetDimensionsCount(tensor_info, *dims_count));
        if error.kind break;
        sizes := NewArray(cast(int) dims_count, s64,, temp);
        symbols := NewArray(cast(int) dims_count, *u8,, temp);
        if dims_count {
            error = check(api.GetDimensions(tensor_info, sizes.data, dims_count));
            if error.kind break;
            error = check(api.GetSymbolicDimensions(tensor_info, symbols.data, dims_count));
            if error.kind break;
        }
        info.shape = NewArray(cast(int) dims_count, Ort_Dimension);
        for *info.shape {
            it.size = sizes[it_index];
            if symbols[it_index] && symbols[it_index][0] it.symbol = copy_string(to_string(symbols[it_index]));
        }
    }
    if error.kind {
        free_value_infos(infos);
        return .[], error;
    }
    return infos, .{};
}

free_value_infos :: (infos: [] Ort_Value_Info) {
    for infos {
        free(it.name);
        for d: it.shape free(d.symbol);
        array_free(it.shape);
    }
    array_free(infos);
}

provider_names_from_ort :: () -> [] string, Ort_Error {
    error := ensure_started();
    if error.kind return .[], error;
    list: **u8;
    count: s32;
    error = check(api.GetAvailableProviders(*list, *count));
    if error.kind return .[], error;
    names := NewArray(count, string,, temp);
    for i: 0..count - 1 names[i] = copy_temporary_string(to_string(list[i]));
    api.ReleaseAvailableProviders(list, count);
    return names, .{};
}

make_c_options :: (options: Ort_Session_Options, out: **C.OrtSessionOptions) -> Ort_Error {
    error := check(api.CreateSessionOptions(out));
    if error.kind return error;
    o := out.*;
    if options.intra_op_threads < 0 || options.inter_op_threads < 0 return wrapper_error(.INVALID_ARGUMENT, "onnxruntime: thread counts can't be negative");
    error = check(api.SetIntraOpNumThreads(o, cast(s32) options.intra_op_threads));
    if !error.kind error = check(api.SetInterOpNumThreads(o, cast(s32) options.inter_op_threads));
    if !error.kind error = check(api.SetSessionExecutionMode(o, cast(C.ExecutionMode) options.execution_mode));
    if !error.kind error = check(api.SetSessionGraphOptimizationLevel(o, cast(C.GraphOptimizationLevel) options.graph_optimization));
    if !error.kind && options.log_id error = check(api.SetSessionLogId(o, temp_c_string(options.log_id)));
    for options.config {
        if error.kind break;
        error = check(api.AddSessionConfigEntry(o, temp_c_string(it.key), temp_c_string(it.value)));
    }
    if error.kind return error;

    available: [] string;
    for provider: options.providers {
        if provider.kind == .CPU {
            if !provider.cpu.use_arena error = check(api.DisableCpuMemArena(o));
            if error.kind return error;
            continue;
        }
        if cast(int) provider.kind > enum_highest_value(Ort_Provider_Kind) return wrapper_error(.INVALID_ARGUMENT, tprint("onnxruntime: no execution provider number %", cast(int) provider.kind));
        if !available.count {
            available, error = provider_names_from_ort();
            if error.kind return error;
        }
        if !array_find(available, PROVIDER_NAMES[provider.kind]) {
            return wrapper_error(.NOT_IMPLEMENTED, tprint("onnxruntime: % isn't in this build of ONNX Runtime %, which has %", provider.kind, onnxruntime_version(), available));
        }
        generic := GENERIC_PROVIDER_NAMES[provider.kind];
        if !generic return wrapper_error(.NOT_IMPLEMENTED, tprint("onnxruntime: this module can't configure % yet; use the raw API", provider.kind));
        keys: [..] *u8;
        values: [..] *u8;
        keys.allocator = temp;
        values.allocator = temp;
        if provider.kind == .XNNPACK && provider.xnnpack.threads > 0 {
            array_add(*keys, "intra_op_num_threads");
            array_add(*values, temp_c_string(tprint("%", provider.xnnpack.threads)));
        }
        for provider.extra {
            array_add(*keys, temp_c_string(it.key));
            array_add(*values, temp_c_string(it.value));
        }
        error = check(api.SessionOptionsAppendExecutionProvider(o, temp_c_string(generic), keys.data, values.data, cast(u64) keys.count));
        if error.kind return error;
    }
    return .{};
}

// ONNX Runtime's log, which may arrive on any of its threads.
ort_log :: (param: *void, severity: C.OrtLoggingLevel, category: *u8, logid: *u8, code_location: *u8, message: *u8) #c_call {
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
        defer reset_temporary_storage();

        text := to_string(message);
        if atomic_load(*log_routed) {
            context.logger = log_target;
            context.logger_data = log_target_data;
            flags: Log_Flags;
            if severity == {
                case .VERBOSE; flags = .VERY_VERBOSE_ONLY;
                case .INFO; flags = .VERBOSE_ONLY;
                case .WARNING; flags = .WARNING;
                case; flags = .ERROR;
            }
            log("onnxruntime: %", text, flags = flags);
        } else {
            letter := "VIWEF";
            index := min(cast(int) severity, 4);
            write_string(tprint("onnxruntime %: [%] %\n", slice_letter(letter, index), to_string(category), text), to_standard_error = true);
        }
    }
}

slice_letter :: (letters: string, index: int) -> string {
    s: string;
    s.data = letters.data + index;
    s.count = 1;
    return s;
}
