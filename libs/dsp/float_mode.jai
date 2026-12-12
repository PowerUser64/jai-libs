// Denormals: numbers so small the CPU handles them slowly, which a decaying filter or reverb tail produces by the
// million. An audio thread runs its blocks with the CPU set to flush them to zero and puts the caller's setting back
// afterwards: on x64 the MXCSR bits FTZ and DAZ, on arm64 the FPCR bit FZ (which flushes inputs too).
//
// These are LLVM intrinsics and inline assembly, so they work only in compiled code, not in #run or -interp.

// The bits of [float_mode] that flush denormals to zero on this CPU, or 0 where there are none.
#if CPU == .X64 {
    // FTZ, bit 15, and DAZ, bit 6, of MXCSR.
    FLUSH_TO_ZERO_FLAGS: u64 : 0x8040;
} else #if CPU == .ARM64 {
    // FZ, bit 24, of FPCR.
    FLUSH_TO_ZERO_FLAGS: u64 : 1 << 24;
} else {
    FLUSH_TO_ZERO_FLAGS: u64 : 0;
}

// The CPU's floating-point control word on this thread: MXCSR on x64, FPCR on arm64.
float_mode :: () -> u64 #no_context {
    #if CPU == .X64 {
        v: u32;
        store_mxcsr(*v);
        return v;
    } else #if CPU == .ARM64 {
        return get_fpcr();
    } else {
        return 0;
    }
}

// Sets the control word [float_mode] reads.
set_float_mode :: (mode: u64) #no_context {
    #if CPU == .X64 {
        v := cast(u32) mode;
        load_mxcsr(*v);
    } else #if CPU == .ARM64 {
        set_fpcr(mode);
    }
}

// Runs `body` with denormals flushed to zero, then puts this thread's floating-point mode back as it was.
//
// ```jai,ignore
// with_denormals_flushed(#code {
//     process(*filter, block, block);
// });
// ```
//
// As in any `#expand`, a `return` inside the code returns from the procedure around it; keep returns out of it.
with_denormals_flushed :: (body: Code) #expand {
    __dsp_saved_float_mode := float_mode();
    set_float_mode(__dsp_saved_float_mode | FLUSH_TO_ZERO_FLAGS);
    defer set_float_mode(__dsp_saved_float_mode);
    #insert body;
}

#scope_file
#if CPU == .X64 {
    #if #exists(BUILD_OS) {
        store_mxcsr :: (p: *u32) #intrinsic "llvm.x86.sse.stmxcsr";
        load_mxcsr :: (p: *u32) #intrinsic "llvm.x86.sse.ldmxcsr";
    } else {
        // The official compiler's x64 backend has no LLVM intrinsics, and both its backends have inline assembly.
        store_mxcsr :: (p: *u32) #no_context { #asm { stmxcsr [p]; } }
        load_mxcsr :: (p: *u32) #no_context { #asm { ldmxcsr [p]; } }
    }
} else #if CPU == .ARM64 {
    get_fpcr :: () -> u64 #intrinsic "llvm.aarch64.get.fpcr";
    set_fpcr :: (v: u64) #intrinsic "llvm.aarch64.set.fpcr";
}
