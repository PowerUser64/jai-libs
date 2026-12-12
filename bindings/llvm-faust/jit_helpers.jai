// What code that the JIT compiles can call of GCC's runtime. On Linux only: elsewhere the JIT finds the system's. Loaded by module.jai. See c/runtime_helpers.jai.
#scope_file
#import "Basic";
#import "String";

#scope_module

// Asked when compiled code needs a name that the program's own modules and jit_define_symbol don't have. It's asked before the JIT looks into the running program.
add_runtime_helpers :: (jit: Llvm_Jit) {
    #if OS == .LINUX {
        generator := C.OrcCreateCustomCAPIDefinitionGenerator(find_runtime_helpers, jit.handle, null);
        C.OrcJITDylibAddGenerator(C.OrcLLJITGetMainJITDylib(jit.handle), generator);
    }
}

#if OS == .LINUX {

#scope_file

// LLVM calls this, from whichever thread looks something up, and for one lookup of a JIT at a time.
find_runtime_helpers :: (generator: C.OrcDefinitionGeneratorRef, handle: *void, state: *C.OrcLookupStateRef, kind: C.OrcLookupKind, library: C.OrcJITDylibRef,
                         flags: C.OrcJITDylibLookupFlags, names: C.OrcCLookupSet, count: u64) -> C.ErrorRef #c_call {
    error: C.ErrorRef;
    new_context: #Context;
    push_context new_context {
        in_ir := false;
        for 0..cast(int) count - 1 {
            entry := names[it].Name;
            name := to_string(C.OrcSymbolStringPoolEntryStr(entry));
            if name.count < 2 || name[0] != #char "_" continue;
            address := C.runtime_helper(name);
            if address {
                pair: C.OrcCSymbolMapPair;
                pair.Name = entry;
                C.OrcRetainSymbolStringPoolEntry(entry);   // OrcAbsoluteSymbols takes a reference over
                pair.Sym.Address = cast(u64) address;
                pair.Sym.Flags.GenericFlags = xx (C.JITSymbolGenericFlags.JITSymbolGenericFlagsExported | .JITSymbolGenericFlagsCallable);
                unit := C.OrcAbsoluteSymbols(*pair, 1);
                error = C.OrcJITDylibDefine(library, unit);
                if error { C.OrcDisposeMaterializationUnit(unit); break; }
            } else if is_in_ir(name) in_ir = true;
        }
        if !error && in_ir error = add_ir_helpers(cast(C.OrcLLJITRef) handle, library);
    }
    return error;
}

// Compiled with the program that needs one of them. Weak, so that a program's own procedure of the same name stays.
add_ir_helpers :: (jit: C.OrcLLJITRef, library: C.OrcJITDylibRef) -> C.ErrorRef {
    llvm := C.ContextCreate();
    safe := C.OrcCreateNewThreadSafeContextFromLLVMContext(llvm);   // `llvm` is its now
    defer C.OrcDisposeThreadSafeContext(safe);                      // the module keeps what it needs
    buffer := C.CreateMemoryBufferWithMemoryRangeCopy(HELPERS_IR.data, cast(u64) HELPERS_IR.count, "jai runtime helpers");
    m: C.ModuleRef;
    message: *u8;
    if C.ParseIRInContext(llvm, buffer, *m, *message) {
        defer C.DisposeMessage(message);
        return C.CreateStringError(message);
    }
    return C.OrcLLJITAddLLVMIRModule(jit, library, C.OrcCreateNewThreadSafeModule(m, safe));
}

is_in_ir :: (name: string) -> bool {
    for IR_NAMES if it == name return true;
    return false;
}

// Conversions of 16-bit floating point numbers that LLVM can call and GCC 11's libgcc.a doesn't have. The half ones are x64's: arm64 has instructions for them, or the
// archive has them. They're in LLVM's own language because Jai has no type for half, bfloat, x86_fp80 and fp128, so it can't take or return one.
// From a longer format they go through a float that's rounded to odd: the exact value, or its neighbour whose last bit is set. Rounding that to 16 bits is as good as
// rounding once, as the float has more than two bits to spare.
#if CPU == .X64 {
    IR_NAMES :: string.["__truncsfbf2", "__truncdfbf2", "__trunctfbf2", "__extendhfsf2", "__truncsfhf2", "__truncxfbf2", "__truncdfhf2", "__trunctfhf2", "__truncxfhf2", "__extendhftf2", "__extendhfxf2", "__fixhfti", "__fixunshfti", "__floattihf", "__floatuntihf"];
} else {
    IR_NAMES :: string.["__truncsfbf2", "__truncdfbf2", "__trunctfbf2"];
}

HELPERS_FOR_ALL :: #string END
declare float @llvm.fabs.f32(float)
define weak bfloat @__truncsfbf2(float %x) {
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
define weak bfloat @__truncdfbf2(double %x) {
  %f = call float @odd_df(double %x)
  %r = call bfloat @__truncsfbf2(float %f)
  ret bfloat %r
}
define weak bfloat @__trunctfbf2(fp128 %x) {
  %f = call float @odd_tf(fp128 %x)
  %r = call bfloat @__truncsfbf2(float %f)
  ret bfloat %r
}
END

#if CPU == .X64 {
    HELPERS_FOR_X64 :: #string END
define weak float @__extendhfsf2(half %x) {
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
define weak half @__truncsfhf2(float %x) {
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
define weak bfloat @__truncxfbf2(x86_fp80 %x) {
  %f = call float @odd_xf(x86_fp80 %x)
  %r = call bfloat @__truncsfbf2(float %f)
  ret bfloat %r
}
define weak half @__truncdfhf2(double %x) {
  %f = call float @odd_df(double %x)
  %r = call half @__truncsfhf2(float %f)
  ret half %r
}
define weak half @__trunctfhf2(fp128 %x) {
  %f = call float @odd_tf(fp128 %x)
  %r = call half @__truncsfhf2(float %f)
  ret half %r
}
define weak half @__truncxfhf2(x86_fp80 %x) {
  %f = call float @odd_xf(x86_fp80 %x)
  %r = call half @__truncsfhf2(float %f)
  ret half %r
}
define weak fp128 @__extendhftf2(half %x) {
  %f = call float @__extendhfsf2(half %x)
  %r = fpext float %f to fp128
  ret fp128 %r
}
define weak x86_fp80 @__extendhfxf2(half %x) {
  %f = call float @__extendhfsf2(half %x)
  %r = fpext float %f to x86_fp80
  ret x86_fp80 %r
}
define weak i128 @__fixhfti(half %x) {
  %f = call float @__extendhfsf2(half %x)
  %r = fptosi float %f to i128
  ret i128 %r
}
define weak i128 @__fixunshfti(half %x) {
  %f = call float @__extendhfsf2(half %x)
  %r = fptoui float %f to i128
  ret i128 %r
}
define weak half @__floattihf(i128 %x) {
  %big = icmp sgt i128 %x, 131072
  %small = icmp slt i128 %x, -131072
  %v1 = select i1 %big, i128 131072, i128 %x
  %v2 = select i1 %small, i128 -131072, i128 %v1
  %i = trunc i128 %v2 to i32
  %f = sitofp i32 %i to float
  %r = call half @__truncsfhf2(float %f)
  ret half %r
}
define weak half @__floatuntihf(i128 %x) {
  %big = icmp ugt i128 %x, 131072
  %v = select i1 %big, i128 131072, i128 %x
  %i = trunc i128 %v to i32
  %f = uitofp i32 %i to float
  %r = call half @__truncsfhf2(float %f)
  ret half %r
}
END
    HELPERS_IR :: #run join(HELPERS_FOR_ALL, HELPERS_FOR_X64);
} else {
    HELPERS_IR :: HELPERS_FOR_ALL;
}

} // Linux
