// ggml: the tensor library under whisper.cpp and llama.cpp. This binding is the one copy of ggml that the `whisper` and
// `llama` bindings share, so a program can use both. On its own it tells you what ggml will run on (devices, the CPU
// variant chosen for this machine and its features) and sets up logging for all three; the raw C API, for building and
// computing graphs yourself, is one import away.
//
// ```jai
// assert(ggml_version() == "1.0.0");
// devices := ggml_devices(,, temp);
// assert(devices.count >= 1 && devices[0].type == .CPU);
// assert(ggml_cpu_variant() != "");
// ```
//
// Memory: ggml allocates contexts, tensors, buffers and backends with `malloc` and C++ `new`, not `context.allocator`,
// and they're released with its own calls. What this module returns comes from `context.allocator` (lists) or is static
// (names and descriptions, which ggml keeps for the life of the program).
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "ggml/c";`, which is the module this one
// uses, so `device.handle` and `backend.handle` pass straight to it. ggml-cpu.h isn't in it: the CPU backend's functions
// are reached through the registry, `ggml_backend_reg_get_proc_address`, as whisper.cpp and llama.cpp do.

#import "Basic";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

// ggml's version, "1.0.0". Static.
ggml_version :: () -> string {
    return to_string(C.ggml_version());
} @UseResult

// The commit ggml was built from, as its build records it. Static.
ggml_commit :: () -> string {
    return to_string(C.ggml_commit());
} @UseResult

// What kind of device a [Ggml_Device] is.
Ggml_Device_Type :: enum s32 {
    CPU   :: 0; // the CPU, with system memory
    GPU   :: 1; // a GPU with its own memory
    IGPU  :: 2; // an integrated GPU, sharing system memory
    ACCEL :: 3; // an accelerator used beside the CPU, such as BLAS or AMX
    META  :: 4; // several devices joined for tensor parallelism
}

// A device ggml can compute on. Only the CPU in this build; GPU backends (Vulkan, Metal, ROCm) would add theirs to
// the same list, with no change here.
Ggml_Device :: struct {
    name: string;          // static, such as "CPU"
    description: string;   // static, such as the CPU's model name
    backend: string;       // static: the backend that provides it, such as "CPU"
    type: Ggml_Device_Type;
    memory_free: int;      // bytes, when it was listed
    memory_total: int;
    handle: C.ggml_backend_dev_t;
}

// Every device ggml knows, in its order: GPUs first, the CPU last. The list comes from `context.allocator`; the strings
// in it are static.
ggml_devices :: () -> [] Ggml_Device {
    count := cast(int) C.ggml_backend_dev_count();
    devices := NewArray(count, Ggml_Device);
    for *devices {
        it.* = device_info(C.ggml_backend_dev_get(cast(u64) it_index));
    }
    return devices;
}

#scope_module
device_info :: (dev: C.ggml_backend_dev_t) -> Ggml_Device {
    d: Ggml_Device;
    d.handle = dev;
    d.name = to_string(C.ggml_backend_dev_name(dev));
    d.description = to_string(C.ggml_backend_dev_description(dev));
    d.backend = to_string(C.ggml_backend_reg_name(C.ggml_backend_dev_backend_reg(dev)));
    d.type = cast(Ggml_Device_Type) cast(s32) C.ggml_backend_dev_type_1(dev);
    free, total: u64;
    C.ggml_backend_dev_memory(dev, *free, *total);
    d.memory_free = cast(int) free;
    d.memory_total = cast(int) total;
    return d;
}
#scope_export

// One build of the CPU backend for one instruction-set level. The archive holds several, and the best one this CPU can
// run is used, as upstream's GGML_CPU_ALL_VARIANTS does with shared libraries.
Ggml_Cpu_Variant :: struct {
    name: string;    // static: upstream's name, such as "haswell", "armv8.2_1" or "apple_m1"
    score: int;      // upstream's score on this machine; 0 means it can't run here
    chosen: bool;    // the one in use
}

// The CPU variants in the archive, lowest first, with how well each fits this machine. The list comes from
// `context.allocator`.
ggml_cpu_variants :: () -> [] Ggml_Cpu_Variant {
    count := cast(int) C.ggml_jai_cpu_variant_count();
    chosen := cast(int) C.ggml_jai_cpu_variant_chosen();
    variants := NewArray(count, Ggml_Cpu_Variant);
    for *variants {
        it.name = to_string(C.ggml_jai_cpu_variant_name(cast(s32) it_index));
        it.score = cast(int) C.ggml_jai_cpu_variant_score(cast(s32) it_index);
        it.chosen = it_index == chosen;
    }
    return variants;
}

// The name of the CPU variant in use, such as "haswell". Static.
ggml_cpu_variant :: () -> string {
    return to_string(C.ggml_jai_cpu_variant_name(C.ggml_jai_cpu_variant_chosen()));
} @UseResult

// Asks for a CPU variant other than the best, for comparing them or working around a fault. It must be called before
// anything else uses ggml, and the variant must run on this machine; returns whether it will be used.
prefer_ggml_cpu_variant :: (name: string) -> bool {
    for 0..C.ggml_jai_cpu_variant_count() - 1 {
        if to_string(C.ggml_jai_cpu_variant_name(it)) == name return C.ggml_jai_cpu_variant_prefer(it) != 0;
    }
    return false;
}

// A feature the CPU backend was built with or found, such as `.{"AVX2", "1"}`. Static strings.
Ggml_Feature :: struct {
    name: string;
    value: string;
}

// What the CPU variant in use was built with and found on this machine, as ggml reports it (`ggml_backend_get_features`).
// The list comes from `context.allocator`.
ggml_cpu_features :: () -> [] Ggml_Feature {
    result: [..] Ggml_Feature;
    reg := C.ggml_backend_dev_backend_reg(C.ggml_backend_dev_by_type(.CPU));
    if !reg return result;
    get := cast(#type (reg: C.ggml_backend_reg_t) -> *C.ggml_backend_feature #c_call) C.ggml_backend_reg_get_proc_address(reg, "ggml_backend_get_features");
    if !get return result;
    features := get(reg);
    while features && features.name {
        array_add(*result, .{to_string(features.name), to_string(features.value)});
        features += 1;
    }
    return result;
}

// A stream to compute on, from a device. Make one with [open_backend]; release it with [close].
Ggml_Backend :: struct {
    handle: C.ggml_backend_t;
    device: C.ggml_backend_dev_t;
}

// Starts a backend on `device`, or on the CPU when it's left out. Fails only if the device can't start.
open_backend :: (device: Ggml_Device = .{}) -> Ggml_Backend, error: string {
    dev := device.handle;
    if !dev dev = C.ggml_backend_dev_by_type(.CPU);
    if !dev return .{}, "ggml: no CPU device";
    handle := C.ggml_backend_dev_init(dev, null);
    if !handle return .{}, tprint("ggml: device % didn't start", to_string(C.ggml_backend_dev_name(dev)));
    return .{handle, dev}, "";
} @Opens

// Starts a backend on CPU variant `name` (see [ggml_cpu_variants]), whichever is in use elsewhere. For comparing
// variants; ggml's own device list holds only the chosen one.
open_cpu_variant_backend :: (name: string) -> Ggml_Backend, error: string {
    for 0..C.ggml_jai_cpu_variant_count() - 1 {
        if to_string(C.ggml_jai_cpu_variant_name(it)) != name continue;
        reg := C.ggml_jai_cpu_variant_reg(it);
        if !reg return .{}, tprint("ggml: CPU variant % can't run on this machine", name);
        dev := C.ggml_backend_reg_dev_get(reg, 0);
        handle := C.ggml_backend_dev_init(dev, null);
        if !handle return .{}, tprint("ggml: CPU variant % didn't start", name);
        return .{handle, dev}, "";
    }
    return .{}, tprint("ggml: no CPU variant named %", name);
} @Opens

// Releases a backend and zeroes it. Safe twice, and on a zero value.
close :: (backend: *Ggml_Backend) {
    if backend.handle C.ggml_backend_free(backend.handle);
    backend.* = .{};
}

// Sets how many threads a CPU backend uses. Returns false for a backend that has no such setting.
set_threads :: (backend: Ggml_Backend, threads: int) -> bool {
    if !backend.handle return false;
    reg := C.ggml_backend_dev_backend_reg(backend.device);
    set := cast(#type (backend: C.ggml_backend_t, n: s32) #c_call) C.ggml_backend_reg_get_proc_address(reg, "ggml_backend_set_n_threads");
    if !set return false;
    set(backend.handle, cast(s32) threads);
    return true;
}

// ---- Logging --------------------------------------------------------------------------------------------------

// How much ggml, whisper.cpp and llama.cpp say.
Ggml_Log_Level :: enum s32 {
    NONE  :: 0;
    DEBUG :: 1;
    INFO  :: 2;
    WARN  :: 3;
    ERROR :: 4;
}

// Sends ggml's messages, and whisper.cpp's and llama.cpp's when those bindings are used, to stderr at `level` and above.
// Process-wide. Without a call, everything goes to stderr, as upstream does. `.NONE` silences them.
set_ggml_log_level :: (level: Ggml_Log_Level) {
    log_state.minimum = level;
    log_state.to_logger = false;
    install_ggml_logger();
}

// Sends ggml's messages, and whisper.cpp's and llama.cpp's, to `context.logger` as it is now, at `level` and above,
// with levels mapped to `.ERROR`, `.WARNING`, `.VERBOSE_ONLY` and `.VERY_VERBOSE_ONLY`. Process-wide; messages can
// arrive on ggml's own threads.
use_ggml_context_logger :: (level := Ggml_Log_Level.DEBUG) {
    log_state.minimum = level;
    log_state.to_logger = true;
    log_state.logger = context.logger;
    log_state.logger_data = context.logger_data;
    install_ggml_logger();
}

// For the whisper and llama bindings: true once logging has been set up here, with the callback and user data they
// should hand their library's own log setter so that it follows this one.
ggml_log_hook :: () -> configured: bool, callback: C.ggml_log_callback, user_data: *void {
    return log_state.installed, ggml_jai_log, null;
}

#scope_module
Log_State :: struct {
    installed: bool;
    minimum: Ggml_Log_Level;
    to_logger: bool;
    logger: Logger;
    logger_data: *void;
    last: Ggml_Log_Level;   // for CONT, which continues the previous message
}
log_state: Log_State;

install_ggml_logger :: () {
    log_state.installed = true;
    C.ggml_log_set(ggml_jai_log, null);
}

ggml_jai_log :: (level: C.ggml_log_level, text: *u8, user_data: *void) #c_call {
    // ggml may log from its own threads, so this runs in a context of its own, with temporary storage.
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
        lvl := cast(Ggml_Log_Level) level;
        if cast(s32) level == 5 lvl = log_state.last; // GGML_LOG_LEVEL_CONT
        else log_state.last = lvl;
        if log_state.minimum == .NONE || lvl < log_state.minimum || !text return;
        message := to_string(text);
        if log_state.to_logger {
            if message.count && message[message.count - 1] == #char "\n" message.count -= 1;
            if !message.count return;
            flags: Log_Flags;
            if lvl == {
                case .ERROR; flags = .ERROR;
                case .WARN;  flags = .WARNING;
                case .INFO;  flags = .VERBOSE_ONLY;
                case;        flags = .VERY_VERBOSE_ONLY;
            }
            info: Log_Info;
            info.common_flags = flags;
            log_state.logger(message, log_state.logger_data, info);
        } else {
            write_string(message, to_standard_error = true);
        }
    }
}
