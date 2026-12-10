// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// This replaces whisper.cpp's CMake build for libwhisper: two sources from whisper.cpp 1.9.6's release tarball, compiled
// against the ggml headers in ../ggml/vendor/include. ggml itself isn't in this archive. Programs link the ggml
// binding's archive beside it, which is ggml 1.0.0, the exact ggml whisper.cpp 1.9.6 ships (its ggml/ folder is
// byte for byte ggml's v1.0.0, and llama.cpp b12359's is too), so whisper and llama share one copy.
//   Linux    whisper.cpp and the C++ runtime (libstdc++, libgcc_eh, libgcc) are joined into one object in which only
//            `whisper_*` stays global; ggml's names are left for the ggml archive.
//   macOS    the same with `ld -r -exported_symbols_list`, over the system libc++.
//   Windows  the objects as they are, over the /MD runtime.
// Tools: as for ../ggml/tools/build_libs.jai. Cross-building takes the same options.
#load "../../../tools/build_common.jai";
#load "../../ggml/tools/native.jai";

VERSION :: "1.9.6";
URL     :: "https://github.com/ggml-org/whisper.cpp/archive/refs/tags/v1.9.6.tar.gz";
SHA256  :: "7ab15dc88022d2425ad94dcffd8abbf1b6d7018089b4e48d6b40780738e0b445";

SOURCES :: string.["src/whisper.cpp", "src/aneforge/whisper-aneforge.cpp"];

main :: () {
    set_working_directory(tprint("%..", #filepath));
    platform := target_platform();
    windows := begins_with(platform, "windows");
    macos := begins_with(platform, "macos");
    arch := ifx ends_with(platform, "arm64") then "arm64" else "x86_64";

    output := tprint("lib/%/%", platform, ifx windows then "whisper.lib" else "libwhisper.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    // ggml's archive comes first: its headers are here already, but the Linux archive carries a copy of its object,
    // and the tests link it. build.jai fetches the published one, or builds it.
    ggml_archive := tprint("../ggml/lib/%/%", platform, ifx windows then "ggml.lib" else "libggml.a");
    if !file_exists(ggml_archive) {
        if option("target") die("% isn't here: provide it first, for the same target", ggml_archive);
        run("jaic", "build.jai", "-interp", "--", "libs", "ggml", cwd = "../..");
    }

    work := ".build";
    source := tprint("%/whisper.cpp-%", work, VERSION);
    fetch_and_unpack(URL, SHA256, tprint("%/whisper.cpp-%.tar.gz", work, VERSION), work);
    if !file_exists("vendor/include/whisper.h") copy_or_die(tprint("%/include/whisper.h", source), "vendor/include/whisper.h");
    if !file_exists("vendor/licenses/LICENSE-whisper.cpp") copy_or_die(tprint("%/LICENSE", source), "vendor/licenses/LICENSE-whisper.cpp");

    d := ifx windows then "/D" else "-D";
    i := ifx windows then "/I" else "-I";
    flags: [..] string;
    if windows {
        for string.["/nologo", "/c", "/O2", "/MD", "/utf-8", "/W0", "/std:c++17", "/EHsc", "/GR", "/D_CRT_SECURE_NO_WARNINGS"] array_add(*flags, it);
    } else {
        for string.["-c", "-O3", "-fPIC", "-w", "-std=gnu++17"] array_add(*flags, it);
        if macos array_add(*flags, "-arch", arch, "-mmacosx-version-min=11.0");
    }
    for string.["NDEBUG", "GGML_USE_CPU", tprint("WHISPER_VERSION=\"%\"", VERSION)] array_add(*flags, tprint("%1%2", d, it));
    for string.[tprint("%/src", source), tprint("%/include", source), "../ggml/vendor/include"] array_add(*flags, tprint("%1%2", i, it));

    jobs: [..] Compile_Job;
    objects: [..] string;
    sources: [..] string;
    for SOURCES array_add(*sources, tprint("%/%", source, it));
    array_add(*sources, "tools/whisper_jai.cpp");
    array_add(*flags, tprint("%1vendor/include", i));
    for sources {
        object := tprint("%/obj-%/%.%", work, platform, path_filename(it), ifx windows then "obj" else "o");
        array_add(*jobs, compile_job(it, object, windows, flags, .[], .[]));
        array_add(*objects, object);
    }
    run_jobs(jobs);

    make_directory_if_it_does_not_exist(tprint("lib/%", platform), recursive = true);
    if file_exists(output) file_delete(output);
    if windows {
        archive_objects(objects, output);
    } else {
        merged := tprint("%/whisper-%.o", work, platform);
        if macos merge_macos(objects, merged, arch, is_whisper_api);
        else merge_linux(objects, linux_runtime(), merged, work, is_whisper_api, is_ggml_name);
        if macos {
            run(option_or("ar", "ar"), "rcs", output, merged);
        } else {
            // With a copy of ggml's object: see ggml_linux_object in ../ggml/tools/native.jai.
            run(option_or("ar", "ar"), "rcs", output, merged, ggml_linux_object(platform, work));
        }
    }
    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
}

is_whisper_api :: (name: string) -> bool { return begins_with(name, "whisper_"); }

// What the ggml archive provides.
is_ggml_name :: (name: string) -> bool { return begins_with(name, "ggml_") || begins_with(name, "gguf_"); }
