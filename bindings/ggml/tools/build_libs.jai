// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// This replaces ggml's CMake build: the sources are listed here from ggml 1.0.0's release tarball and compiled with the
// flags its CMake would use for a static, CPU-only build with OpenMP, BLAS, Accelerate and llamafile off.
//
// The CPU backend is built several times, once per instruction-set variant, as upstream's GGML_CPU_ALL_VARIANTS does.
// Upstream loads each variant as a shared library and picks the best that the CPU supports; that needs dlopen and files
// next to the program. Here every variant is linked in, each made private (its symbols can't meet the others'), and
// tools/cpu_dispatch.c picks one at run time with upstream's own scoring code. So one archive runs at full speed on
// any x86-64 or arm64 machine, with no files beside it:
//   Linux    each variant is `ld -r`'d into one object with only its two entry points global; then everything,
//            with libstdc++, libgcc_eh and libgcc, goes into one object in which only ggml's C API stays global.
//   macOS    the same with `ld -r -exported_symbols_list`; the system libc++ is underneath.
//   Windows  COFF can't make symbols local, so each variant's symbols are renamed with a prefix of their own by
//            `llvm-objcopy --redefine-syms` (llvm-objcopy and llvm-nm come with LLVM, which the Windows runners have).
//            ggml's own C API stays global, and the C++ runtime is the /MD one.
//
// Tools:
//   Linux    cc, c++ (GCC, whose libstdc++.a, libgcc_eh.a and libgcc.a go in), ld, objcopy, ar. On arm64, also g++-12 for
//            one source that GCC 11 miscompiles (see ARM_MISCOMPILED_BY_GCC_11).
//   macOS    Xcode Command Line Tools
//   Windows  A Visual Studio prompt (cl, lib), and llvm-objcopy and llvm-nm
//
// To cross-build for Linux, name the target and its tools and the C++ runtime archives to merge, comma-separated:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64 "cc=zig cc -target aarch64-linux-gnu.2.28"
//        "cxx=zig c++ -target aarch64-linux-gnu.2.28" ld=ld.lld objcopy=llvm-objcopy ar=llvm-ar runtime=<a>,<b>,<c>
// `jobs=N` sets how many compilers run at once (default 4). `variants=a,b` builds only those variants, for testing.
#load "../../../tools/build_common.jai";
#load "native.jai";

VERSION :: "1.0.0";
URL     :: "https://github.com/ggml-org/ggml/archive/refs/tags/v1.0.0.tar.gz";
SHA256  :: "27de4df871da091112a1e4ea0e13be70f364af5da666c1246fb26fde2b21fac0";
// What `git rev-parse --short v1.0.0` gives in ggml's repository; it goes in ggml-version.h as GGML_COMMIT.
COMMIT  :: "417a024b";

// ggml-base, and the registry that the `ggml` library adds to it.
BASE_SOURCES :: string.[
    "ggml.c", "ggml.cpp", "ggml-alloc.c", "ggml-backend.cpp", "ggml-backend-meta.cpp", "ggml-opt.cpp",
    "ggml-threading.cpp", "ggml-quants.c", "gguf.cpp", "ggml-backend-reg.cpp", "ggml-backend-dl.cpp",
];

// The CPU backend, as ggml-cpu/CMakeLists.txt lists it, less llamafile (off by default) and KleidiAI (off, fetched).
CPU_SOURCES :: string.[
    "ggml-cpu/ggml-cpu.c", "ggml-cpu/ggml-cpu.cpp", "ggml-cpu/repack.cpp", "ggml-cpu/hbm.cpp", "ggml-cpu/quants.c",
    "ggml-cpu/traits.cpp", "ggml-cpu/amx/amx.cpp", "ggml-cpu/amx/mmq.cpp", "ggml-cpu/tiled/tiled.cpp",
    "ggml-cpu/tiled/tiled-kernel.cpp", "ggml-cpu/binary-ops.cpp", "ggml-cpu/unary-ops.cpp", "ggml-cpu/vec.cpp",
    "ggml-cpu/ops.cpp",
];

// A variant of the CPU backend: upstream's name for it and the features it's built with, from GGML_CPU_ALL_VARIANTS
// in ggml/src/CMakeLists.txt. A CPU gets the highest-scoring variant it can run.
Variant :: struct {
    name: string;
    features: [] string;
    not_msvc := false;   // upstream leaves it out under MSVC
}

// Upstream also has ivybridge, piledriver, cannonlake, cascadelake and cooperlake. They're left out to keep the archive
// smaller; a CPU that would have used one gets the next one down (sandybridge, haswell or skylakex).
X86_VARIANTS :: Variant.[
    .{"x64", .[], false},
    .{"sse42", .["SSE42"], false},
    .{"sandybridge", .["SSE42", "AVX"], false},
    .{"haswell", .["SSE42", "AVX", "F16C", "FMA", "AVX2", "BMI2"], false},
    .{"skylakex", .["SSE42", "AVX", "F16C", "FMA", "AVX2", "BMI2", "AVX512"], false},
    .{"icelake", .["SSE42", "AVX", "F16C", "FMA", "AVX2", "BMI2", "AVX512", "AVX512_VBMI", "AVX512_VNNI"], false},
    .{"zen4", .["SSE42", "AVX", "F16C", "FMA", "AVX2", "BMI2", "AVX512", "AVX512_VBMI", "AVX512_VNNI", "AVX512_BF16"], true},
    .{"alderlake", .["SSE42", "AVX", "F16C", "FMA", "AVX2", "BMI2", "AVX_VNNI"], false},
    .{"sapphirerapids", .["SSE42", "AVX", "F16C", "FMA", "AVX2", "BMI2", "AVX512", "AVX512_VBMI", "AVX512_VNNI", "AVX512_BF16", "AMX_TILE", "AMX_INT8"], true},
];

// Upstream's Linux list also has armv8.2_3, armv8.6_2 and the SVE2 and SME armv9.2 ones, which need newer compilers
// than Ubuntu 22.04's GCC 11. A CPU with those gets armv8.6_1.
ARM_LINUX_VARIANTS :: Variant.[
    .{"armv8.0_1", .[], false},
    .{"armv8.2_1", .["DOTPROD"], false},
    .{"armv8.2_2", .["DOTPROD", "FP16_VECTOR_ARITHMETIC"], false},
    .{"armv8.6_1", .["DOTPROD", "FP16_VECTOR_ARITHMETIC", "SVE", "MATMUL_INT8"], false},
];

// Upstream also has apple_m4, with SME, which needs a newer Xcode than the runners have. M4s get apple_m2_m3.
ARM_APPLE_VARIANTS :: Variant.[
    .{"apple_m1", .["DOTPROD"], false},
    .{"apple_m2_m3", .["DOTPROD", "MATMUL_INT8"], false},
];

platform: string;
windows: bool;
macos: bool;
arm: bool;
mac_arch: string;
work: string;
source: string;

main :: () {
    set_working_directory(tprint("%..", #filepath));

    platform = target_platform();
    windows = begins_with(platform, "windows");
    macos = begins_with(platform, "macos");
    arm = ends_with(platform, "arm64");
    mac_arch = ifx arm then "arm64" else "x86_64";

    output := tprint("lib/%/%", platform, ifx windows then "ggml.lib" else "libggml.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }
    check_arm_compiler();

    work = ".build";
    source = tprint("%/ggml-%", work, VERSION);
    fetch_and_unpack(URL, SHA256, tprint("%/ggml-%.tar.gz", work, VERSION), work);
    vendor_files();

    generated := tprint("%/gen-%", work, platform);
    write_or_die(tprint("%/ggml-version.h", generated), tprint("#pragma once\n\n#define GGML_VERSION \"%\"\n#define GGML_COMMIT  \"%\"\n", VERSION, COMMIT));

    objects_dir := tprint("%/obj-%", work, platform);

    // ggml-base and the registry.
    jobs: [..] Compile_Job;
    base_flags := common_flags();
    for string.["GGML_BUILD", "GGML_USE_CPU"] array_add(*base_flags, define(it));
    array_add(*base_flags, include(tprint("%/src", source)), include(generated), include(tprint("%/include", source)));
    base_objects: [..] string;
    for BASE_SOURCES {
        object := tprint("%/base/%.%", objects_dir, it, object_extension());
        array_add(*jobs, compile_job(tprint("%/src/%", source, it), object, windows, base_flags, c_standard(), cxx_standard()));
        array_add(*base_objects, object);
    }
    // The dispatcher, with the list of variants it chooses from.
    variants := platform_variants();
    list: String_Builder;
    print_to_builder(*list, "/* Written by tools/build_libs.jai: the CPU backend variants in this archive, lowest first. */\n");
    for variants print_to_builder(*list, "GGML_JAI_CPU_VARIANT(%, \"%\")\n", identifier(it.name), it.name);
    write_or_die(tprint("%/cpu_variants.h", generated), builder_to_string(*list));
    dispatch_object := tprint("%/base/cpu_dispatch.%", objects_dir, object_extension());
    array_add(*jobs, compile_job("tools/cpu_dispatch.c", dispatch_object, windows, base_flags, c_standard(), cxx_standard()));
    array_add(*base_objects, dispatch_object);

    // Each variant: the backend with its instruction-set flags, and its score function without them.
    variant_objects: [..] [..] string;
    for v: variants {
        id := identifier(v.name);
        arch_flags, definitions := variant_flags(v);
        flags := common_flags();
        array_add(*flags, ..definitions);
        for string.["GGML_USE_CPU_REPACK", tprint("ggml_backend_cpu_reg=ggml_jai_cpu_reg_%", id)] array_add(*flags, define(it));
        array_add(*flags, include(tprint("%/src", source)), include(tprint("%/src/ggml-cpu", source)), include(tprint("%/include", source)));
        array_add(*flags, ..arch_flags);
        objects: [..] string;
        sources: [..] string;
        array_add(*sources, ..CPU_SOURCES);
        arch_dir := ifx arm then "arm" else "x86";
        array_add(*sources, tprint("ggml-cpu/arch/%/quants.c", arch_dir), tprint("ggml-cpu/arch/%/repack.cpp", arch_dir));
        for sources {
            object := tprint("%/cpu-%/%.%", objects_dir, v.name, replace(it, "/", "_"), object_extension());
            default_cxx = ifx platform == "linux-arm64" && it == ARM_MISCOMPILED_BY_GCC_11 then "g++-12" else "c++";
            array_add(*jobs, compile_job(tprint("%/src/%", source, it), object, windows, flags, c_standard(), cxx_standard()));
            default_cxx = "c++";
            array_add(*objects, object);
        }
        // Upstream compiles the score function apart, without the instruction-set flags, so that it can run anywhere.
        feats := common_flags();
        array_add(*feats, ..definitions);
        for string.["GGML_BACKEND_DL", tprint("ggml_backend_score=ggml_jai_cpu_score_%", id)] array_add(*feats, define(it));
        array_add(*feats, include(tprint("%/src", source)), include(tprint("%/include", source)));
        object := tprint("%/cpu-%/cpu-feats.%", objects_dir, v.name, object_extension());
        array_add(*jobs, compile_job(tprint("%/src/ggml-cpu/arch/%/cpu-feats.cpp", source, arch_dir), object, windows, feats, c_standard(), cxx_standard()));
        array_add(*objects, object);
        array_add(*variant_objects, objects);
    }
    print("% sources, % CPU variants: ", jobs.count, variants.count);
    for variants print("% ", it.name);
    print("\n");
    run_jobs(jobs, reuse = option("reuse") == "yes");

    // Each variant made private.
    private_variants: [..] string;
    for v: variants {
        id := identifier(v.name);
        entries := string.[tprint("ggml_jai_cpu_reg_%", id), tprint("ggml_jai_cpu_score_%", id)];
        objects := variant_objects[it_index];
        if windows {
            array_add(*private_variants, ..rename_variant_coff(objects, id, entries));
        } else if macos {
            merged := tprint("%/cpu-%.o", objects_dir, v.name);
            keep_entries = entries;
            merge_macos(objects, merged, mac_arch, (name: string) -> bool { return array_find(keep_entries, name); });
            array_add(*private_variants, merged);
        } else {
            merged := tprint("%/cpu-%.o", objects_dir, v.name);
            keep_entries = entries;
            merge_linux(objects, .[], merged, work,
                (name: string) -> bool { return array_find(keep_entries, name); },
                (name: string) -> bool { return true; });
            array_add(*private_variants, merged);
        }
    }

    make_directory_if_it_does_not_exist(tprint("lib/%", platform), recursive = true);
    if file_exists(output) file_delete(output);
    all: [..] string;
    array_add(*all, ..base_objects);
    array_add(*all, ..private_variants);
    if windows {
        archive_objects(all, output);
    } else {
        merged := tprint("%/ggml-%.o", work, platform);
        kept: [] string;
        if macos {
            kept = merge_macos(all, merged, mac_arch, is_ggml_api);
        } else {
            kept = merge_linux(all, linux_runtime(), merged, work, is_ggml_api, (name: string) -> bool { return false; });
        }
        run(option_or("ar", "ar"), "rcs", output, merged);
        if macos run("ranlib", output);
    }
    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
}

// GCC 10 and 11 return vld1_s8_x4's four 8-byte vectors wrongly, at any optimization level: they store the registers 16
// bytes apart and read them back 8 bytes apart, so val[1] and val[3] come out as zeros and val[2] holds val[1]. This is
// the only source that uses it, in ggml_gemv_q8_0_4x8_q8_0 and ggml_gemv_q1_0_4x8_q8_0. armv8.6_1 runs the first for Q8_0
// weights with fewer than 4 rows left, such as a llama model's output layer: generation is garbage from its first token.
// Only this source goes through g++-12. Building everything with GCC 12 would merge its libgcc_eh, whose unwinder needs
// _dl_find_object from glibc 2.35, raising what programs need from glibc 2.34.
// every_cpu_variant_multiplies_quantized_weights in tests/api.jai fails on an archive with GCC 11's copy.
ARM_MISCOMPILED_BY_GCC_11 :: "ggml-cpu/arch/arm/repack.cpp";

// Naming a compiler on the command line overrides this.
check_arm_compiler :: () {
    if platform != "linux-arm64" || option("cxx") return;
    result := run_command("g++-12", "--version", capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("building ggml for linux-arm64 needs g++-12 for %: see ARM_MISCOMPILED_BY_GCC_11", ARM_MISCOMPILED_BY_GCC_11);
}

keep_entries: [] string;

// What stays global in the archive: ggml's and gguf's C API, and the dispatcher's, but not the variants' entry points.
is_ggml_api :: (name: string) -> bool {
    if begins_with(name, "ggml_jai_cpu_reg_") || begins_with(name, "ggml_jai_cpu_score_") return false;
    return begins_with(name, "ggml_") || begins_with(name, "gguf_");
}

platform_variants :: () -> [..] Variant {
    chosen: [..] Variant;
    all: [] Variant;
    if !arm all = X86_VARIANTS;
    else if macos all = ARM_APPLE_VARIANTS;
    else all = ARM_LINUX_VARIANTS;
    only := option("variants");
    for all {
        if windows && it.not_msvc continue;
        if only && !array_find(split(only, ","), it.name) continue;
        array_add(*chosen, it);
    }
    if !chosen.count die("no CPU variants chosen");
    return chosen;
}

// A variant's name as a C identifier: armv8.2_1 becomes armv8_2_1.
identifier :: (name: string) -> string { return replace(name, ".", "_"); }

object_extension :: () -> string { return ifx windows then "obj" else "o"; }

define :: (d: string) -> string { return ifx windows then tprint("/D%", d) else tprint("-D%", d); }

include :: (dir: string) -> string { return ifx windows then tprint("/I%", dir) else tprint("-I%", dir); }

c_standard :: () -> [] string {
    if windows return .["/std:c11"];
    return .["-std=gnu11"];
}

cxx_standard :: () -> [] string {
    if windows return .["/std:c++17", "/EHsc", "/GR"];
    return .["-std=gnu++17"];
}

// The flags every source gets, as ggml's CMake sets them for a release build.
common_flags :: () -> [..] string {
    flags: [..] string;
    if windows {
        for string.["/nologo", "/c", "/O2", "/MD", "/utf-8", "/W0", "/DNDEBUG", "/D_CRT_SECURE_NO_WARNINGS"] array_add(*flags, it);
    } else {
        for string.["-c", "-O3", "-DNDEBUG", "-fPIC", "-w"] array_add(*flags, it);
        // -fno-common: an uninitialized C global (ggml's lookup tables) is otherwise a common symbol, which `ld -r
        // -exported_symbols_list` can't hide, so each variant's table would meet the others'.
        if macos array_add(*flags, "-arch", mac_arch, "-mmacosx-version-min=11.0", "-fno-common");
    }
    array_add(*flags, define("GGML_SCHED_MAX_COPIES=4"), define("_XOPEN_SOURCE=600"));
    if begins_with(platform, "linux") array_add(*flags, define("_GNU_SOURCE"));
    if macos array_add(*flags, define("_DARWIN_C_SOURCE"));
    return flags;
}

// The instruction-set flags and the definitions of a variant, as ggml-cpu/CMakeLists.txt makes them.
variant_flags :: (v: Variant) -> flags: [..] string, definitions: [..] string {
    flags: [..] string;
    definitions: [..] string;
    has :: (feature: string) -> bool #expand { return array_find(v.features, feature); }
    add_define :: (name: string) #expand { array_add(*definitions, define(name)); }

    if arm {
        // Begin with the lowest baseline and bump it to the first version with each feature.
        march := "armv8-a";
        tags := "";
        if has("DOTPROD") { march = "armv8.2-a"; tags = tprint("%+dotprod", tags); add_define("GGML_USE_DOTPROD"); }
        if has("FP16_VECTOR_ARITHMETIC") { march = "armv8.2-a"; tags = tprint("%+fp16", tags); add_define("GGML_USE_FP16_VECTOR_ARITHMETIC"); }
        if has("SVE") { march = "armv8.2-a"; tags = tprint("%+sve", tags); add_define("GGML_USE_SVE"); }
        if has("MATMUL_INT8") { march = "armv8.6-a"; tags = tprint("%+i8mm", tags); add_define("GGML_USE_MATMUL_INT8"); }
        if has("SVE2") { march = "armv8.6-a"; tags = tprint("%+sve2", tags); add_define("GGML_USE_SVE2"); }
        if has("NOSVE") tags = tprint("%+nosve", tags);
        if has("SME") { march = "armv9.2-a"; tags = tprint("%+sme", tags); add_define("GGML_USE_SME"); }
        array_add(*flags, tprint("-march=%1%2", march, tags));
    } else if windows {
        if has("AVX512") {
            array_add(*flags, "/arch:AVX512");
            add_define("GGML_AVX512");
            if has("AVX512_VBMI") add_define("__AVX512VBMI__");
            if has("AVX512_VNNI") { add_define("__AVX512VNNI__"); add_define("GGML_AVX512_VNNI"); }
            if has("AVX512_BF16") { add_define("__AVX512BF16__"); add_define("GGML_AVX512_BF16"); }
        } else if has("AVX2") {
            array_add(*flags, "/arch:AVX2");
            add_define("GGML_AVX2"); add_define("GGML_FMA"); add_define("GGML_F16C");
        } else if has("AVX") {
            array_add(*flags, "/arch:AVX");
            add_define("GGML_AVX");
        } else if has("SSE42") {
            array_add(*flags, "/arch:SSE4.2");
            add_define("GGML_SSE42");
        }
        if has("AVX_VNNI") { add_define("__AVXVNNI__"); add_define("GGML_AVX_VNNI"); }
        if has("BMI2") { add_define("__BMI2__"); add_define("GGML_BMI2"); }
    } else {
        Pair :: struct { feature: string; options: [] string; }
        TABLE :: Pair.[
            .{"SSE42", .["-msse4.2"]}, .{"F16C", .["-mf16c"]}, .{"FMA", .["-mfma"]}, .{"BMI2", .["-mbmi2"]},
            .{"AVX", .["-mavx"]}, .{"AVX2", .["-mavx2"]}, .{"AVX_VNNI", .["-mavxvnni"]},
            .{"AVX512", .["-mavx512f", "-mavx512cd", "-mavx512vl", "-mavx512dq", "-mavx512bw"]},
            .{"AVX512_VBMI", .["-mavx512vbmi"]}, .{"AVX512_VNNI", .["-mavx512vnni"]}, .{"AVX512_BF16", .["-mavx512bf16"]},
            .{"AMX_TILE", .["-mamx-tile"]}, .{"AMX_INT8", .["-mamx-int8"]},
        ];
        for TABLE if has(it.feature) {
            array_add(*flags, ..it.options);
            add_define(tprint("GGML_%", it.feature));
        }
    }
    return flags, definitions;
}

// COFF can't make symbols local, so a variant's defined symbols get a prefix of their own instead, in every object of
// the variant, which keeps references between them intact. Its two entry points keep their names.
rename_variant_coff :: (objects: [] string, id: string, entries: [] string) -> [..] string {
    map: String_Builder;
    count := 0;
    for coff_defined_symbols(objects) {
        if array_find(entries, it) continue;
        print_to_builder(*map, "% ggml_jai_%_%\n", it, id, it);
        count += 1;
    }
    map_file := tprint("%/rename-%.txt", work, id);
    write_or_die(map_file, builder_to_string(*map));
    print("variant %: % symbols renamed\n", id, count);
    renamed: [..] string;
    for objects {
        out := tprint("%.renamed.obj", path_strip_extension(it));
        run(option_or("objcopy", "llvm-objcopy"), tprint("--redefine-syms=%", map_file), it, out);
        array_add(*renamed, out);
    }
    return renamed;
}

// The headers and license, committed in vendor/, restored here if deleted.
vendor_files :: () {
    for file_list(tprint("%/include", source)) {
        name := path_filename(it);
        target := tprint("vendor/include/%", name);
        if !file_exists(target) copy_or_die(it, target);
    }
    if !file_exists("vendor/licenses/LICENSE-ggml") copy_or_die(tprint("%/LICENSE", source), "vendor/licenses/LICENSE-ggml");
}
