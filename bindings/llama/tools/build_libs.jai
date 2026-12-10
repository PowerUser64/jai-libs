// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// This replaces llama.cpp's CMake build for libllama: src/ and src/models/ from llama.cpp b12359's release tarball
// (llama.cpp's version 1.0.0), compiled against the ggml headers in ../ggml/vendor/include. ggml itself isn't in
// this archive: programs link the ggml binding's archive beside it, which is ggml 1.0.0, the exact ggml llama.cpp b12359
// ships (its ggml/ folder is byte for byte ggml's v1.0.0, as whisper.cpp 1.9.6's is), so llama and whisper share one copy.
// libllama has no third-party code of its own: the vendor/ folder (httplib, json, miniaudio, stb) is for llama.cpp's
// tools, which aren't built.
//   Linux    libllama and the C++ runtime (libstdc++, libgcc_eh, libgcc) are joined into one object in which only
//            `llama_*` stays global; ggml's names are left for the ggml archive.
//   macOS    the same with `ld -r -exported_symbols_list`, over the system libc++.
//   Windows  the objects as they are, over the /MD runtime.
// Tools: as for ../ggml/tools/build_libs.jai. Cross-building takes the same options, and `jobs=N` too.
#load "../../../tools/build_common.jai";
#load "../../ggml/tools/native.jai";

TAG     :: "b12359";
VERSION :: "1.0.0";           // what llama.cpp's CMakeLists.txt says at that tag
COMMIT  :: "b1b770d90";       // the tag's commit, as llama.cpp's build records it
URL     :: "https://github.com/ggml-org/llama.cpp/archive/refs/tags/b12359.tar.gz";
SHA256  :: "e2eadc0fd06f81abea3b8012584e67bea3b403d91bcd1b3072b656cbcb2fb4bb";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    platform := target_platform();
    windows := begins_with(platform, "windows");
    macos := begins_with(platform, "macos");
    arch := ifx ends_with(platform, "arm64") then "arm64" else "x86_64";

    output := tprint("lib/%/%", platform, ifx windows then "llama.lib" else "libllama.a");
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
    source := tprint("%/llama.cpp-%", work, TAG);
    if !file_exists(tprint("%/src/llama.cpp", source)) fetch_and_unpack(URL, SHA256, tprint("%/llama.cpp-%.tar.gz", work, TAG), work);
    if !file_exists("vendor/include/llama.h") copy_or_die(tprint("%/include/llama.h", source), "vendor/include/llama.h");
    if !file_exists("vendor/licenses/LICENSE-llama.cpp") copy_or_die(tprint("%/LICENSE", source), "vendor/licenses/LICENSE-llama.cpp");

    generated := tprint("%/gen-%", work, platform);
    write_or_die(tprint("%/llama-version.h", generated), tprint("#pragma once\n\n#define LLAMA_VERSION \"%\"\n#define LLAMA_COMMIT  \"%\"\n", VERSION, COMMIT));

    d := ifx windows then "/D" else "-D";
    i := ifx windows then "/I" else "-I";
    flags: [..] string;
    if windows {
        for string.["/nologo", "/c", "/O2", "/MD", "/utf-8", "/W0", "/bigobj", "/std:c++17", "/EHsc", "/GR", "/D_CRT_SECURE_NO_WARNINGS"] array_add(*flags, it);
    } else {
        for string.["-c", "-O3", "-fPIC", "-w", "-std=gnu++17"] array_add(*flags, it);
        if macos array_add(*flags, "-arch", arch, "-mmacosx-version-min=11.0");
    }
    for string.["NDEBUG", "GGML_USE_CPU", "LLAMA_BUILD"] array_add(*flags, tprint("%1%2", d, it));
    for string.[tprint("%/src", source), generated, tprint("%/include", source), "../ggml/vendor/include"] array_add(*flags, tprint("%1%2", i, it));

    sources: [..] string;
    for file_list(tprint("%/src", source)) if ends_with(it, ".cpp") array_add(*sources, copy_string(it));
    for file_list(tprint("%/src/models", source)) if ends_with(it, ".cpp") array_add(*sources, copy_string(it));
    quick_sort(sources, compare);
    if sources.count < 150 die("only found % llama.cpp sources", sources.count);
    array_add(*sources, "tools/llama_jai.cpp");
    array_add(*flags, tprint("%1vendor/include", i));

    jobs: [..] Compile_Job;
    objects: [..] string;
    for sources {
        sub := ifx contains(it, "/models/") then "models-" else "";
        object := tprint("%/obj-%/%", work, platform, tprint("%1%2.%3", sub, path_filename(it), ifx windows then "obj" else "o"));
        array_add(*jobs, compile_job(it, object, windows, flags, .[], .[]));
        array_add(*objects, object);
    }
    print("% sources\n", sources.count);
    run_jobs(jobs, reuse = option("reuse") == "yes");

    make_directory_if_it_does_not_exist(tprint("lib/%", platform), recursive = true);
    if file_exists(output) file_delete(output);
    if windows {
        archive_objects(objects, output);
    } else {
        merged := tprint("%/llama-%.o", work, platform);
        if macos merge_macos(objects, merged, arch, is_llama_api);
        else merge_linux(objects, linux_runtime(), merged, work, is_llama_api, is_ggml_name);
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

is_llama_api :: (name: string) -> bool { return begins_with(name, "llama_"); }

// What the ggml archive provides.
is_ggml_name :: (name: string) -> bool { return begins_with(name, "ggml_") || begins_with(name, "gguf_"); }
