// Which CPU the JIT compiles for, when the caller doesn't say.
//
// libfaust asks LLVM for the host's name and compiles for all of that name's features. LLVM names AMD CPUs by family and
// model and many Intel ones mostly by model, whatever the CPU reports, so a Zen 4 virtual machine with AVX-512 hidden is
// still "znver4" and gets EVEX instructions it can't run: an illegal instruction in the audio callback. libfaust's
// `target` argument overrides the name, so this keeps the name only if the CPU and the OS really offer what it needs.

#scope_file
X64 :: #import "Machine_X64";
#scope_export

// Instruction sets a compiler can use in a DSP's code, as read by [faust_x86_features]. Not listed: instructions only an
// operating system or an intrinsic would use (RDRAND, CLWB, PKU, AMX), since Faust has no way to reach them and
// hypervisors often hide them on machines that are otherwise fine.
Faust_X86_Features :: enum_flags u64 {
    SSE3; SSSE3; SSE4_1; SSE4_2; SSE4A; POPCNT; CX16; LAHF; MOVBE; LZCNT; BMI; BMI2; ADX; AES; PCLMUL; SHA; GFNI;
    AVX; AVX2; F16C; FMA; VAES; VPCLMUL; AVX_VNNI;
    AVX512F; AVX512BW; AVX512CD; AVX512DQ; AVX512VL; AVX512_IFMA; AVX512_VBMI; AVX512_VBMI2; AVX512_VNNI;
    AVX512_BITALG; AVX512_VPOPCNTDQ; AVX512_BF16; AVX512_FP16; AVX512_VP2INTERSECT;
}

// What the CPU offers, from its CPUID leaves (as `Machine_X64` reads them) and XCR0, the register XGETBV reads, which says
// what state the OS saves: a CPU can offer AVX or AVX-512 to an OS that doesn't enable it. `xcr0` is ignored without
// OSXSAVE. `avx512_saved_lazily` is for macOS, which enables AVX-512 state on a thread's first use, so XCR0 says no until
// then; LLVM makes the same exception.
faust_x86_features :: (leaves: [X64.x86_Feature_Leaf.NUMBER] u32, xcr0: u64, avx512_saved_lazily := OS == .MACOS) -> Faust_X86_Features {
    add :: (flag: X64.x86_Feature_Flag, feature: Faust_X86_Features) #expand {
        if X64.check_feature(leaves, flag) `result |= feature;
    }
    result: Faust_X86_Features;
    add(.SSE3, .SSE3);       add(.SSSE3, .SSSE3);   add(.SSE4_1, .SSE4_1); add(.SSE4_2, .SSE4_2);
    add(.SSE4A, .SSE4A);     add(.POPCNT, .POPCNT); add(.CX16, .CX16);     add(.LAHF_SAHF, .LAHF);
    add(.MOVBE, .MOVBE);     add(.ABM, .LZCNT);     add(.BMI1, .BMI);      add(.BMI2, .BMI2);
    add(.ADX, .ADX);         add(.AES, .AES);       add(.PCLMULQDQ, .PCLMUL);
    add(.SHA, .SHA);         add(.GFNI, .GFNI);

    os_saves_ymm := X64.check_feature(leaves, .OSXSAVE) && (xcr0 & 0x6) == 0x6;
    if os_saves_ymm {
        add(.AVX, .AVX);     add(.AVX2, .AVX2);     add(.F16C, .F16C);     add(.FMA, .FMA);
        add(.VAES, .VAES);   add(.VPCLMULQDQ, .VPCLMUL);                   add(.AVX_VNNI, .AVX_VNNI);

        // Opmask, the upper halves of ZMM0-15, and ZMM16-31.
        if avx512_saved_lazily || (xcr0 & 0xE0) == 0xE0 {
            add(.AVX512F, .AVX512F);                 add(.AVX512BW, .AVX512BW);
            add(.AVX512CD, .AVX512CD);               add(.AVX512DQ, .AVX512DQ);
            add(.AVX512VL, .AVX512VL);               add(.AVX512_IFMA, .AVX512_IFMA);
            add(.AVX512_VBMI, .AVX512_VBMI);         add(.AVX512_VBMI2, .AVX512_VBMI2);
            add(.AVX512_VNNI, .AVX512_VNNI);         add(.AVX512_BITALG, .AVX512_BITALG);
            add(.AVX512_VPOPCNTDQ, .AVX512_VPOPCNTDQ);
            add(.AVX512_BF16, .AVX512_BF16);         add(.AVX512_FP16, .AVX512_FP16);
            add(.AVX512_VP2INTERSECT, .AVX512_VP2INTERSECT);
        }
    }
    return result;
}

// The LLVM CPU to compile for, given the name LLVM gives this host and what the host offers: the name if the host has
// everything the name implies, otherwise the best generic x86-64 level it can run. No AVX-512 level, on purpose: a
// machine with part of it missing is one whose AVX-512 shouldn't be trusted, and audio code gains little from it. A name
// not listed below also takes a generic level, which costs only LLVM's tuning for it. Returns a string that is either
// `host_cpu` or static.
//
// ```jai
// HIDDEN_AVX512 := Faust_X86_Features.SSE3 | .SSSE3 | .SSE4_1 | .SSE4_2 | .POPCNT | .CX16 | .LAHF | .MOVBE | .LZCNT
//     | .BMI | .BMI2 | .AVX | .AVX2 | .F16C | .FMA;
// assert(faust_x86_choose_cpu("znver4", HIDDEN_AVX512) == "x86-64-v3");
// ```
faust_x86_choose_cpu :: (host_cpu: string, features: Faust_X86_Features) -> string {
    // What LLVM says for a vendor it doesn't know: already the x86-64 baseline.
    if host_cpu == "generic" return host_cpu;
    for KNOWN_CPUS if it.name == host_cpu {
        if (features & it.needs) == it.needs return host_cpu;
        break;
    }
    if (features & LEVEL_3) == LEVEL_3 return "x86-64-v3";
    if (features & LEVEL_2) == LEVEL_2 return "x86-64-v2";
    return "x86-64";
}

// This machine's target, "triple:cpu", with a CPU it can run: what the compile procedures use when their `target` is "".
// [faust_machine_target] is libfaust's own choice, which this differs from only when that wouldn't run. Off x64, the two
// are the same. Asks the CPU each time, so call it where you compile, not on an audio thread. From `context.allocator`.
faust_runnable_target :: () -> string {
    machine := faust_machine_target();
    #if CPU == .X64 {
        colon := find_index_from_left(machine, #char ":");
        if colon >= 0 {
            triple := slice(machine, 0, colon);
            host_cpu := slice(machine, colon + 1, machine.count - colon - 1);
            cpu := faust_x86_choose_cpu(host_cpu, this_machines_features());
            if cpu != host_cpu {
                chosen := sprint("%:%", triple, cpu);
                free(machine);
                return chosen;
            }
        }
    }
    return machine;
} @UseResult

#scope_module

// `target` as given, or the one to use for "". Off x64, "" stays "", for libfaust to choose.
jit_target :: (target: string) -> string {
    #if CPU == .X64 {
        if !target return faust_runnable_target(,, temp);
    }
    return target;
}

#scope_file

#if CPU == .X64 {
    this_machines_features :: () -> Faust_X86_Features {
        info := X64.get_cpu_info();
        xcr0: u64;
        // XGETBV is an illegal instruction without OSXSAVE.
        if X64.check_feature(info.feature_leaves, .OSXSAVE) {
            high, low, index: u32;
            // The official compiler wants the registers named: XGETBV reads ECX and writes EDX and EAX.
            #asm XSAVE { high === d; low === a; index === c; xgetbv high, low, index; }
            xcr0 = ((cast(u64) high) << 32) | low;
        }
        return faust_x86_features(info.feature_leaves, xcr0);
    }
}

using Faust_X86_Features;

// The levels are LLVM's definitions of x86-64-v2 and v3.
LEVEL_2 :: SSE3 | SSSE3 | SSE4_1 | SSE4_2 | POPCNT | CX16 | LAHF;
LEVEL_3 :: LEVEL_2 | AVX | AVX2 | BMI | BMI2 | F16C | FMA | LZCNT | MOVBE;

SKYLAKE :: LEVEL_3 | PCLMUL | ADX | AES;
SKYLAKE_X :: SKYLAKE | AVX512F | AVX512BW | AVX512CD | AVX512DQ | AVX512VL;
ICELAKE :: SKYLAKE_X | SHA | GFNI | VAES | VPCLMUL | AVX512_IFMA | AVX512_VBMI | AVX512_VBMI2 | AVX512_VNNI | AVX512_BITALG | AVX512_VPOPCNTDQ;
SAPPHIRE_RAPIDS :: ICELAKE | AVX_VNNI | AVX512_BF16 | AVX512_FP16;
ALDER_LAKE :: SKYLAKE | SHA | GFNI | VAES | VPCLMUL | AVX_VNNI;
ZEN :: SKYLAKE | SHA | SSE4A;
ZEN3 :: ZEN | VAES | VPCLMUL;
ZEN4 :: ZEN3 | GFNI | AVX512F | AVX512BW | AVX512CD | AVX512DQ | AVX512VL | AVX512_IFMA | AVX512_VBMI | AVX512_VBMI2 | AVX512_VNNI | AVX512_BITALG | AVX512_VPOPCNTDQ | AVX512_BF16;

// What each CPU implies in LLVM 23 (X86TargetParser.cpp), for the names of its Host.cpp worth keeping. Left out, so they
// take a generic level: anything older or low-power, and anything whose features Machine_X64 doesn't read (AVX-IFMA and
// later, as on Arrow Lake and Zen 6).
Known_Cpu :: struct { name: string; needs: Faust_X86_Features; }
KNOWN_CPUS :: Known_Cpu.[
    .{"nehalem",        LEVEL_2},
    .{"westmere",       LEVEL_2 | PCLMUL},
    .{"sandybridge",    LEVEL_2 | PCLMUL | AVX},
    .{"ivybridge",      LEVEL_2 | PCLMUL | AVX | F16C},
    .{"haswell",        LEVEL_3 | PCLMUL},
    .{"broadwell",      LEVEL_3 | PCLMUL | ADX},
    .{"skylake",        SKYLAKE},
    .{"skylake-avx512", SKYLAKE_X},
    .{"cascadelake",    SKYLAKE_X | AVX512_VNNI},
    .{"cooperlake",     SKYLAKE_X | AVX512_VNNI | AVX512_BF16},
    .{"icelake-client", ICELAKE},
    .{"icelake-server", ICELAKE},
    .{"rocketlake",     ICELAKE},
    .{"tigerlake",      ICELAKE | AVX512_VP2INTERSECT},
    .{"sapphirerapids", SAPPHIRE_RAPIDS},
    .{"emeraldrapids",  SAPPHIRE_RAPIDS},
    .{"graniterapids",  SAPPHIRE_RAPIDS},
    .{"graniterapids-d", SAPPHIRE_RAPIDS},
    .{"alderlake",      ALDER_LAKE},
    .{"raptorlake",     ALDER_LAKE},
    .{"meteorlake",     ALDER_LAKE},
    .{"gracemont",      ALDER_LAKE},
    .{"znver1",         ZEN},
    .{"znver2",         ZEN},
    .{"znver3",         ZEN3},
    .{"znver4",         ZEN4},
    .{"znver5",         ZEN4 | AVX_VNNI | AVX512_VP2INTERSECT},
];

#scope_export
