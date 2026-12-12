// The target the JIT compiles for when the caller doesn't say. See target.jai, and tools/hidden_avx512_check.jai for the
// same thing run on a CPU with AVX-512 missing.
//
// The CPUID values are real: REAL_ZEN5 from a Ryzen AI Max+ 395, and QEMU_GENOA from Machine_X64's get_cpu_info under
// `qemu-x86_64 -cpu EPYC-Genoa` (QEMU 11.1.4; EPYC-Turin reads the same), whose emulator has no AVX-512 and hides it, while
// LLVM still names those CPUs znver4 and znver5, as it would for a cloud VM with AVX-512 hidden.
#import "Basic";
#import "Base64";
#import "String";
#import "Extensions/Testing";
#import "faust";
Raw_Faust :: #import "faust/c";
X64 :: #import "Machine_X64";

Leaves :: [X64.x86_Feature_Leaf.NUMBER] u32;

leaves_of :: (edx1: u32, ecx1: u32, ext_edx: u32, ext_ecx: u32, ext_ebx: u32, ebx7: u32, ecx7: u32, edx7: u32, eax71: u32, eaxd1: u32) -> Leaves {
    Leaf :: X64.x86_Feature_Leaf;
    result: Leaves;
    result[cast(int) Leaf._01H_EDX] = edx1;           result[cast(int) Leaf._01H_ECX] = ecx1;
    result[cast(int) Leaf._01H_EXT_EDX] = ext_edx;    result[cast(int) Leaf._01H_EXT_ECX] = ext_ecx;   result[cast(int) Leaf._08H_EXT_EBX] = ext_ebx;
    result[cast(int) Leaf._07H_00H_EBX] = ebx7;       result[cast(int) Leaf._07H_00H_ECX] = ecx7;      result[cast(int) Leaf._07H_00H_EDX] = edx7;
    result[cast(int) Leaf._07H_01H_EAX] = eax71;      result[cast(int) Leaf._0DH_01H_EAX] = eaxd1;
    return result;
}

real_zen5 :: () -> Leaves {
    return leaves_of(0x178bfbff, 0x7ed8320b, 0x2fd3fbff, 0x75c237ff, 0x791ef257, 0xf1bf97ab, 0x19405fde, 0x10000110, 0x30, 0xf);
}
REAL_ZEN5_XCR0: u64 = 0x2e7;

qemu_genoa :: () -> Leaves {
    return leaves_of(0x78bfbfd, 0xfeda320b, 0x2fd3fbfd, 0x375, 0x1102d204, 0x219c07a9, 0x41020c, 0x10, 0x0, 0x5);
}
QEMU_GENOA_XCR0: u64 = 0x207;

without :: (leaves: Leaves, flags: ..X64.x86_Feature_Flag) -> Leaves {
    result := leaves;
    for flag: flags {
        bit := cast(u16) flag;
        result[bit / 32] &= ~((cast(u32) 1) << (bit % 32));
    }
    return result;
}

choose :: (host_cpu: string, leaves: Leaves, xcr0: u64, lazily := false) -> string {
    return faust_x86_choose_cpu(host_cpu, faust_x86_features(leaves, xcr0, lazily));
}

a_complete_zen5_keeps_its_name :: (t: *Test) {
    expect_equal(choose("znver5", real_zen5(), REAL_ZEN5_XCR0), "znver5");
    expect_equal(choose("znver4", real_zen5(), REAL_ZEN5_XCR0), "znver4");
} @test

zen_with_avx512_hidden_by_the_cpu_gets_level_3 :: (t: *Test) {
    expect_equal(choose("znver4", qemu_genoa(), QEMU_GENOA_XCR0), "x86-64-v3");
    expect_equal(choose("znver5", qemu_genoa(), QEMU_GENOA_XCR0), "x86-64-v3");
    expect_equal(choose("znver5", without(real_zen5(), .AVX512F), REAL_ZEN5_XCR0), "x86-64-v3");
    // One feature of the many is enough.
    expect_equal(choose("znver4", without(real_zen5(), .AVX512_VBMI2), REAL_ZEN5_XCR0), "x86-64-v3");
    // Zen 4 needs none of these, and Zen 5 needs both.
    expect_equal(choose("znver4", without(real_zen5(), .AVX_VNNI, .AVX512_VP2INTERSECT), REAL_ZEN5_XCR0), "znver4");
    expect_equal(choose("znver5", without(real_zen5(), .AVX_VNNI), REAL_ZEN5_XCR0), "x86-64-v3");
    expect_equal(choose("znver5", without(real_zen5(), .AVX512_VP2INTERSECT), REAL_ZEN5_XCR0), "x86-64-v3");
} @test

zen_with_avx512_off_in_the_os_gets_level_3 :: (t: *Test) {
    // The CPU offers it, and XCR0 says the OS doesn't save ZMM state.
    expect_equal(choose("znver5", real_zen5(), QEMU_GENOA_XCR0), "x86-64-v3");
    expect_equal(choose("znver5", real_zen5(), REAL_ZEN5_XCR0 & ~0x20), "x86-64-v3");
    expect_equal(choose("znver5", real_zen5(), REAL_ZEN5_XCR0 & ~0x40), "x86-64-v3");
    expect_equal(choose("znver5", real_zen5(), REAL_ZEN5_XCR0 & ~0x80), "x86-64-v3");
    // macOS turns this state on at first use.
    expect_equal(choose("znver5", real_zen5(), QEMU_GENOA_XCR0, lazily = true), "znver5");
    // That doesn't excuse AVX-512 the CPU doesn't offer, or AVX state.
    expect_equal(choose("znver4", qemu_genoa(), QEMU_GENOA_XCR0, lazily = true), "x86-64-v3");
    expect_equal(choose("znver5", real_zen5(), 0x3, lazily = true), "x86-64-v2");
} @test

without_avx_state_only_sse_levels_remain :: (t: *Test) {
    expect_equal(choose("znver4", real_zen5(), 0x3), "x86-64-v2");
    expect_equal(choose("znver4", real_zen5(), 0), "x86-64-v2");
    // Without OSXSAVE, XCR0 can't be read, so a value there means nothing.
    expect_equal(choose("znver4", without(real_zen5(), .OSXSAVE), REAL_ZEN5_XCR0), "x86-64-v2");
} @test

each_level_needs_all_of_its_features :: (t: *Test) {
    V3_ONLY := X64.x86_Feature_Flag.[.AVX2, .BMI1, .BMI2, .F16C, .FMA, .ABM, .MOVBE, .AVX];
    for V3_ONLY expect_equal(choose("unknown", without(qemu_genoa(), it), QEMU_GENOA_XCR0), "x86-64-v2");
    V2_ONLY := X64.x86_Feature_Flag.[.SSE3, .SSSE3, .SSE4_1, .SSE4_2, .POPCNT, .CX16, .LAHF_SAHF];
    for V2_ONLY expect_equal(choose("unknown", without(qemu_genoa(), it), QEMU_GENOA_XCR0), "x86-64");
    empty: Leaves;
    expect_equal(choose("unknown", empty, 0), "x86-64");
} @test

other_names :: (t: *Test) {
    genoa := qemu_genoa();
    // LLVM's answer for a vendor it doesn't know is already the baseline, and is safe on anything.
    expect_equal(choose("generic", genoa, QEMU_GENOA_XCR0), "generic");
    // Not in the table, however capable the machine: the name's needs aren't known.
    expect_equal(choose("znver99", real_zen5(), REAL_ZEN5_XCR0), "x86-64-v3");
    // Intel gets the same treatment. QEMU's model has SHA, ADX and so on, and lacks all of AVX-512.
    expect_equal(choose("skylake-avx512", genoa, QEMU_GENOA_XCR0), "x86-64-v3");
    expect_equal(choose("icelake-server", genoa, QEMU_GENOA_XCR0), "x86-64-v3");
    expect_equal(choose("sapphirerapids", genoa, QEMU_GENOA_XCR0), "x86-64-v3");
    expect_equal(choose("znver2", genoa, QEMU_GENOA_XCR0), "znver2");
    expect_equal(choose("haswell", genoa, QEMU_GENOA_XCR0), "haswell");
    // Zen 3 with VAES hidden, which QEMU's EPYC-Milan does.
    expect_equal(choose("znver3", genoa, QEMU_GENOA_XCR0), "x86-64-v3");
    // A CPU from before AVX keeps a name that doesn't need it, and one that does needs it.
    old := without(genoa, .AVX, .AVX2, .F16C, .FMA, .BMI1, .BMI2, .ABM, .MOVBE);
    expect_equal(choose("westmere", old, QEMU_GENOA_XCR0), "westmere");
    expect_equal(choose("sandybridge", old, QEMU_GENOA_XCR0), "x86-64-v2");
} @test

// ---- On this machine ---------------------------------------------------------------------------------------------

doubles :: (dsp: *Faust_Dsp) {
    input := float32.[3, -0.5];
    out: [2] float32;
    expect(compute(dsp, .[input], .[out]));
    expect_equal(out[0], 6.0);
    expect_equal(out[1], -1.0);
}

the_default_target_runs_here :: (t: *Test) {
    target := faust_runnable_target(,, temp);
    dsp, error := compile_dsp("process = *(2);");
    expect_equal(error, "");
    defer close(*dsp);
    expect_equal(factory_target(dsp.factory,, temp), target);
    doubles(*dsp);
    print("  this machine: % runs %\n", faust_machine_target(,, temp), target);
    #if CPU != .X64 expect_equal(target, faust_machine_target(,, temp));
} @test

// A machine that LLVM sees AVX2 and the rest of level 3 on mustn't be taken for one without: that's slower, and silent.
#if CPU == .X64 {
    avx_is_used_where_llvm_sees_it :: (t: *Test) {
        text := Raw_Faust.LLVMGetHostCPUFeatures();
        defer Raw_Faust.LLVMDisposeMessage(text);
        features := split(to_string(text), ",",, temp);
        found := 0;
        for string.["+avx", "+avx2", "+bmi", "+bmi2", "+f16c", "+fma", "+lzcnt", "+movbe"] if array_find(features, it) found += 1;
        if found < 8 { skip(t, "this machine has no AVX2, or lacks something else of x86-64-v3"); return; }
        target := faust_runnable_target(,, temp);
        expect(!ends_with(target, ":x86-64") && !ends_with(target, ":x86-64-v2"), target);
    } @test
}

a_given_target_overrides_the_choice :: (t: *Test) {
    machine := faust_machine_target(,, temp);
    triple := slice(machine, 0, find_index_from_left(machine, #char ":"));
    #if CPU == .X64 cpu := "x86-64"; else cpu := "generic";
    baseline := tprint("%:%", triple, cpu);
    dsp, error := compile_dsp("process = *(2);", target = baseline);
    expect_equal(error, "");
    defer close(*dsp);
    expect_equal(factory_target(dsp.factory,, temp), baseline);
    doubles(*dsp);
} @test

every_way_of_compiling_gets_the_default :: (t: *Test) {
    target := faust_runnable_target(,, temp);
    factory, error := compile_factory("process = *(5);");
    expect_equal(error, "");
    defer close(*factory);
    expect_equal(factory_target(factory,, temp), target);

    // The factory table holds one factory per program and target, so these need other programs.
    other, other_error := compile_factory("process = *(6);");
    expect_equal(other_error, "");
    ir := write_ir(other,, temp);
    bitcode := write_bitcode(other,, temp);
    close(*other);

    from_ir, ir_error := read_ir(ir);
    expect_equal(ir_error, "");
    expect_equal(factory_target(from_ir,, temp), target);
    close(*from_ir);

    from_bitcode, bitcode_error := read_bitcode(bitcode);
    expect_equal(bitcode_error, "");
    expect_equal(factory_target(from_bitcode,, temp), target);
    close(*from_bitcode);
} @test

// ---- The code it generates ---------------------------------------------------------------------------------------

#if CPU == .X64 {
    // FaustJit.dsp's signal path. The vectors LLVM makes of its smoothed parameters are where it uses `vxorps (reg){1to4}`
    // on Zen 4 and later: in the JIT example, the instruction at the address a CI job crashed on.
    PROGRAM :: #string END
        import("stdfaust.lib");
        drive = hslider("Drive", 0, 0, 36, 0.1) : db2lin : smooth;
        tone = hslider("Tone", 20000, 200, 20000, 1) : smooth;
        level = hslider("Level", 0, -36, 12, 0.1) : db2lin : smooth;
        db2lin(db) = pow(10, db / 20);
        onepole(fc) = *(1 - p) : + ~ *(p) with { p = exp(-2 * ma.PI * fc / ma.SR); };
        smooth = onepole(30);
        channel = *(drive) : ma.tanh : /(drive) : onepole(tone) : *(level);
        process = channel, channel;
    END

    has_evex_vxorps :: (target: string) -> bool {
        factory, error := compile_factory(PROGRAM, target = target);
        expect_equal(error, "");
        defer close(*factory);
        code := base64_decode(write_machine_code(factory,, temp),, temp);
        // EVEX, no extended registers, no REX-like bits, 128 bits with a broadcast, opcode 57. Other EVEX forms can't be
        // told from data with a byte scan, and tools/hidden_avx512_check.jai covers those by running the code.
        return contains(code, "\x62\xf1\x7c\x18\x57");
    }

    code_for_hidden_avx512_has_no_evex :: (t: *Test) {
        machine := faust_machine_target(,, temp);
        triple := slice(machine, 0, find_index_from_left(machine, #char ":"));
        cpu := choose("znver4", qemu_genoa(), QEMU_GENOA_XCR0);
        // The check can see the instruction when it's there.
        expect(has_evex_vxorps(tprint("%:znver4", triple)));
        expect(!has_evex_vxorps(tprint("%:%", triple, cpu)));
    } @test
}
