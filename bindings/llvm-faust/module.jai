// LLVM 23.1.3 for Jai: build IR, verify it, optimize it, emit object files, or JIT-compile it and call the result.
//
// ```jai
// Add :: #type (a: s32, b: s32) -> s32 #c_call;
//
// jit, error := llvm_jit_create();
// defer close(*jit);
// assert(error == "");
//
// ctx := jit.llvm_context;
// m := module_create(ctx, "demo");
// defer close(*m); // does nothing once the JIT has taken it
// b := builder_create(ctx);
// defer close(*b);
//
// i32 := int_type(ctx, 32);
// add := add_function(m, "add", function_type(i32, .[i32, i32]));
// position_at_end(b, append_block(ctx, add, "entry"));
// build_ret(b, build_add(b, function_param(add, 0), function_param(add, 1)));
//
// assert(verify_module(m) == "");
// assert(jit_add_module(*jit, *m) == "" && m == null);
// native_add := jit_lookup(*jit, "add", Add);
// assert(native_add(40, 2) == 42);
// ```
//
// Memory: LLVM allocates contexts, modules, builders, target machines and compiled code with its own C++ allocator, not
// `context.allocator`, and they stay until [close]. Bytes and lists returned to you come from `context.allocator`, so
// `,, temp` works, and you free them with `array_free`. Text for display (`print_ir`, names, every error) is temporary.
//
// Ownership: each handle has one owner. `close(*x)` frees it, nulls that variable, and is safe twice and on a null
// handle. It can only null the variable you pass, so don't keep a second copy of a handle to close later. A context owns
// its modules and frees them when closed, so close modules first; `defer` in creation order does this. [jit_add_module]
// and [link_modules] take a module by pointer and null your variable when they take it, so `defer close(*m)` stays
// correct. `jit.llvm_context` belongs to the JIT; [close] on it is refused.
//
// A null handle where one is needed fails clearly: an error string from procedures that return one, otherwise an assert
// naming the procedure. If you compile asserts out, those calls do nothing and return null.
//
// None of this runs at compile time: `#run` fails with an error saying so. LLVM's shared build aborts as it loads, so
// this binding has no `.so` and never loads one.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "llvm-faust/c";`, which is the module this
// one uses, so handles pass straight to it. It has LLVM's prefix dropped: LLVMBuildFreeze is `C.BuildFreeze`.

#scope_file
#import "Basic";

#load "raw.jai";
#load "jit_helpers.jai";
#scope_export

// The context in which types, constants and modules live. Not safe to share between threads. Get one from
// [llvm_context_create], or borrow `jit.llvm_context`.
Llvm_Context :: C.ContextRef;
// A unit of IR, from [module_create] or [parse_ir]. Release it with [close], unless [jit_add_module] or [link_modules]
// has taken it.
Llvm_Module :: C.ModuleRef;
// An IR type. Belongs to its context; never released.
Llvm_Type :: C.TypeRef;
// An IR value: a constant, function, parameter or instruction. Belongs to its module; never released.
Llvm_Value :: C.ValueRef;
// A basic block. Belongs to its function; never released.
Llvm_Block :: C.BasicBlockRef;
// An insertion point for new instructions, from [builder_create]. Release it with [close].
Llvm_Builder :: C.BuilderRef;
// Code generation settings for one target, from [llvm_target_machine_create]. Release it with [close].
Llvm_Target_Machine :: C.TargetMachineRef;
// An error from a raw C call. Turn it into text with [llvm_take_error].
Llvm_Error :: C.ErrorRef;

// How a global links against other modules. See LLVM's language reference for each.
Llvm_Linkage :: enum u32 {
    EXTERNAL :: 0;
    AVAILABLE_EXTERNALLY :: 1;
    LINK_ONCE_ANY :: 2;
    LINK_ONCE_ODR :: 3;
    LINK_ONCE_ODR_AUTO_HIDE :: 4;
    WEAK_ANY :: 5;
    WEAK_ODR :: 6;
    APPENDING :: 7;
    INTERNAL :: 8;
    PRIVATE :: 9;
    DLL_IMPORT :: 10;
    DLL_EXPORT :: 11;
    EXTERNAL_WEAK :: 12;
    GHOST :: 13;
    COMMON :: 14;
    LINKER_PRIVATE :: 15;
    LINKER_PRIVATE_WEAK :: 16;
}

// An integer comparison for [build_icmp]: `U` is unsigned, `S` signed.
Llvm_Int_Predicate :: enum u32 {
    EQ :: 32;
    NE :: 33;
    UGT :: 34;
    UGE :: 35;
    ULT :: 36;
    ULE :: 37;
    SGT :: 38;
    SGE :: 39;
    SLT :: 40;
    SLE :: 41;
}

// A float comparison for [build_fcmp]: `O` is false if either side is NaN, `U` is true. `ORD` and `UNO` test for NaN.
Llvm_Real_Predicate :: enum u32 {
    FALSE :: 0;
    OEQ :: 1;
    OGT :: 2;
    OGE :: 3;
    OLT :: 4;
    OLE :: 5;
    ONE :: 6;
    ORD :: 7;
    UNO :: 8;
    UEQ :: 9;
    UGT :: 10;
    UGE :: 11;
    ULT :: 12;
    ULE :: 13;
    UNE :: 14;
    TRUE :: 15;
}

// How hard the code generator works.
Llvm_Code_Gen_Opt :: enum u32 {
    NONE :: 0;
    LESS :: 1;
    DEFAULT :: 2;
    AGGRESSIVE :: 3;
}

// The kind of relocations generated code uses.
Llvm_Reloc_Mode :: enum u32 {
    DEFAULT :: 0;
    STATIC :: 1;
    PIC :: 2;
    DYNAMIC_NO_PIC :: 3;
    ROPI :: 4;
    RWPI :: 5;
    ROPI_RWPI :: 6;
}

// The size of program generated code assumes.
Llvm_Code_Model :: enum u32 {
    DEFAULT :: 0;
    JIT_DEFAULT :: 1;
    TINY :: 2;
    SMALL :: 3;
    KERNEL :: 4;
    MEDIUM :: 5;
    LARGE :: 6;
}

// LLVM's version.
//
// ```jai
// major, minor, patch := llvm_version();
// assert(major == 23 && minor == 1 && patch == 3);
// ```
llvm_version :: () -> major: int, minor: int, patch: int {
    if refused_at_compile_time("llvm_version") return 0, 0, 0;
    major, minor, patch: u32;
    C.GetVersion(*major, *minor, *patch);
    return major, minor, patch;
} @UseResult

// ---- Contexts and modules --------------------------------------------------------------------------------------

// Makes a context. Release it with [close], after everything built in it.
llvm_context_create :: () -> Llvm_Context {
    if refused_at_compile_time("llvm_context_create") return null;
    return C.ContextCreate();
} @Opens

// Frees a context and any modules still in it, and nulls `c`. Safe twice, and on null. Refuses a JIT's context with an
// assert, since it belongs to the JIT: use `close(*jit)`.
//
// ```jai
// c := llvm_context_create();
// close(*c);
// assert(c == null);
// close(*c);
// ```
close :: (c: *Llvm_Context) {
    if !c.* return;
    if C.ContextGetDiagnosticContext(c.*) == *jit_context_tag {
        c.* = null;
        assert(false, "llvm-faust.close: this context belongs to a Llvm_Jit; close the JIT instead");
        return;
    }
    C.ContextDispose(c.*);
    c.* = null;
}

// Makes an empty module in `c`. Release it with [close], unless [jit_add_module] or [link_modules] takes it.
module_create :: (c: Llvm_Context, name: string) -> Llvm_Module {
    if missing("module_create", c) return null;
    return C.ModuleCreateWithNameInContext(temp_c_string(name), c);
} @Opens

// Frees a module and nulls `m`. Safe twice, on null, and after a JIT or link has taken the module. Everything from the
// module, such as its functions, goes with it. Close it before its context.
//
// ```jai
// c := llvm_context_create();
// defer close(*c);
// m := module_create(c, "m");
// close(*m);
// assert(m == null);
// close(*m);
// ```
close :: (m: *Llvm_Module) {
    if !m.* return;
    C.DisposeModule(m.*);
    m.* = null;
}

// The textual IR of a module, in temporary storage.
print_ir :: (m: Llvm_Module) -> string {
    if missing("print_ir", m) return "";
    return llvm_take_message(C.PrintModuleToString(m));
} @UseResult

// The textual IR of a value, in temporary storage.
print_ir :: (v: Llvm_Value) -> string {
    if missing("print_ir", v) return "";
    return llvm_take_message(C.PrintValueToString(v));
} @UseResult

// The textual IR of a type, in temporary storage.
print_ir :: (t: Llvm_Type) -> string {
    if missing("print_ir", t) return "";
    return llvm_take_message(C.PrintTypeToString(t));
} @UseResult

// Checks a module. Returns the verifier's report, or "" if it's well formed.
verify_module :: (m: Llvm_Module) -> error: string {
    if !m return "llvm-faust.verify_module: this module is null: it was closed, or handed to a JIT or link";
    message: *u8;
    failed := C.VerifyModule(m, .ReturnStatusAction, *message);
    text := llvm_take_message(message);
    return ifx failed then ifx text then text else "invalid module" else "";
}

// True if the function is well formed. For the report, use [verify_module].
verify_function :: (fn: Llvm_Value) -> ok: bool {
    if missing("verify_function", fn) return false;
    return C.VerifyFunction(fn, .ReturnStatusAction) == 0;
} @UseResult

// Parses textual IR or bitcode into a new module. Release it with [close]. Returns null and the reason on failure.
//
// ```jai
// c := llvm_context_create();
// defer close(*c);
// m, error := parse_ir(c, "define i32 @seven() {\n  ret i32 7\n}\n");
// defer close(*m);
// assert(error == "" && module_function(m, "seven") != null);
//
// bad, bad_error := parse_ir(c, "define i32 @oops( {\n");
// assert(bad == null && bad_error != "");
// ```
parse_ir :: (c: Llvm_Context, source: string) -> Llvm_Module, error: string {
    if !c return null, "llvm-faust.parse_ir: this context is null: it was closed or never made";
    // ParseIRInContext takes the buffer over, on failure too.
    buffer := C.CreateMemoryBufferWithMemoryRangeCopy(source.data, cast(u64) source.count, "ir");
    m: Llvm_Module;
    message: *u8;
    failed := C.ParseIRInContext(c, buffer, *m, *message);
    text := llvm_take_message(message);
    if failed return null, ifx text then text else "cannot parse IR";
    return m, "";
} @Opens

// Bitcode for the module, from `context.allocator`; free it with `array_free`.
write_bitcode :: (m: Llvm_Module) -> [] u8 {
    if missing("write_bitcode", m) return .[];
    return take_buffer(C.WriteBitcodeToMemoryBuffer(m));
} @UseResult

// Moves everything in `source` into `dest`, and frees `source`. Once linking starts `source` is gone, so it's nulled even
// when linking fails, on a clashing definition for example: then `dest` may be half changed, so don't use it further.
// Values you held from `source` are no longer valid.
//
// Refused with `source` left yours to close: a null module, a module linked into itself, or modules from different
// contexts, which LLVM doesn't support.
//
// ```jai
// c := llvm_context_create();
// defer close(*c);
// a := parse_ir(c, "define i32 @one() {\n  ret i32 1\n}\n");
// defer close(*a);
// b := parse_ir(c, "define i32 @two() {\n  ret i32 2\n}\n");
// defer close(*b);
//
// assert(link_modules(a, *b) == "" && b == null);
// assert(module_function(a, "two") != null);
// ```
link_modules :: (dest: Llvm_Module, source: *Llvm_Module) -> error: string {
    if !dest return "llvm-faust.link_modules: `dest` is null: it was closed, or handed to a JIT or link";
    if !source.* return "llvm-faust.link_modules: `source` is null: it was closed, or handed to a JIT or link";
    if dest == source.* return "llvm-faust.link_modules: can't link a module into itself";
    c := C.GetModuleContext(dest);
    if c != C.GetModuleContext(source.*) return "llvm-faust.link_modules: these modules are in different contexts";

    // LLVM reports why to a context's handler, or else to stderr. Ask for it, and put back what was there.
    report: Link_Report;
    report.caller = *context;
    previous_handler := C.ContextGetDiagnosticHandler(c);
    previous_data := C.ContextGetDiagnosticContext(c);
    C.ContextSetDiagnosticHandler(c, link_diagnostic, *report);
    defer C.ContextSetDiagnosticHandler(c, previous_handler, previous_data);

    failed := C.LinkModules2(dest, source.*);
    source.* = null;
    if failed return ifx report.text then report.text else "llvm-faust.link_modules: LLVM refused to link these modules";
    return "";
}

// The function named `name` in the module, or null if there's none.
module_function :: (m: Llvm_Module, name: string) -> Llvm_Value {
    if missing("module_function", m) return null;
    return C.GetNamedFunction(m, temp_c_string(name));
} @UseResult

// ---- Types -----------------------------------------------------------------------------------------------------

// The void type.
void_type :: (c: Llvm_Context) -> Llvm_Type {
    if missing("void_type", c) return null;
    return C.VoidTypeInContext(c);
} @UseResult

// An integer type of `bits` bits, from 1 to 8388607.
int_type :: (c: Llvm_Context, bits: int) -> Llvm_Type {
    if missing("int_type", c) return null;
    if bits < 1 || bits > 8388607 {
        assert(false, "llvm-faust.int_type: bits must be from 1 to 8388607, not %", bits);
        return null;
    }
    return C.IntTypeInContext(c, cast(u32) bits);
} @UseResult

// The 1-bit integer type that comparisons give.
bool_type :: (c: Llvm_Context) -> Llvm_Type {
    if missing("bool_type", c) return null;
    return C.Int1TypeInContext(c);
} @UseResult

// The 32-bit float type.
float_type :: (c: Llvm_Context) -> Llvm_Type {
    if missing("float_type", c) return null;
    return C.FloatTypeInContext(c);
} @UseResult

// The 64-bit float type.
double_type :: (c: Llvm_Context) -> Llvm_Type {
    if missing("double_type", c) return null;
    return C.DoubleTypeInContext(c);
} @UseResult

// The opaque pointer type.
ptr_type :: (c: Llvm_Context, address_space := 0) -> Llvm_Type {
    if missing("ptr_type", c) return null;
    return C.PointerTypeInContext(c, cast(u32) address_space);
} @UseResult

// A function type.
function_type :: (return_type: Llvm_Type, params: [] Llvm_Type = .[], variadic := false) -> Llvm_Type {
    if missing("function_type", return_type) || missing_among("function_type", params) return null;
    return C.FunctionType(return_type, params.data, cast(u32) params.count, xx variadic);
} @UseResult

// A struct type with these fields, in order.
struct_type :: (c: Llvm_Context, fields: [] Llvm_Type, packed := false) -> Llvm_Type {
    if missing("struct_type", c) || missing_among("struct_type", fields) return null;
    return C.StructTypeInContext(c, fields.data, cast(u32) fields.count, xx packed);
} @UseResult

// An array type of `count` elements.
array_type :: (element: Llvm_Type, count: int) -> Llvm_Type {
    if missing("array_type", element) return null;
    return C.ArrayType2(element, cast(u64) count);
} @UseResult

// A vector type of `count` elements.
vector_type :: (element: Llvm_Type, count: int) -> Llvm_Type {
    if missing("vector_type", element) return null;
    return C.VectorType(element, cast(u32) count);
} @UseResult

// ---- Constants -------------------------------------------------------------------------------------------------

// An integer constant, sign-extended to the type's width.
const_int :: (type: Llvm_Type, value: s64) -> Llvm_Value {
    if missing("const_int", type) return null;
    return C.ConstInt(type, cast,no_check(u64) value, 1);
} @UseResult

// An integer constant, zero-extended to the type's width.
const_uint :: (type: Llvm_Type, value: u64) -> Llvm_Value {
    if missing("const_uint", type) return null;
    return C.ConstInt(type, value, 0);
} @UseResult

// A floating-point constant.
const_real :: (type: Llvm_Type, value: float64) -> Llvm_Value {
    if missing("const_real", type) return null;
    return C.ConstReal(type, value);
} @UseResult

// The zero value of a type.
const_null :: (type: Llvm_Type) -> Llvm_Value {
    if missing("const_null", type) return null;
    return C.ConstNull(type);
} @UseResult

// A constant array of bytes holding `text`.
const_string :: (c: Llvm_Context, text: string, null_terminate := true) -> Llvm_Value {
    if missing("const_string", c) return null;
    return C.ConstStringInContext2(c, text.data, cast(u64) text.count, xx !null_terminate);
} @UseResult

// ---- Functions and blocks --------------------------------------------------------------------------------------

// Adds a function to a module: a declaration, until it gets a block. Use a declaration to call libc, or a symbol from
// [jit_define_symbol].
add_function :: (m: Llvm_Module, name: string, type: Llvm_Type) -> Llvm_Value {
    if missing("add_function", m, type) return null;
    return C.AddFunction(m, temp_c_string(name), type);
}

// Parameter `index` of a function, counting from 0. Asserts if `fn` isn't a function or has no such parameter.
function_param :: (fn: Llvm_Value, index: int) -> Llvm_Value {
    if missing("function_param", fn) || not_a_function("function_param", fn) return null;
    count := cast(int) C.CountParams(fn);
    if index < 0 || index >= count {
        assert(false, "llvm-faust.function_param: index % is outside this function's % parameters", index, count);
        return null;
    }
    return C.GetParam(fn, cast(u32) index);
} @UseResult

// How many parameters a function has.
function_param_count :: (fn: Llvm_Value) -> int {
    if missing("function_param_count", fn) || not_a_function("function_param_count", fn) return 0;
    return C.CountParams(fn);
} @UseResult

// Sets how a function or global links.
set_linkage :: (global: Llvm_Value, linkage: Llvm_Linkage) {
    if missing("set_linkage", global) return;
    C.SetLinkage(global, cast(C.Linkage) cast(u32) linkage);
}

// Renames a value.
set_name :: (value: Llvm_Value, name: string) {
    if missing("set_name", value) return;
    C.SetValueName2(value, name.data, cast(u64) name.count);
}

// A value's name, in temporary storage.
get_name :: (value: Llvm_Value) -> string {
    if missing("get_name", value) return "";
    count: u64;
    data := C.GetValueName2(value, *count);
    return copy_temporary_string(to_string(data, cast(s64) count));
} @UseResult

// Adds a basic block to the end of a function.
append_block :: (c: Llvm_Context, fn: Llvm_Value, name := "") -> Llvm_Block {
    if missing("append_block", c, fn) || not_a_function("append_block", fn) return null;
    return C.AppendBasicBlockInContext(c, fn, temp_c_string(name));
}

// ---- IR builder ------------------------------------------------------------------------------------------------

// Makes a builder for inserting instructions. Release it with [close]. Point it somewhere with [position_at_end].
builder_create :: (c: Llvm_Context) -> Llvm_Builder {
    if missing("builder_create", c) return null;
    return C.CreateBuilderInContext(c);
} @Opens

// Frees a builder and nulls `b`. Safe twice, and on null. What it built stays.
//
// ```jai
// c := llvm_context_create();
// defer close(*c);
// b := builder_create(c);
// close(*b);
// assert(b == null);
// close(*b);
// ```
close :: (b: *Llvm_Builder) {
    if !b.* return;
    C.DisposeBuilder(b.*);
    b.* = null;
}

// Makes new instructions go at the end of `block`.
position_at_end :: (b: Llvm_Builder, block: Llvm_Block) {
    if missing("position_at_end", b, block) return;
    C.PositionBuilderAtEnd(b, block);
}

// The block new instructions are going into, or null if the builder hasn't been positioned.
insert_block :: (b: Llvm_Builder) -> Llvm_Block {
    if missing("insert_block", b) return null;
    return C.GetInsertBlock(b);
} @UseResult

// Returns `v` from the function.
build_ret :: (b: Llvm_Builder, v: Llvm_Value) -> Llvm_Value {
    if missing("build_ret", b, v) return null;
    return C.BuildRet(b, v);
}

// Returns nothing from a void function.
build_ret :: (b: Llvm_Builder) -> Llvm_Value {
    if missing("build_ret", b) return null;
    return C.BuildRetVoid(b);
}

// Jumps to `dest`.
build_br :: (b: Llvm_Builder, dest: Llvm_Block) -> Llvm_Value {
    if missing("build_br", b, dest) return null;
    return C.BuildBr(b, dest);
}

// Jumps to `then_block` if the 1-bit `condition` is true, and otherwise to `else_block`.
build_cond_br :: (b: Llvm_Builder, condition: Llvm_Value, then_block: Llvm_Block, else_block: Llvm_Block) -> Llvm_Value {
    if missing("build_cond_br", b, condition, then_block, else_block) return null;
    return C.BuildCondBr(b, condition, then_block, else_block);
}

// Marks a point control can't reach.
build_unreachable :: (b: Llvm_Builder) -> Llvm_Value {
    if missing("build_unreachable", b) return null;
    return C.BuildUnreachable(b);
}

// Adds integers; wraps on overflow.
build_add :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_add", b, l, r) return null;
    return C.BuildAdd(b, l, r, temp_c_string(name));
}

// Subtracts integers; wraps on overflow.
build_sub :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_sub", b, l, r) return null;
    return C.BuildSub(b, l, r, temp_c_string(name));
}

// Multiplies integers; wraps on overflow.
build_mul :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_mul", b, l, r) return null;
    return C.BuildMul(b, l, r, temp_c_string(name));
}

// Divides signed integers.
build_sdiv :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_sdiv", b, l, r) return null;
    return C.BuildSDiv(b, l, r, temp_c_string(name));
}

// Divides unsigned integers.
build_udiv :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_udiv", b, l, r) return null;
    return C.BuildUDiv(b, l, r, temp_c_string(name));
}

// The remainder of signed division.
build_srem :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_srem", b, l, r) return null;
    return C.BuildSRem(b, l, r, temp_c_string(name));
}

// The remainder of unsigned division.
build_urem :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_urem", b, l, r) return null;
    return C.BuildURem(b, l, r, temp_c_string(name));
}

// Bitwise and.
build_and :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_and", b, l, r) return null;
    return C.BuildAnd(b, l, r, temp_c_string(name));
}

// Bitwise or.
build_or :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_or", b, l, r) return null;
    return C.BuildOr(b, l, r, temp_c_string(name));
}

// Bitwise exclusive or.
build_xor :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_xor", b, l, r) return null;
    return C.BuildXor(b, l, r, temp_c_string(name));
}

// Shifts left.
build_shl :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_shl", b, l, r) return null;
    return C.BuildShl(b, l, r, temp_c_string(name));
}

// Shifts right, filling with zeros.
build_lshr :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_lshr", b, l, r) return null;
    return C.BuildLShr(b, l, r, temp_c_string(name));
}

// Shifts right, filling with the sign bit.
build_ashr :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_ashr", b, l, r) return null;
    return C.BuildAShr(b, l, r, temp_c_string(name));
}

// Negates an integer.
build_neg :: (b: Llvm_Builder, v: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_neg", b, v) return null;
    return C.BuildNeg(b, v, temp_c_string(name));
}

// Flips every bit.
build_not :: (b: Llvm_Builder, v: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_not", b, v) return null;
    return C.BuildNot(b, v, temp_c_string(name));
}

// Adds floats.
build_fadd :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_fadd", b, l, r) return null;
    return C.BuildFAdd(b, l, r, temp_c_string(name));
}

// Subtracts floats.
build_fsub :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_fsub", b, l, r) return null;
    return C.BuildFSub(b, l, r, temp_c_string(name));
}

// Multiplies floats.
build_fmul :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_fmul", b, l, r) return null;
    return C.BuildFMul(b, l, r, temp_c_string(name));
}

// Divides floats.
build_fdiv :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_fdiv", b, l, r) return null;
    return C.BuildFDiv(b, l, r, temp_c_string(name));
}

// The remainder of float division.
build_frem :: (b: Llvm_Builder, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_frem", b, l, r) return null;
    return C.BuildFRem(b, l, r, temp_c_string(name));
}

// Negates a float.
build_fneg :: (b: Llvm_Builder, v: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_fneg", b, v) return null;
    return C.BuildFNeg(b, v, temp_c_string(name));
}

// Compares integers, giving a 1-bit result.
build_icmp :: (b: Llvm_Builder, predicate: Llvm_Int_Predicate, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_icmp", b, l, r) return null;
    return C.BuildICmp(b, cast(C.IntPredicate) cast(u32) predicate, l, r, temp_c_string(name));
}

// Compares floats, giving a 1-bit result.
build_fcmp :: (b: Llvm_Builder, predicate: Llvm_Real_Predicate, l: Llvm_Value, r: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_fcmp", b, l, r) return null;
    return C.BuildFCmp(b, cast(C.RealPredicate) cast(u32) predicate, l, r, temp_c_string(name));
}

// Picks `if_true` or `if_false` by a 1-bit condition, without a branch.
build_select :: (b: Llvm_Builder, condition: Llvm_Value, if_true: Llvm_Value, if_false: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_select", b, condition, if_true, if_false) return null;
    return C.BuildSelect(b, condition, if_true, if_false, temp_c_string(name));
}

// Reserves stack space for a value of `type`, giving a pointer to it.
build_alloca :: (b: Llvm_Builder, type: Llvm_Type, name := "") -> Llvm_Value {
    if missing("build_alloca", b, type) return null;
    return C.BuildAlloca(b, type, temp_c_string(name));
}

// Reads a value of `type` through a pointer.
build_load :: (b: Llvm_Builder, type: Llvm_Type, pointer: Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_load", b, type, pointer) return null;
    return C.BuildLoad2(b, type, pointer, temp_c_string(name));
}

// Writes a value through a pointer.
build_store :: (b: Llvm_Builder, value: Llvm_Value, pointer: Llvm_Value) -> Llvm_Value {
    if missing("build_store", b, value, pointer) return null;
    return C.BuildStore(b, value, pointer);
}

// Computes the address of an element within a value of `type`.
build_gep :: (b: Llvm_Builder, type: Llvm_Type, pointer: Llvm_Value, indices: [] Llvm_Value, name := "") -> Llvm_Value {
    if missing("build_gep", b, type, pointer) || missing_among("build_gep", indices) return null;
    return C.BuildGEP2(b, type, pointer, indices.data, cast(u32) indices.count, temp_c_string(name));
}

// Adds a global holding `text` to the current module, giving a pointer to it. The builder must be positioned first, since
// that's how it finds the module.
build_global_string :: (b: Llvm_Builder, text: string, name := "") -> Llvm_Value {
    if missing("build_global_string", b) return null;
    if !C.GetInsertBlock(b) {
        assert(false, "llvm-faust.build_global_string: position the builder first, with position_at_end");
        return null;
    }
    return C.BuildGlobalString(b, temp_c_string(text), temp_c_string(name));
}

// Makes a phi node of `type`. Give it its sources with [add_incoming].
build_phi :: (b: Llvm_Builder, type: Llvm_Type, name := "") -> Llvm_Value {
    if missing("build_phi", b, type) return null;
    return C.BuildPhi(b, type, temp_c_string(name));
}

// Says that a phi node takes `value` when arriving from the block `from`.
add_incoming :: (phi: Llvm_Value, value: Llvm_Value, from: Llvm_Block) {
    if missing("add_incoming", phi, value, from) return;
    v, f := value, from;
    C.AddIncoming(phi, *v, *f, 1);
}

// Calls a function defined or declared in the module. Asserts if `fn` isn't one.
build_call :: (b: Llvm_Builder, fn: Llvm_Value, args: [] Llvm_Value = .[], name := "") -> Llvm_Value {
    if missing("build_call", b, fn) || missing_among("build_call", args) || not_a_function("build_call", fn) return null;
    return C.BuildCall2(b, C.GlobalGetValueType(fn), fn, args.data, cast(u32) args.count, temp_c_string(name));
}

// Calls through a pointer, whose function type has to be spelled out.
build_call :: (b: Llvm_Builder, type: Llvm_Type, callee: Llvm_Value, args: [] Llvm_Value = .[], name := "") -> Llvm_Value {
    if missing("build_call", b, type, callee) || missing_among("build_call", args) return null;
    return C.BuildCall2(b, type, callee, args.data, cast(u32) args.count, temp_c_string(name));
}

// Narrows an integer, dropping high bits.
build_trunc :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    if missing("build_trunc", b, v, to) return null;
    return C.BuildTrunc(b, v, to, temp_c_string(name));
}

// Widens an unsigned integer.
build_zext :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    if missing("build_zext", b, v, to) return null;
    return C.BuildZExt(b, v, to, temp_c_string(name));
}

// Widens a signed integer.
build_sext :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    if missing("build_sext", b, v, to) return null;
    return C.BuildSExt(b, v, to, temp_c_string(name));
}

// Converts a signed integer to a float.
build_si_to_fp :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    if missing("build_si_to_fp", b, v, to) return null;
    return C.BuildSIToFP(b, v, to, temp_c_string(name));
}

// Converts an unsigned integer to a float.
build_ui_to_fp :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    if missing("build_ui_to_fp", b, v, to) return null;
    return C.BuildUIToFP(b, v, to, temp_c_string(name));
}

// Converts a float to a signed integer.
build_fp_to_si :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    if missing("build_fp_to_si", b, v, to) return null;
    return C.BuildFPToSI(b, v, to, temp_c_string(name));
}

// Converts a float to an unsigned integer.
build_fp_to_ui :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    if missing("build_fp_to_ui", b, v, to) return null;
    return C.BuildFPToUI(b, v, to, temp_c_string(name));
}

// Widens a float.
build_fp_ext :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    if missing("build_fp_ext", b, v, to) return null;
    return C.BuildFPExt(b, v, to, temp_c_string(name));
}

// Narrows a float.
build_fp_trunc :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    if missing("build_fp_trunc", b, v, to) return null;
    return C.BuildFPTrunc(b, v, to, temp_c_string(name));
}

// Reinterprets the bits as another type of the same size.
build_bitcast :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    if missing("build_bitcast", b, v, to) return null;
    return C.BuildBitCast(b, v, to, temp_c_string(name));
}

// Converts a pointer to an integer.
build_ptr_to_int :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    if missing("build_ptr_to_int", b, v, to) return null;
    return C.BuildPtrToInt(b, v, to, temp_c_string(name));
}

// Converts an integer to a pointer.
build_int_to_ptr :: (b: Llvm_Builder, v: Llvm_Value, to: Llvm_Type, name := "") -> Llvm_Value {
    if missing("build_int_to_ptr", b, v, to) return null;
    return C.BuildIntToPtr(b, v, to, temp_c_string(name));
}

// ---- Targets ---------------------------------------------------------------------------------------------------

// Sets up code generation for this machine. Needed before making a target machine; [llvm_jit_create] does it for you.
// Safe to repeat.
llvm_init_native_target :: () {
    if refused_at_compile_time("llvm_init_native_target") return;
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
llvm_init_all_targets :: () {
    if refused_at_compile_time("llvm_init_all_targets") return;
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

// This machine's target triple, in temporary storage.
llvm_host_triple :: () -> string {
    if refused_at_compile_time("llvm_host_triple") return "";
    return llvm_take_message(C.GetDefaultTargetTriple());
} @UseResult

// This machine's CPU name, in temporary storage.
llvm_host_cpu :: () -> string {
    if refused_at_compile_time("llvm_host_cpu") return "";
    return llvm_take_message(C.GetHostCPUName());
} @UseResult

// This machine's CPU features, in temporary storage.
llvm_host_cpu_features :: () -> string {
    if refused_at_compile_time("llvm_host_cpu_features") return "";
    return llvm_take_message(C.GetHostCPUFeatures());
} @UseResult

// Makes a target machine. An empty `triple` means this machine, with its CPU and features unless you name others.
// Initialize the target first, with [llvm_init_native_target] or [llvm_init_all_targets]; otherwise this fails. Release
// the result with [close], which is safe when this fails too.
//
// ```jai
// llvm_init_native_target();
// tm, error := llvm_target_machine_create();
// defer close(*tm);
// assert(error == "" && tm != null);
//
// bad, unknown := llvm_target_machine_create("not-a-real-target");
// assert(bad == null && unknown != "");
// ```
llvm_target_machine_create :: (triple := "", cpu := "", features := "", opt := Llvm_Code_Gen_Opt.DEFAULT,
                               reloc := Llvm_Reloc_Mode.PIC, code_model := Llvm_Code_Model.DEFAULT) -> Llvm_Target_Machine, error: string {
    if refused_at_compile_time("llvm_target_machine_create") return null, "llvm-faust.llvm_target_machine_create: LLVM can't run at compile time";
    use_host := triple.count == 0;
    t := ifx use_host then llvm_host_triple() else triple;
    machine_cpu := ifx use_host && !cpu.count then llvm_host_cpu() else cpu;
    machine_features := ifx use_host && !features.count then llvm_host_cpu_features() else features;
    target: C.TargetRef;
    message: *u8;
    failed := C.GetTargetFromTriple(temp_c_string(t), *target, *message);
    text := llvm_take_message(message);
    if failed return null, ifx text then text else tprint("no target for %", t);
    tm := C.CreateTargetMachine(target, temp_c_string(t), temp_c_string(machine_cpu), temp_c_string(machine_features),
                                cast(C.CodeGenOptLevel) cast(u32) opt, cast(C.RelocMode) cast(u32) reloc, cast(C.CodeModel) cast(u32) code_model);
    if !tm return null, tprint("cannot make a target machine for %", t);
    return tm, "";
} @Opens

// Frees a target machine and nulls `tm`. Safe twice, and on null.
close :: (tm: *Llvm_Target_Machine) {
    if !tm.* return;
    C.DisposeTargetMachine(tm.*);
    tm.* = null;
}

// Stamps the module with the machine's triple and data layout. Do this before optimizing or emitting.
configure_module :: (m: Llvm_Module, tm: Llvm_Target_Machine) {
    if missing("configure_module", m, tm) return;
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
    if !m return "llvm-faust.optimize: this module is null: it was closed, or handed to a JIT or link";
    options := C.CreatePassBuilderOptions();
    defer C.DisposePassBuilderOptions(options);
    return llvm_take_error(C.RunPasses(m, temp_c_string(passes), tm, options));
}

// Writes a native object file.
emit_object_file :: (tm: Llvm_Target_Machine, m: Llvm_Module, path: string) -> error: string {
    if !tm return "llvm-faust.emit_object_file: this target machine is null: it was closed or never made";
    if !m return "llvm-faust.emit_object_file: this module is null: it was closed, or handed to a JIT or link";
    message: *u8;
    failed := C.TargetMachineEmitToFile(tm, m, temp_c_string(path), .ObjectFile, *message);
    text := llvm_take_message(message);
    return ifx failed then ifx text then text else tprint("cannot write %", path) else "";
}

// The object file's bytes, or assembly text with `assembly = true`, from `context.allocator`; free them with `array_free`.
emit_to_memory :: (tm: Llvm_Target_Machine, m: Llvm_Module, assembly := false) -> [] u8, error: string {
    if !tm return .[], "llvm-faust.emit_to_memory: this target machine is null: it was closed or never made";
    if !m return .[], "llvm-faust.emit_to_memory: this module is null: it was closed, or handed to a JIT or link";
    message: *u8;
    buffer: C.MemoryBufferRef;
    kind := ifx assembly then C.CodeGenFileType.AssemblyFile else .ObjectFile;
    failed := C.TargetMachineEmitToMemoryBuffer(tm, m, kind, *message, *buffer);
    text := llvm_take_message(message);
    if failed return .[], ifx text then text else "cannot emit code";
    return take_buffer(buffer), "";
}

// The names of the symbols in an object file. The list and its strings are one block from `context.allocator`; free it
// with `array_free`.
object_symbols :: (object: [] u8) -> [] string, error: string {
    buffer := C.CreateMemoryBufferWithMemoryRangeCopy(object.data, cast(u64) object.count, "object");
    defer C.DisposeMemoryBuffer(buffer);
    message: *u8;
    binary := C.CreateBinary(buffer, null, *message);
    text := llvm_take_message(message);
    if !binary return .[], ifx text then text else "not an object file";
    defer C.DisposeBinary(binary);
    iterator := C.ObjectFileCopySymbolIterator(binary);
    if !iterator return .[], "not an object file";
    defer C.DisposeSymbolIterator(iterator);

    names: [..] string;
    names.allocator = temp;
    bytes := 0;
    while !C.ObjectFileIsSymbolIteratorAtEnd(binary, iterator) {
        name := copy_temporary_string(to_string(C.GetSymbolName(iterator)));
        array_add(*names, name);
        bytes += name.count;
        C.MoveToNextSymbol(iterator);
    }
    if !names.count return .[], "";

    result: [] string;
    result.count = names.count;
    result.data = alloc(names.count * size_of(string) + bytes);
    cursor := cast(*u8) (result.data + names.count);
    for names {
        memcpy(cursor, it.data, it.count);
        result[it_index] = .{ it.count, cursor };
        cursor += it.count;
    }
    return result, "";
}

// ---- JIT -------------------------------------------------------------------------------------------------------

// An ORC LLJIT session. Build modules in `llvm_context` and hand them over with [jit_add_module].
Llvm_Jit :: struct {
    handle: C.OrcLLJITRef;
    llvm_context: Llvm_Context; // Borrow it for building modules. It's the JIT's: `close(*jit)` frees it, with any modules still in it.
    safe_context: C.OrcThreadSafeContextRef;
}

// Starts a JIT, calling [llvm_init_native_target] for you. Release it with [close], which is safe when this fails too.
llvm_jit_create :: () -> Llvm_Jit, error: string {
    if refused_at_compile_time("llvm_jit_create") return .{}, "llvm-faust.llvm_jit_create: LLVM can't run at compile time";
    llvm_init_native_target();
    jit: Llvm_Jit;
    error := llvm_take_error(C.OrcCreateLLJIT(*jit.handle, null));
    if error return .{}, error;
    jit.llvm_context = C.ContextCreate();
    C.ContextSetDiagnosticHandler(jit.llvm_context, null, *jit_context_tag);
    jit.safe_context = C.OrcCreateNewThreadSafeContextFromLLVMContext(jit.llvm_context);
    error = add_runtime_helpers(jit);
    if error { close(*jit); return .{}, error; }
    return jit, "";
} @Opens

// Ends the session and nulls it, which frees all code it compiled, so procedures from [jit_lookup] stop being callable.
// Also frees its context, with any modules still in it, so close those first. Safe twice, and on a zero or failed value.
//
// ```jai
// jit := llvm_jit_create();
// close(*jit);
// assert(jit.handle == null);
// close(*jit);
// ```
close :: (jit: *Llvm_Jit) {
    if !jit.handle return;
    // Disposal reports failures to run finalizers; there is nothing useful to do with one here.
    error := C.OrcDisposeLLJIT(jit.handle);
    if error C.ConsumeError(error);
    C.OrcDisposeThreadSafeContext(jit.safe_context);
    jit.* = .{};
}

// Hands over a module built in `jit.llvm_context`. Nothing compiles until [jit_lookup].
//
// Once the JIT is asked, `m` is the JIT's and is nulled, even if this then fails, on a clashing definition for example.
// Refused with `m` left yours to close: a closed JIT, a null module, or a module from another context, which the JIT's
// lock wouldn't protect and which could be freed under it.
jit_add_module :: (jit: *Llvm_Jit, m: *Llvm_Module) -> error: string {
    if !jit.handle return "llvm-faust.jit_add_module: this JIT isn't open; get one from llvm_jit_create";
    if !m.* return "llvm-faust.jit_add_module: this module is null: it was closed, or handed to a JIT or link";
    if C.GetModuleContext(m.*) != jit.llvm_context return "llvm-faust.jit_add_module: build the module in jit.llvm_context";
    safe := C.OrcCreateNewThreadSafeModule(m.*, jit.safe_context);
    m.* = null;
    // Despite what Orc.h suggests, this consumes the module on failure too: disposing it afterwards crashes.
    return llvm_take_error(C.OrcLLJITAddLLVMIRModule(jit.handle, C.OrcLLJITGetMainJITDylib(jit.handle), safe));
}

// Lets JIT-compiled code call `name`, resolving it to `address`. Use this for your own #c_call procedures, which the
// JIT cannot find by itself. Declare `name` in the module with [add_function]. libc is found without this.
//
// On Linux the system can't look through compiled code, only LLVM's own copy of GCC's runtime can. So if `address` is C++ of
// yours, catch what it throws before it returns: an exception that has to pass through compiled code ends the program. From
// a procedure that compiled code called, `backtrace` shows nothing above that code, and `pthread_exit` ends the thread
// without visiting the frames above it.
jit_define_symbol :: (jit: *Llvm_Jit, name: string, address: *void) -> error: string {
    if !jit.handle return "llvm-faust.jit_define_symbol: this JIT isn't open; get one from llvm_jit_create";
    if !address return tprint("llvm-faust.jit_define_symbol: the address of % is null", name);
    pair: C.OrcCSymbolMapPair;
    pair.Name = C.OrcLLJITMangleAndIntern(jit.handle, temp_c_string(name));
    pair.Sym.Address = cast(u64) address;
    pair.Sym.Flags.GenericFlags = xx (C.JITSymbolGenericFlags.JITSymbolGenericFlagsExported | .JITSymbolGenericFlagsCallable);
    unit := C.OrcAbsoluteSymbols(*pair, 1); // takes over the reference to pair.Name
    error := C.OrcJITDylibDefine(C.OrcLLJITGetMainJITDylib(jit.handle), unit);
    if error C.OrcDisposeMaterializationUnit(unit);
    return llvm_take_error(error);
}

// Compiles what it must and returns the address of `name`. Prefer [jit_lookup]. Valid until the JIT closes.
jit_lookup_address :: (jit: *Llvm_Jit, name: string) -> address: u64, error: string {
    if !jit.handle return 0, "llvm-faust.jit_lookup: this JIT isn't open; get one from llvm_jit_create";
    address: C.OrcExecutorAddress;
    error := llvm_take_error(C.OrcLLJITLookup(jit.handle, *address, temp_c_string(name)));
    return address, error;
}

// Compiles what it must and returns the function as a Jai procedure pointer of type `T`, which must be `#c_call`. It's
// callable until the JIT closes. Returns null and the reason if `name` isn't there.
//
// ```jai
// Seven :: #type () -> s32 #c_call;
//
// jit := llvm_jit_create();
// defer close(*jit);
// m := parse_ir(jit.llvm_context, "define i32 @seven() {\n  ret i32 7\n}\n");
// assert(jit_add_module(*jit, *m) == "");
//
// seven, error := jit_lookup(*jit, "seven", Seven);
// assert(error == "" && seven() == 7);
//
// missing, missing_error := jit_lookup(*jit, "eight", Seven);
// assert(missing == null && missing_error != "");
// ```
jit_lookup :: (jit: *Llvm_Jit, name: string, $T: Type) -> T, error: string
#modify {
    info := cast(*Type_Info) T;
    if info.type == .PROCEDURE && ((cast(*Type_Info_Procedure) info).procedure_flags & .IS_C_CALL) return true;
    return false, tprint("llvm-faust.jit_lookup: T must be a #c_call procedure type, such as `#type (a: s32) -> s32 #c_call`, not %", T);
}

{
    address, error := jit_lookup_address(jit, name);
    if error return null, error;
    return cast(T) cast(*void) address, "";
}

// ---- Errors ----------------------------------------------------------------------------------------------------

// Advanced, for raw C calls. The text of an error, in temporary storage, or "" for no error. Frees the error, so call it
// once.
llvm_take_error :: (error: Llvm_Error) -> string {
    if !error return "";
    message := C.GetErrorMessage(error);
    text := copy_temporary_string(to_string(message));
    C.DisposeErrorMessage(message);
    return text;
}

// Advanced, for raw C calls. A temporary copy of a string LLVM allocated, which is then disposed. Null gives "".
llvm_take_message :: (message: *u8) -> string {
    if !message return "";
    text := copy_temporary_string(to_string(message));
    C.DisposeMessage(message);
    return text;
}

#scope_file

native_ready, all_ready: bool;

// Its address marks a JIT's context, in the one slot LLVM keeps per context that nothing else here uses for long, so
// that closing one by mistake is caught with no list to keep.
jit_context_tag: u8;

// For procedures with no error to return: says what's wrong through an assert. If that returns, the caller returns null.
missing :: (caller: string, handles: ..*void) -> bool {
    for handles {
        if it continue;
        assert(false, "llvm-faust.%: argument % is null: it was closed, handed to a JIT or link, or never set", caller, it_index + 1);
        return true;
    }
    return false;
}

missing_among :: (caller: string, items: [] $T) -> bool {
    for items {
        if it continue;
        assert(false, "llvm-faust.%: item % of the list is null", caller, it_index);
        return true;
    }
    return false;
}

not_a_function :: (caller: string, fn: Llvm_Value) -> bool {
    if C.IsAFunction(fn) return false;
    assert(false, "llvm-faust.%: this value isn't a function", caller);
    return true;
}

// The compiler's own error here would only name a C symbol, so say why. Everything else needs a handle from one of the
// procedures that calls this, and fails as `missing` without one.
refused_at_compile_time :: (caller: string) -> bool {
    if #compile_time {
        assert(false, "llvm-faust.%: LLVM can't run at compile time, in #run. Its shared build aborts as it loads, so this binding has none. Call this from your compiled program.", caller);
        return true;
    }
    return false;
}

Link_Report :: struct {
    caller: *#Context;
    text: string;
}

// Runs during LinkModules2. Errors go back to the caller of link_modules. Warnings don't fail anything, and go to stderr
// as they would with no handler here.
link_diagnostic :: (info: C.DiagnosticInfoRef, data: *void) #c_call {
    report := cast(*Link_Report) data;
    push_context report.caller.* {
        text := llvm_take_message(C.GetDiagInfoDescription(info));
        severity := C.GetDiagInfoSeverity(info);
        if severity == .DSError {
            report.text = ifx report.text then tprint("%\n%", report.text, text) else text;
        } else if severity == .DSWarning {
            print("warning: %\n", text, to_standard_error = true);
        }
    }
}

take_buffer :: (buffer: C.MemoryBufferRef) -> [] u8 {
    if !buffer return .[];
    defer C.DisposeMemoryBuffer(buffer);
    count := cast(s64) C.GetBufferSize(buffer);
    if !count return .[];
    bytes: [] u8;
    bytes.data = alloc(count);
    bytes.count = count;
    memcpy(bytes.data, C.GetBufferStart(buffer), count);
    return bytes;
}
