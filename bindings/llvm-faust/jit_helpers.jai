// What code that the JIT compiles can call of GCC's runtime. On Linux only. Windows' runtime has none of these, and nobody has tried which of them macOS has. Loaded by module.jai. See c/runtime_helpers.jai.
#scope_file
#import "Basic";

#scope_module

// What compiled code can't find anywhere else. A name is looked for in the program's own modules and what jit_define_symbol was given first, at any time, as this all goes into
// the library of the JIT that's searched after those, where it also looks into the running program.
add_runtime_helpers :: (jit: Llvm_Jit) -> error: string {
    #if OS == .LINUX {
        library := C.OrcExecutionSessionGetJITDylibByName(C.OrcLLJITGetExecutionSession(jit.handle), "<Process Symbols>");
        if !library return "llvm-faust.llvm_jit_create: this LLVM's JIT has no library for the running program's symbols";
        C.OrcJITDylibAddGenerator(library, C.OrcCreateCustomCAPIDefinitionGenerator(find_runtime_helpers, null, null));
        // The unwinder has to be the archive's, also in a program that has the system's: only the archive's is told about compiled code.
        for name: string.["_Unwind_Resume", "__gcc_personality_v0"] {
            error := llvm_take_error(define_address(library, C.OrcLLJITMangleAndIntern(jit.handle, name.data), C.runtime_helper(name)));
            if error return error;
        }
        #if CPU == .X64 {
            // In the JIT's own context, whose lock keeps two threads from compiling at the same time. It's compiled when something asks for one of them.
            m, error := parse_ir(jit.llvm_context, HELPERS_IR);
            if error return error;
            error = llvm_take_error(C.OrcLLJITAddLLVMIRModule(jit.handle, library, C.OrcCreateNewThreadSafeModule(m, jit.safe_context)));
            if error return error;
        }
    }
    return "";
}

#if OS == .LINUX {

#scope_file

// LLVM calls this for names that it hasn't found, from whichever thread looks something up, and for one lookup of a JIT at a time.
find_runtime_helpers :: (generator: C.OrcDefinitionGeneratorRef, data: *void, state: *C.OrcLookupStateRef, kind: C.OrcLookupKind, library: C.OrcJITDylibRef,
                         flags: C.OrcJITDylibLookupFlags, names: C.OrcCLookupSet, count: u64) -> C.ErrorRef #c_call {
    error: C.ErrorRef;
    new_context: #Context;
    push_context new_context {
        for 0..cast(int) count - 1 {
            entry := names[it].Name;
            name := to_string(C.OrcSymbolStringPoolEntryStr(entry));
            if name.count < 2 || name[0] != #char "_" continue;
            address := C.runtime_helper(name);
            if !address continue;
            C.OrcRetainSymbolStringPoolEntry(entry);   // define_address takes a reference over
            error = define_address(library, entry, address);
            if error break;
        }
    }
    return error;
}

define_address :: (library: C.OrcJITDylibRef, name: C.OrcSymbolStringPoolEntryRef, address: *void) -> C.ErrorRef {
    pair: C.OrcCSymbolMapPair;
    pair.Name = name;
    pair.Sym.Address = cast(u64) address;
    pair.Sym.Flags.GenericFlags = xx (C.JITSymbolGenericFlags.JITSymbolGenericFlagsExported | .JITSymbolGenericFlagsCallable);
    unit := C.OrcAbsoluteSymbols(*pair, 1);
    error := C.OrcJITDylibDefine(library, unit);
    if error C.OrcDisposeMaterializationUnit(unit);
    return error;
}

// Conversions of 16-bit floating point numbers that LLVM can call and GCC 11's libgcc.a doesn't have. They're for x64: arm64 has instructions for them, or
// the archive has them. They're in LLVM's own language because Jai has no type for half, bfloat, x86_fp80 and fp128, so it can't take or return one.
// From a longer format they go through a float that's rounded to odd: the exact value, or its neighbour whose last bit is set. Rounding that to 16 bits is as good as
// rounding once, as the float has more than two bits to spare.
#if CPU == .X64 {

HELPERS_IR :: #string END
declare float @llvm.fabs.f32(float)
define bfloat @__truncsfbf2(float %x) {
  %b = bitcast float %x to i32
  %nan = fcmp uno float %x, %x
  %high = lshr i32 %b, 16
  %quiet = or i32 %high, 64
  %last = and i32 %high, 1
  %half = add i32 %last, 32767
  %up = add i32 %b, %half
  %rounded = lshr i32 %up, 16
  %r = select i1 %nan, i32 %quiet, i32 %rounded
  %t = trunc i32 %r to i16
  %o = bitcast i16 %t to bfloat
  ret bfloat %o
}
define internal float @odd_df(double %x) {
  %f = fptrunc double %x to float
  %back = fpext float %f to double
  %inexact = fcmp une double %back, %x
  %fa = call float @llvm.fabs.f32(float %f)
  %ba = fpext float %fa to double
  %xb = fcmp olt double %x, 0.0
  %xn = fneg double %x
  %xa = select i1 %xb, double %xn, double %x
  %above = fcmp ogt double %ba, %xa
  %bits = bitcast float %f to i32
  %less = sub i32 %bits, 1
  %toward = select i1 %above, i32 %less, i32 %bits
  %odd = or i32 %toward, 1
  %r = select i1 %inexact, i32 %odd, i32 %bits
  %o = bitcast i32 %r to float
  ret float %o
}
define internal float @odd_tf(fp128 %x) {
  %f = fptrunc fp128 %x to float
  %back = fpext float %f to fp128
  %inexact = fcmp une fp128 %back, %x
  %fa = call float @llvm.fabs.f32(float %f)
  %ba = fpext float %fa to fp128
  %xb = fcmp olt fp128 %x, 0xL00000000000000000000000000000000
  %xn = fneg fp128 %x
  %xa = select i1 %xb, fp128 %xn, fp128 %x
  %above = fcmp ogt fp128 %ba, %xa
  %bits = bitcast float %f to i32
  %less = sub i32 %bits, 1
  %toward = select i1 %above, i32 %less, i32 %bits
  %odd = or i32 %toward, 1
  %r = select i1 %inexact, i32 %odd, i32 %bits
  %o = bitcast i32 %r to float
  ret float %o
}
define bfloat @__truncdfbf2(double %x) {
  %f = call float @odd_df(double %x)
  %r = call bfloat @__truncsfbf2(float %f)
  ret bfloat %r
}
define bfloat @__trunctfbf2(fp128 %x) {
  %f = call float @odd_tf(fp128 %x)
  %r = call bfloat @__truncsfbf2(float %f)
  ret bfloat %r
}
define float @__extendhfsf2(half %x) {
  %h = bitcast half %x to i16
  %b = zext i16 %h to i32
  %s1 = and i32 %b, 32768
  %sign = shl i32 %s1, 16
  %a = and i32 %b, 32767
  %m1 = shl i32 %a, 13
  %normal = add i32 %m1, 939524096
  %special = icmp uge i32 %a, 31744
  %inf = or i32 %m1, 2139095040
  %nan = icmp ugt i32 %a, 31744
  %quiet = or i32 %inf, 4194304
  %sp = select i1 %nan, i32 %quiet, i32 %inf
  %tiny = icmp ult i32 %a, 1024
  %af = uitofp i32 %a to float
  %sub = fmul float %af, 0x3E70000000000000
  %subbits = bitcast float %sub to i32
  %v1 = select i1 %tiny, i32 %subbits, i32 %normal
  %v2 = select i1 %special, i32 %sp, i32 %v1
  %v3 = or i32 %v2, %sign
  %o = bitcast i32 %v3 to float
  ret float %o
}
define half @__truncsfhf2(float %x) {
  %b = bitcast float %x to i32
  %s1 = lshr i32 %b, 16
  %sign = and i32 %s1, 32768
  %a = and i32 %b, 2147483647
  %nan = icmp ugt i32 %a, 2139095040
  %m1 = lshr i32 %a, 13
  %m2 = and i32 %m1, 1023
  %quiet = or i32 %m2, 32256
  %big = icmp uge i32 %a, 1199566848
  %r1 = sub i32 %a, 939524096
  %h = lshr i32 %r1, 13
  %rest = and i32 %r1, 8191
  %last = and i32 %h, 1
  %above = icmp ugt i32 %rest, 4096
  %tie = icmp eq i32 %rest, 4096
  %odd = icmp eq i32 %last, 1
  %tieup = and i1 %tie, %odd
  %up = or i1 %above, %tieup
  %one = zext i1 %up to i32
  %normal = add i32 %h, %one
  %af = bitcast i32 %a to float
  %magic = fadd float %af, 5.0e-1
  %mb = bitcast float %magic to i32
  %small = sub i32 %mb, 1056964608
  %issmall = icmp ult i32 %a, 947912704
  %v1 = select i1 %issmall, i32 %small, i32 %normal
  %v2 = select i1 %big, i32 31744, i32 %v1
  %v3 = select i1 %nan, i32 %quiet, i32 %v2
  %v4 = or i32 %v3, %sign
  %t = trunc i32 %v4 to i16
  %o = bitcast i16 %t to half
  ret half %o
}
define internal float @odd_xf(x86_fp80 %x) {
  %f = fptrunc x86_fp80 %x to float
  %back = fpext float %f to x86_fp80
  %inexact = fcmp une x86_fp80 %back, %x
  %fa = call float @llvm.fabs.f32(float %f)
  %ba = fpext float %fa to x86_fp80
  %xb = fcmp olt x86_fp80 %x, 0xK00000000000000000000
  %xn = fneg x86_fp80 %x
  %xa = select i1 %xb, x86_fp80 %xn, x86_fp80 %x
  %above = fcmp ogt x86_fp80 %ba, %xa
  %bits = bitcast float %f to i32
  %less = sub i32 %bits, 1
  %toward = select i1 %above, i32 %less, i32 %bits
  %odd = or i32 %toward, 1
  %r = select i1 %inexact, i32 %odd, i32 %bits
  %o = bitcast i32 %r to float
  ret float %o
}
define bfloat @__truncxfbf2(x86_fp80 %x) {
  %f = call float @odd_xf(x86_fp80 %x)
  %r = call bfloat @__truncsfbf2(float %f)
  ret bfloat %r
}
define half @__truncdfhf2(double %x) {
  %f = call float @odd_df(double %x)
  %r = call half @__truncsfhf2(float %f)
  ret half %r
}
define half @__trunctfhf2(fp128 %x) {
  %f = call float @odd_tf(fp128 %x)
  %r = call half @__truncsfhf2(float %f)
  ret half %r
}
define half @__truncxfhf2(x86_fp80 %x) {
  %f = call float @odd_xf(x86_fp80 %x)
  %r = call half @__truncsfhf2(float %f)
  ret half %r
}
define fp128 @__extendhftf2(half %x) {
  %f = call float @__extendhfsf2(half %x)
  %r = fpext float %f to fp128
  ret fp128 %r
}
define x86_fp80 @__extendhfxf2(half %x) {
  %f = call float @__extendhfsf2(half %x)
  %r = fpext float %f to x86_fp80
  ret x86_fp80 %r
}
define i128 @__fixhfti(half %x) {
  %f = call float @__extendhfsf2(half %x)
  %r = fptosi float %f to i128
  ret i128 %r
}
define i128 @__fixunshfti(half %x) {
  %f = call float @__extendhfsf2(half %x)
  %r = fptoui float %f to i128
  ret i128 %r
}
define half @__floattihf(i128 %x) {
  %big = icmp sgt i128 %x, 131072
  %small = icmp slt i128 %x, -131072
  %v1 = select i1 %big, i128 131072, i128 %x
  %v2 = select i1 %small, i128 -131072, i128 %v1
  %i = trunc i128 %v2 to i32
  %f = sitofp i32 %i to float
  %r = call half @__truncsfhf2(float %f)
  ret half %r
}
define half @__floatuntihf(i128 %x) {
  %big = icmp ugt i128 %x, 131072
  %v = select i1 %big, i128 131072, i128 %x
  %i = trunc i128 %v to i32
  %f = uitofp i32 %i to float
  %r = call half @__truncsfhf2(float %f)
  ret half %r
}
END

} // x64

} // Linux
