// LLVM 23.1.3 for Jai: build IR, verify it, optimize it, emit object files, and JIT-compile it and call the result.
//
// Conventions:
//   - Handles are plain pointers from the C API. `dispose` is overloaded for all of them and ignores null.
//   - Procedures that can fail return their value first and an error string last. No error is the empty string.
//   - Every returned string and error text lives in temporary storage; `copy_string` it to keep it.
//   - The raw API is `C`, with LLVM's prefix dropped: LLVMBuildAdd is `C.BuildAdd`.
#scope_file
#import "Basic";
#import "File";
#import "String";

#scope_export
C :: #import,file "c.jai";

Llvm_Context :: C.ContextRef;
Llvm_Module :: C.ModuleRef;
Llvm_Type :: C.TypeRef;
Llvm_Value :: C.ValueRef;
Llvm_Block :: C.BasicBlockRef;
Llvm_Builder :: C.BuilderRef;
Llvm_Target_Machine :: C.TargetMachineRef;
Llvm_Linkage :: C.Linkage;
Int_Predicate :: C.IntPredicate;
Real_Predicate :: C.RealPredicate;
Code_Gen_Opt :: C.CodeGenOptLevel;
Reloc_Mode :: C.RelocMode;
Code_Model :: C.CodeModel;

llvm_version :: () -> major: u32, minor: u32, patch: u32 {
    major, minor, patch: u32;
    C.GetVersion(*major, *minor, *patch);
    return major, minor, patch;
}

// ---- Contexts and modules --------------------------------------------------------------------------------------

context_create :: () -> Llvm_Context {
    return C.ContextCreate();
}

dispose :: (c: Llvm_Context) {
    if c C.ContextDispose(c);
}

module_create :: (c: Llvm_Context, name: string) -> Llvm_Module {
    return C.ModuleCreateWithNameInContext(temp_c_string(name), c);
}

dispose :: (m: Llvm_Module) {
    if m C.DisposeModule(m);
}

// The textual IR of a module, value or type.
print_ir :: (m: Llvm_Module) -> string {
    return take_message(C.PrintModuleToString(m));
}

print_ir :: (v: Llvm_Value) -> string {
    return take_message(C.PrintValueToString(v));
}

print_ir :: (t: Llvm_Type) -> string {
    return take_message(C.PrintTypeToString(t));
}

// Returns the verifier's report, or "" if the module is well formed.
verify_module :: (m: Llvm_Module) -> error: string {
    message: *u8;
    failed := C.VerifyModule(m, .ReturnStatusAction, *message);
    text := take_message(message);
    return ifx failed then ifx text then text else "invalid module" else "";
}

// True if the function is well formed. For the report, verify the module.
verify_function :: (fn: Llvm_Value) -> bool {
    return C.VerifyFunction(fn, .ReturnStatusAction) == 0;
}

// Parses textual IR or bitcode. The module belongs to the caller.
parse_ir :: (c: Llvm_Context, source: string) -> Llvm_Module, error: string {
    // ParseIRInContext takes the buffer over, on failure too.
    buffer := C.CreateMemoryBufferWithMemoryRangeCopy(source.data, cast(u64) source.count, "ir");
    m: Llvm_Module;
    message: *u8;
    failed := C.ParseIRInContext(c, buffer, *m, *message);
    text := take_message(message);
    if failed return null, ifx text then text else "cannot parse IR";
    return m, "";
}

// Bitcode for the module, in temporary storage.
write_bitcode :: (m: Llvm_Module) -> [] u8 {
    return take_buffer(C.WriteBitcodeToMemoryBuffer(m));
}

// Moves `source` into `dest` and consumes it: `source` becomes null, on failure too. Both must share a context.
link_modules :: (dest: Llvm_Module, source: *Llvm_Module) -> ok: bool {
    failed := C.LinkModules2(dest, source.*);
    source.* = null;
    return failed == 0;
}

module_function :: (m: Llvm_Module, name: string) -> Llvm_Value {
    return C.GetNamedFunction(m, temp_c_string(name));
}

// ---- Types -----------------------------------------------------------------------------------------------------

void_type :: (c: Llvm_Context) -> Llvm_Type {
    return C.VoidTypeInContext(c);
}

int_type :: (c: Llvm_Context, bits: u32) -> Llvm_Type {
    return C.IntTypeInContext(c, bits);
}

bool_type :: (c: Llvm_Context) -> Llvm_Type {
    return C.Int1TypeInContext(c);
}

float_type :: (c: Llvm_Context) -> Llvm_Type {
    return C.FloatTypeInContext(c);
}

double_type :: (c: Llvm_Context) -> Llvm_Type {
    return C.DoubleTypeInContext(c);
}

ptr_type :: (c: Llvm_Context, address_space: u32 = 0) -> Llvm_Type {
    return C.PointerTypeInContext(c, address_space);
}

function_type :: (return_type: Llvm_Type, params: [] Llvm_Type = .[], variadic := false) -> Llvm_Type {
    return C.FunctionType(return_type, params.data, cast(u32) params.count, xx variadic);
}

struct_type :: (c: Llvm_Context, fields: [] Llvm_Type, packed := false) -> Llvm_Type {
    return C.StructTypeInContext(c, fields.data, cast(u32) fields.count, xx packed);
}

array_type :: (element: Llvm_Type, count: u64) -> Llvm_Type {
    return C.ArrayType2(element, count);
}

vector_type :: (element: Llvm_Type, count: u32) -> Llvm_Type {
    return C.VectorType(element, count);
}

// ---- Constants -------------------------------------------------------------------------------------------------

const_int :: (type: Llvm_Type, value: s64) -> Llvm_Value {
    return C.ConstInt(type, cast,no_check(u64) value, 1);
}

const_uint :: (type: Llvm_Type, value: u64) -> Llvm_Value {
    return C.ConstInt(type, value, 0);
}

const_real :: (type: Llvm_Type, value: float64) -> Llvm_Value {
    return C.ConstReal(type, value);
}

const_null :: (type: Llvm_Type) -> Llvm_Value {
    return C.ConstNull(type);
}

const_string :: (c: Llvm_Context, text: string, null_terminate := true) -> Llvm_Value {
    return C.ConstStringInContext2(c, text.data, cast(u64) text.count, xx !null_terminate);
}

// ---- Functions and blocks --------------------------------------------------------------------------------------

add_function :: (m: Llvm_Module, name: string, type: Llvm_Type) -> Llvm_Value {
    return C.AddFunction(m, temp_c_string(name), type);
}

function_param :: (fn: Llvm_Value, index: int) -> Llvm_Value {
    return C.GetParam(fn, cast(u32) index);
}

function_param_count :: (fn: Llvm_Value) -> int {
    return C.CountParams(fn);
}

set_linkage :: (global: Llvm_Value, linkage: Llvm_Linkage) {
    C.SetLinkage(global, linkage);
}

set_name :: (value: Llvm_Value, name: string) {
    C.SetValueName2(value, name.data, cast(u64) name.count);
}

get_name :: (value: Llvm_Value) -> string {
    count: u64;
    data := C.GetValueName2(value, *count);
    return copy_temporary_string(to_string(data, cast(s64) count));
}

append_block :: (c: Llvm_Context, fn: Llvm_Value, name := "") -> Llvm_Block {
    return C.AppendBasicBlockInContext(c, fn, temp_c_string(name));
}

// ---- IR builder ------------------------------------------------------------------------------------------------

builder_create :: (c: Llvm_Context) -> Llvm_Builder {
    return C.CreateBuilderInContext(c);
}

dispose :: (b: Llvm_Builder) {
    if b C.DisposeBuilder(b);
}

position_at_end :: (b: Llvm_Builder, block: Llvm_Block) {
    C.PositionBuilderAtEnd(b, block);
}

insert_block :: (b: Llvm_Builder) -> Llvm_Block {
    return C.GetInsertBlock(b);
}

build_ret :: (b: Llvm_Builder, v: Llvm_Value) -> Llvm_Value {
    return C.BuildRet(b, v);
}

build_ret :: (b: Llvm_Builder) -> Llvm_Value {
    return C.BuildRetVoid(b);
}

build_br :: (b: Llvm_Builder, dest: Llvm_Block) -> Llvm_Value {
    return C.BuildBr(b, dest);
}

build_cond_br :: (b: Llvm_Builder, condition: Llvm_Value, then_block: Llvm_Block, else_block: Llvm_Block) -> Llvm_Value {
    return C.BuildCondBr(b, condition, then_block, else_block);
}

build_unreachable :: (b: Llvm_Builder) -> Llvm_Value {
    return C.BuildUnreachable(b);
}

build_add :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildAdd(b, l, r, temp_c_string(name));
}

build_sub :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildSub(b, l, r, temp_c_string(name));
}

build_mul :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildMul(b, l, r, temp_c_string(name));
}

build_sdiv :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildSDiv(b, l, r, temp_c_string(name));
}

build_udiv :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildUDiv(b, l, r, temp_c_string(name));
}

build_srem :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildSRem(b, l, r, temp_c_string(name));
}

build_urem :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildURem(b, l, r, temp_c_string(name));
}

build_and :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildAnd(b, l, r, temp_c_string(name));
}

build_or :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildOr(b, l, r, temp_c_string(name));
}

build_xor :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildXor(b, l, r, temp_c_string(name));
}

build_shl :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildShl(b, l, r, temp_c_string(name));
}

build_lshr :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildLShr(b, l, r, temp_c_string(name));
}

build_ashr :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildAShr(b, l, r, temp_c_string(name));
}

build_neg :: (b: Llvm_Builder, v: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildNeg(b, v, temp_c_string(name));
}

build_not :: (b: Llvm_Builder, v: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildNot(b, v, temp_c_string(name));
}

build_fadd :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildFAdd(b, l, r, temp_c_string(name));
}

build_fsub :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildFSub(b, l, r, temp_c_string(name));
}

build_fmul :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildFMul(b, l, r, temp_c_string(name));
}

build_fdiv :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildFDiv(b, l, r, temp_c_string(name));
}

build_frem :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildFRem(b, l, r, temp_c_string(name));
}

build_fneg :: (b: Llvm_Builder, v: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildFNeg(b, v, temp_c_string(name));
}

build_icmp :: (b: Llvm_Builder, predicate: Int_Predicate, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildICmp(b, predicate, l, r, temp_c_string(name));
}

build_fcmp :: (b: Llvm_Builder, predicate: Real_Predicate, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildFCmp(b, predicate, l, r, temp_c_string(name));
}

build_select :: (b: Llvm_Builder, condition: Llvm_Value, if_true: Llvm_Value, if_false: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildSelect(b, condition, if_true, if_false, temp_c_string(name));
}

build_alloca :: (b: Llvm_Builder, type: Llvm_Type, name := "") -> Llvm_Value {
    return C.BuildAlloca(b, type, temp_c_string(name));
}

build_load :: (b: Llvm_Builder, type: Llvm_Type, pointer: Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildLoad2(b, type, pointer, temp_c_string(name));
}

build_store :: (b: Llvm_Builder, value: Llvm_Value, pointer: Llvm_Value) -> Llvm_Value {
    return C.BuildStore(b, value, pointer);
}

build_gep :: (b: Llvm_Builder, type: Llvm_Type, pointer: Llvm_Value, indices: [] Llvm_Value, name := "") -> Llvm_Value {
    return C.BuildGEP2(b, type, pointer, indices.data, cast(u32) indices.count, temp_c_string(name));
}

build_global_string :: (b: Llvm_Builder, text: string, name := "") -> Llvm_Value {
    return C.BuildGlobalString(b, temp_c_string(text), temp_c_string(name));
}

build_phi :: (b: Llvm_Builder, type: Llvm_Type, name := "") -> Llvm_Value {
    return C.BuildPhi(b, type, temp_c_string(name));
}

add_incoming :: (phi: Llvm_Value, value: Llvm_Value, from: Llvm_Block) {
    v, f := value, from;
    C.AddIncoming(phi, *v, *f, 1);
}

// Calls a function defined or declared in the module.
build_call :: (b: Llvm_Builder, fn: Llvm_Value, args: [] Llvm_Value = .[], name := "") -> Llvm_Value {
    return C.BuildCall2(b, C.GlobalGetValueType(fn), fn, args.data, cast(u32) args.count, temp_c_string(name));
}

// Calls through a pointer, whose function type has to be spelled out.
build_call :: (b: Llvm_Builder, type: Llvm_Type, callee: Llvm_Value, args: [] Llvm_Value = .[], name := "") -> Llvm_Value {
    return C.BuildCall2(b, type, callee, args.data, cast(u32) args.count, temp_c_string(name));
}

build_trunc :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    return C.BuildTrunc(b, v, to, temp_c_string(name));
}

build_zext :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    return C.BuildZExt(b, v, to, temp_c_string(name));
}

build_sext :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    return C.BuildSExt(b, v, to, temp_c_string(name));
}

build_si_to_fp :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    return C.BuildSIToFP(b, v, to, temp_c_string(name));
}

build_ui_to_fp :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    return C.BuildUIToFP(b, v, to, temp_c_string(name));
}

build_fp_to_si :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    return C.BuildFPToSI(b, v, to, temp_c_string(name));
}

build_fp_to_ui :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    return C.BuildFPToUI(b, v, to, temp_c_string(name));
}

build_fp_ext :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    return C.BuildFPExt(b, v, to, temp_c_string(name));
}

build_fp_trunc :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    return C.BuildFPTrunc(b, v, to, temp_c_string(name));
}

build_bitcast :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    return C.BuildBitCast(b, v, to, temp_c_string(name));
}

build_ptr_to_int :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    return C.BuildPtrToInt(b, v, to, temp_c_string(name));
}

build_int_to_ptr :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    return C.BuildIntToPtr(b, v, to, temp_c_string(name));
}

// ---- Targets ---------------------------------------------------------------------------------------------------

// Sets up code generation for this machine. Needed before making a target machine or a JIT; safe to repeat.
init_native_target :: () {
    if native_ready return;
    native_ready = true;
    #if CPU == .X64 {
        C.InitializeX86TargetInfo();
        C.InitializeX86Target();
        C.InitializeX86TargetMC();
        C.InitializeX86AsmPrinter();
        C.InitializeX86AsmParser();
    } else #if CPU == .ARM64 {
        C.InitializeAArch64TargetInfo();
        C.InitializeAArch64Target();
        C.InitializeAArch64TargetMC();
        C.InitializeAArch64AsmPrinter();
        C.InitializeAArch64AsmParser();
    }
}

// Sets up all four compiled-in targets (X86, AArch64, ARM, WebAssembly), for cross-compiling. Using this procedure links
// all of them into your program, which adds about 15 MB. Safe to repeat.
init_all_targets :: () {
    if all_ready return;
    all_ready = true;
    native_ready = true;
    C.InitializeX86TargetInfo();
    C.InitializeX86Target();
    C.InitializeX86TargetMC();
    C.InitializeX86AsmPrinter();
    C.InitializeX86AsmParser();
    C.InitializeAArch64TargetInfo();
    C.InitializeAArch64Target();
    C.InitializeAArch64TargetMC();
    C.InitializeAArch64AsmPrinter();
    C.InitializeAArch64AsmParser();
    C.InitializeARMTargetInfo();
    C.InitializeARMTarget();
    C.InitializeARMTargetMC();
    C.InitializeARMAsmPrinter();
    C.InitializeARMAsmParser();
    C.InitializeWebAssemblyTargetInfo();
    C.InitializeWebAssemblyTarget();
    C.InitializeWebAssemblyTargetMC();
    C.InitializeWebAssemblyAsmPrinter();
    C.InitializeWebAssemblyAsmParser();
}

host_triple :: () -> string {
    return take_message(C.GetDefaultTargetTriple());
}

host_cpu :: () -> string {
    return take_message(C.GetHostCPUName());
}

host_cpu_features :: () -> string {
    return take_message(C.GetHostCPUFeatures());
}

// Makes a target machine. An empty `triple` means this machine, with its CPU and features unless you name others.
// Initialize the target first: init_native_target or init_all_targets.
target_machine_create :: (triple := "", cpu := "", features := "", opt := Code_Gen_Opt.CodeGenLevelDefault,
                          reloc := Reloc_Mode.RelocPIC, code_model := Code_Model.CodeModelDefault) -> Llvm_Target_Machine, error: string {
    use_host := triple.count == 0;
    t := ifx use_host then host_triple() else triple;
    machine_cpu := ifx use_host && !cpu.count then host_cpu() else cpu;
    machine_features := ifx use_host && !features.count then host_cpu_features() else features;
    target: C.TargetRef;
    message: *u8;
    failed := C.GetTargetFromTriple(temp_c_string(t), *target, *message);
    text := take_message(message);
    if failed return null, ifx text then text else tprint("no target for %", t);
    tm := C.CreateTargetMachine(target, temp_c_string(t), temp_c_string(machine_cpu), temp_c_string(machine_features), opt, reloc, code_model);
    if !tm return null, tprint("cannot make a target machine for %", t);
    return tm, "";
}

dispose :: (tm: Llvm_Target_Machine) {
    if tm C.DisposeTargetMachine(tm);
}

// Stamps the module with the machine's triple and data layout. Do this before optimizing or emitting.
configure_module :: (m: Llvm_Module, tm: Llvm_Target_Machine) {
    triple := C.GetTargetMachineTriple(tm);
    C.SetTarget(m, triple);
    C.DisposeMessage(triple);
    data := C.CreateTargetDataLayout(tm);
    layout := C.CopyStringRepOfTargetData(data);
    C.SetDataLayout(m, layout);
    C.DisposeMessage(layout);
    C.DisposeTargetData(data);
}

// Runs an optimization pipeline, in `opt -passes=` syntax: "default<O2>", "mem2reg,instcombine". `tm` may be null.
optimize :: (m: Llvm_Module, passes := "default<O2>", tm: Llvm_Target_Machine = null) -> error: string {
    options := C.CreatePassBuilderOptions();
    defer C.DisposePassBuilderOptions(options);
    return take_error(C.RunPasses(m, temp_c_string(passes), tm, options));
}

// Writes a native object file.
emit_object_file :: (tm: Llvm_Target_Machine, m: Llvm_Module, path: string) -> error: string {
    message: *u8;
    failed := C.TargetMachineEmitToFile(tm, m, temp_c_string(path), .ObjectFile, *message);
    text := take_message(message);
    return ifx failed then ifx text then text else tprint("cannot write %", path) else "";
}

// The object file's bytes, or assembly text with `assembly = true`, in temporary storage.
emit_to_memory :: (tm: Llvm_Target_Machine, m: Llvm_Module, assembly := false) -> [] u8, error: string {
    message: *u8;
    buffer: C.MemoryBufferRef;
    kind := ifx assembly then C.CodeGenFileType.AssemblyFile else .ObjectFile;
    failed := C.TargetMachineEmitToMemoryBuffer(tm, m, kind, *message, *buffer);
    text := take_message(message);
    if failed return .[], ifx text then text else "cannot emit code";
    return take_buffer(buffer), "";
}

// The names of the symbols in an object file, in temporary storage.
object_symbols :: (object: [] u8) -> [] string, error: string {
    buffer := C.CreateMemoryBufferWithMemoryRangeCopy(object.data, cast(u64) object.count, "object");
    defer C.DisposeMemoryBuffer(buffer);
    message: *u8;
    binary := C.CreateBinary(buffer, null, *message);
    text := take_message(message);
    if !binary return .[], ifx text then text else "not an object file";
    defer C.DisposeBinary(binary);
    it := C.ObjectFileCopySymbolIterator(binary);
    if !it return .[], "not an object file";
    defer C.DisposeSymbolIterator(it);
    names: [..] string;
    names.allocator = temp;
    while !C.ObjectFileIsSymbolIteratorAtEnd(binary, it) {
        array_add(*names, copy_temporary_string(to_string(C.GetSymbolName(it))));
        C.MoveToNextSymbol(it);
    }
    return names, "";
}

// ---- JIT -------------------------------------------------------------------------------------------------------

// An ORC LLJIT session. Build modules in `llvm_context` and hand them over with jit_add_module.
Llvm_Jit :: struct {
    handle: C.OrcLLJITRef;
    llvm_context: Llvm_Context; // owned by `safe_context`; do not dispose
    safe_context: C.OrcThreadSafeContextRef;
}

// Calls init_native_target for you.
jit_create :: () -> Llvm_Jit, error: string {
    init_native_target();
    jit: Llvm_Jit;
    error := take_error(C.OrcCreateLLJIT(*jit.handle, null));
    if error return .{}, error;
    jit.llvm_context = C.ContextCreate();
    jit.safe_context = C.OrcCreateNewThreadSafeContextFromLLVMContext(jit.llvm_context);
    return jit, "";
}

// Ends the session, which frees all code it compiled: procedures from jit_lookup stop being callable.
dispose :: (jit: *Llvm_Jit) {
    if !jit.handle return;
    // Disposal reports failures to run finalizers; there is nothing useful to do with one here.
    error := C.OrcDisposeLLJIT(jit.handle);
    if error C.ConsumeError(error);
    C.OrcDisposeThreadSafeContext(jit.safe_context);
    jit.* = .{};
}

// Hands over a module built in jit.llvm_context. `m` becomes null, on failure too. Nothing compiles until jit_lookup.
jit_add_module :: (jit: *Llvm_Jit, m: *Llvm_Module) -> error: string {
    safe := C.OrcCreateNewThreadSafeModule(m.*, jit.safe_context);
    m.* = null;
    // Despite what Orc.h suggests, this consumes the module on failure too: disposing it afterwards crashes.
    return take_error(C.OrcLLJITAddLLVMIRModule(jit.handle, C.OrcLLJITGetMainJITDylib(jit.handle), safe));
}

// Lets JIT-compiled code call `name`, resolving it to `address`. Use this for your own #c_call procedures, which the
// JIT cannot find by itself. Declare `name` in the module with add_function. libc is found without this.
jit_define_symbol :: (jit: *Llvm_Jit, name: string, address: *void) -> error: string {
    pair: C.OrcCSymbolMapPair;
    pair.Name = C.OrcLLJITMangleAndIntern(jit.handle, temp_c_string(name));
    pair.Sym.Address = cast(u64) address;
    pair.Sym.Flags.GenericFlags = xx (C.JITSymbolGenericFlags.JITSymbolGenericFlagsExported | .JITSymbolGenericFlagsCallable);
    unit := C.OrcAbsoluteSymbols(*pair, 1); // takes over the reference to pair.Name
    error := C.OrcJITDylibDefine(C.OrcLLJITGetMainJITDylib(jit.handle), unit);
    if error C.OrcDisposeMaterializationUnit(unit);
    return take_error(error);
}

jit_lookup_address :: (jit: *Llvm_Jit, name: string) -> u64, error: string {
    address: C.OrcExecutorAddress;
    error := take_error(C.OrcLLJITLookup(jit.handle, *address, temp_c_string(name)));
    return address, error;
}

// Compiles what it must and returns the function as a Jai procedure pointer:
//   Add :: #type (a: s32, b: s32) -> s32 #c_call;
//   add, error := jit_lookup(*jit, "add", Add);
jit_lookup :: (jit: *Llvm_Jit, name: string, $T: Type) -> T, error: string {
    address, error := jit_lookup_address(jit, name);
    if error return null, error;
    return cast(T) cast(*void) address, "";
}

// ---- Errors ----------------------------------------------------------------------------------------------------

// The text of an LLVMErrorRef, or "" for no error. Frees the error, so call it once.
take_error :: (error: C.ErrorRef) -> string {
    if !error return "";
    message := C.GetErrorMessage(error);
    text := copy_temporary_string(to_string(message));
    C.DisposeErrorMessage(message);
    return text;
}

// A copy of a string LLVM allocated, which is then disposed. Null gives "".
take_message :: (message: *u8) -> string {
    if !message return "";
    text := copy_temporary_string(to_string(message));
    C.DisposeMessage(message);
    return text;
}

#scope_file

native_ready, all_ready: bool;

take_buffer :: (buffer: C.MemoryBufferRef) -> [] u8 {
    if !buffer return .[];
    defer C.DisposeMemoryBuffer(buffer);
    count := cast(s64) C.GetBufferSize(buffer);
    bytes: [] u8;
    bytes.data = talloc(count);
    bytes.count = count;
    memcpy(bytes.data, C.GetBufferStart(buffer), count);
    return bytes;
}
