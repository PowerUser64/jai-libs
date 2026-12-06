// Denormals: numbers so small the CPU handles them slowly, which a decaying filter or reverb tail produces by the
// million. The audio thread's blocks run with the CPU set to flush them to zero, and the host's own setting is put
// back afterwards: on x64 the MXCSR bits FTZ and DAZ, on arm64 the FPCR bit FZ (which flushes inputs too).
//
// These are LLVM intrinsics, so they work only in compiled code, not in #run.

#if CPU == .X64 {
    // FTZ, bit 15, and DAZ, bit 6, of MXCSR.
    AUDIO_FLOAT_FLAGS : u64 : 0x8040;
} else #if CPU == .ARM64 {
    // FZ, bit 24, of FPCR.
    AUDIO_FLOAT_FLAGS : u64 : 1 << 24;
} else {
    AUDIO_FLOAT_FLAGS : u64 : 0;
}

// The CPU's floating-point control word on this thread: MXCSR on x64, FPCR on arm64.
float_mode :: () -> u64 #no_context {
    #if CPU == .X64 {
        v: u32;
        stmxcsr(*v);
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
        ldmxcsr(*v);
    } else #if CPU == .ARM64 {
        set_fpcr(mode);
    }
}

#scope_file
#if CPU == .X64 {
    stmxcsr :: (p: *u32) #intrinsic "llvm.x86.sse.stmxcsr";
    ldmxcsr :: (p: *u32) #intrinsic "llvm.x86.sse.ldmxcsr";
} else #if CPU == .ARM64 {
    get_fpcr :: () -> u64 #intrinsic "llvm.aarch64.get.fpcr";
    set_fpcr :: (v: u64) #intrinsic "llvm.aarch64.set.fpcr";
}
