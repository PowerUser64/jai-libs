// SPDX-License-Identifier: GPL-2.0-or-later
// Builds Audacity's StaffPad code at the pinned commit as a standalone reference. Maintainers only; nothing else needs
// it. Usage, from the port's folder:
//   jaic tools/oracle/build.jai -interp -- AUDACITY_CHECKOUT OUTPUT_DIR
// AUDACITY_CHECKOUT is a clone of https://github.com/audacity/audacity at tag Audacity-3.7.9
// (86d74c770974b25188ca2f23bcce47c1181bd08a); only libraries/lib-time-and-pitch, libraries/lib-utility and
// lib-src/pffft are read. Set CXX, CC and FLAGS to change compilers or add options; FLAGS is split on spaces.
// Needs a C++17 compiler: g++ and gcc by default.
//
// It writes, into OUTPUT_DIR:
//   oracle        stock: the C library's sinf, cosf, atan2f and exp2f
//   oracle_shim   the same, with those replaced by the arithmetic in the port's math.jai (libm_shim.c)
//   oracle_sse    the code path MSVC builds take: SSE sincos and atan2 from SimdComplexConversions_sse2.h
//   oracle_nosimd pffft built with PFFFT_SIMD_DISABLE, as on a platform without SSE or NEON
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";
#import "Extensions/Environment";

// Upstream's headers lean on transitive includes that current standard libraries no longer provide.
PRELUDE :: string.["cstring", "cmath", "limits", "algorithm", "vector", "string", "optional"];

run_or_die :: (args: ..string) {
    print("$");
    for args print(" %", it);
    print("\n");
    result, out, err := run_command(..args, capture_and_return_output = true);
    if out print("%", out);
    if err print("%", err);
    if result.type != .EXITED || result.exit_code != 0 {
        print("error: % failed\n", args[0]);
        exit(1);
    }
}

setting :: (name: string, default: string) -> string {
    value := environment_variable(name);
    return ifx value then value else default;
}

main :: () {
    args := get_command_line_arguments();
    if args.count != 3 {
        print("usage: jaic tools/oracle/build.jai -interp -- AUDACITY_CHECKOUT OUTPUT_DIR\n");
        exit(2);
    }
    audacity := args[1];
    out := args[2];
    here := path_strip_filename(#file);
    cxx := setting("CXX", "g++");
    cc := setting("CC", "gcc");
    flags: [..] string;
    for split(setting("FLAGS", "-O2"), " ") if it array_add(*flags, it);

    objects := tprint("%/obj", out);
    make_directory_if_it_does_not_exist(objects, recursive = true);
    lib := tprint("%/libraries/lib-time-and-pitch", audacity);

    common: [..] string;   // what every C++ compile shares
    array_add(*common, cxx, "-std=c++17");
    array_add(*common, ..flags);
    array_add(*common, "-fno-builtin", "-DTIME_AND_PITCH_API=", "-DUTILITY_API=");
    for PRELUDE array_add(*common, "-include", it);
    array_add(*common, tprint("-I%", lib), tprint("-I%/StaffPad", lib), tprint("-I%/libraries/lib-utility", audacity), tprint("-I%/lib-src/pffft", audacity));

    sources := string.[
        tprint("%/StaffPad/TimeAndPitch.cpp", lib), tprint("%/StaffPad/FourierTransform_pffft.cpp", lib),
        tprint("%/FormantShifter.cpp", lib), tprint("%/StaffPadTimeAndPitch.cpp", lib),
        tprint("%/TimeAndPitchInterface.cpp", lib), tprint("%/AudioContainer.cpp", lib),
        tprint("%/DummyFormantShifterLogger.cpp", lib), tprint("%/FormantShifterLogger.cpp", lib),
        tprint("%stubs.cpp", here), tprint("%harness.cpp", here),
    ];

    // Compiles every C++ source with `extra`, naming each object <source>.<suffix>.o. Returns the objects.
    compile_all :: (suffix: string, extra: [] string) -> [] string #expand {
        result: [..] string;
        for sources {
            object := tprint("%/%.%.o", objects, path_filename(it), suffix);
            command: [..] string;
            array_add(*command, ..common);
            array_add(*command, ..extra);
            array_add(*command, "-c", it, "-o", object);
            run_or_die(..command);
            array_add(*result, object);
        }
        return result;
    }
    stock := compile_all("stock", .[]);
    sse := compile_all("sse", .["-DUSE_SSE2_COMPLEX=1"]);

    compile_c :: (source: string, object: string, extra: ..string) #expand {
        command: [..] string;
        array_add(*command, cc);
        array_add(*command, ..flags);
        array_add(*command, "-fno-builtin");
        array_add(*command, ..extra);
        array_add(*command, "-c", source, "-o", object);
        run_or_die(..command);
    }
    pffft := tprint("%/obj/pffft.o", out);
    pffft_nosimd := tprint("%/obj/pffft_nosimd.o", out);
    shim := tprint("%/obj/libm_shim.o", out);
    compile_c(tprint("%/lib-src/pffft/pffft.c", audacity), pffft);
    compile_c(tprint("%/lib-src/pffft/pffft.c", audacity), pffft_nosimd, "-DPFFFT_SIMD_DISABLE");
    compile_c(tprint("%libm_shim.c", here), shim);

    link :: (name: string, parts: ..[] string) #expand {
        command: [..] string;
        array_add(*command, cxx);
        for parts array_add(*command, ..it);
        array_add(*command, "-lm", "-o", tprint("%/%", out, name));
        run_or_die(..command);
    }
    link("oracle", stock, .[pffft]);
    link("oracle_shim", stock, .[pffft, shim]);
    link("oracle_sse", sse, .[pffft]);
    link("oracle_nosimd", stock, .[pffft_nosimd]);
    print("wrote oracle, oracle_shim, oracle_sse and oracle_nosimd to %\n", out);
}
