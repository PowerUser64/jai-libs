// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// This replaces libgit2's CMake build. The source lists below are the ones its CMakeLists.txt files glob, and the
// generated headers (git2_features.h, PCRE2's config.h) are written here for each platform, with the answers CMake's
// checks give there. Nothing but a C compiler is needed:
//   Linux    cc, ar, ld, objcopy, nm, readelf.
//   macOS    Xcode Command Line Tools.
//   Windows  A Visual Studio prompt (cl, lib).
//
// What's in the archive: libgit2 with its bundled zlib, llhttp, PCRE2 (for regular expressions), xdiff and SHA-1
// collision detection, built-in SHA-256 code (for hashing only: the SHA-256 object format is an experimental build
// option of libgit2 that changes its API, and is off), and tools/git2_jai.c, a few non-variadic wrappers this binding
// calls. TLS, for HTTPS:
//   Linux    mbedTLS, built here from its release and bundled. Certificates come from the system's CA bundle at run time.
//   macOS    SecureTransport, from the system's Security framework.
//   Windows  WinHTTP, from the system.
// SSH is libgit2's `exec` backend (USE_SSH=exec in cmake/SelectSSH.cmake), which runs the system's `ssh` program at run
// time, so nothing is linked for it. Not in it: libssh2, NTLM and Negotiate on Linux and macOS (no ntlmclient, no GSSAPI),
// iconv on anything but macOS (where the system's is used, as upstream does, for file names in decomposed Unicode).
//
// Symbols: on Linux and macOS everything is merged into one relocatable object in which only names starting `git_`,
// `giterr_` and `git2_jai_` stay global, so the bundled zlib, mbedTLS, PCRE2, llhttp and xdiff can't clash with other
// copies in a program (jacket's own HTTP module links mbedTLS, for one). COFF has no such step, so on Windows zlib is
// compiled with Z_PREFIX (its names become `z_deflate` and so on) and the other bundled names stay as they are.
//
// To cross-build for Linux, put a `cc` and `ar` for the target first on PATH, name the target and its other tools:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64 ld=ld.lld objcopy=llvm-objcopy nm=llvm-nm readelf=llvm-readelf
// `jobs=N` sets how many compilers run at once (default 8).
#load "../../../tools/build_common.jai";
#import "Sort";

VERSION :: "1.9.7";
URL :: "https://github.com/libgit2/libgit2/archive/refs/tags/v1.9.7.tar.gz";
SHA256 :: "1a4fbe7589e814777ae76b64734ad80f4ecad22cd33a22682a2aaea4ae5375e7";

// Linux only. The 3.6 long-term-support branch: libgit2 1.9 is written against mbedTLS 2 and 3, not 4.
// When updating, look again at what MBEDTLS_NO_UDBL_DIVISION does to timing: see "Maintainers" in README.md.
MBEDTLS_VERSION :: "3.6.8";
MBEDTLS_URL :: "https://github.com/Mbed-TLS/mbedtls/archive/refs/tags/mbedtls-3.6.8.tar.gz";
MBEDTLS_SHA256 :: "245c192db137c25224b02f72c06f77144d1f2f29823648a022e20fc159b45260";

// Prefixes of the names left global in the merged object on Linux and macOS.
PUBLIC_PREFIXES :: string.["git_", "giterr_", "git2_jai_"];

Source_Group :: struct {
    name: string; // the object folder
    sources: [..] string;
    flags: [..] string;
}

main :: () {
    set_working_directory(tprint("%..", #filepath));

    platform := host_platform();
    if option("target") platform = option("target");
    windows := begins_with(platform, "windows");
    macos := begins_with(platform, "macos");
    linux := begins_with(platform, "linux");

    output := tprint("lib/%/%", platform, ifx windows then "git2.lib" else "libgit2.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    work := ".build";
    upstream := tprint("%/libgit2-%", work, VERSION);
    fetch_and_unpack(URL, SHA256, tprint("%/libgit2-%.tar.gz", work, VERSION), work);
    mbedtls := tprint("%/mbedtls-mbedtls-%", work, MBEDTLS_VERSION);
    if linux fetch_and_unpack(MBEDTLS_URL, MBEDTLS_SHA256, tprint("%/mbedtls-%.tar.gz", work, MBEDTLS_VERSION), work);

    vendor_headers(upstream, mbedtls, linux);

    gen := tprint("%/gen-%", work, platform);
    make_directory_if_it_does_not_exist(gen, recursive = true);
    write_features_header(upstream, gen, platform);
    write_pcre2_config(upstream, gen, windows);
    if linux write_entire_file(tprint("%/git2_mbedtls_config.h", gen), MBEDTLS_USER_CONFIG);
    // SHA-1 collision detection needs three defines before its first include, two of them strings, which are awkward to
    // quote for every compiler; so each of its files is compiled through a wrapper that defines them.
    for string.["sha1", "ubc_check"] {
        wrapper := tprint("#define SHA1DC_NO_STANDARD_INCLUDES 1\n#define SHA1DC_CUSTOM_INCLUDE_SHA1_C \"git2_util.h\"\n#define SHA1DC_CUSTOM_INCLUDE_UBC_CHECK_C \"git2_util.h\"\n#include \"../libgit2-%/src/util/hash/sha1dc/%.c\"\n", VERSION, it);
        write_entire_file(tprint("%/sha1dc_%.c", gen, it), wrapper);
    }

    D := ifx windows then "/D" else "-D";
    I := ifx windows then "/I" else "-I";
    deps := tprint("%/deps", upstream);

    // Defines every group shares, as CMake's DefaultCFlags and the Select*.cmake files set them.
    common: [..] string;
    if windows {
        for string.["WIN32", "_WIN32_WINNT=0x0600", "_CRT_SECURE_NO_DEPRECATE", "_CRT_NONSTDC_NO_DEPRECATE", "_SCL_SECURE_NO_WARNINGS", "_CRT_SECURE_NO_WARNINGS"]
            array_add(*common, tprint("%1%2", D, it));
        array_add(*common, "/W0", "/utf-8");
    } else {
        array_add(*common, tprint("%_GNU_SOURCE", D), "-w", "-fno-strict-aliasing");
        // No assembly is compiled, but this keeps any stray object from marking the merged one as needing an
        // executable stack.
        if linux array_add(*common, "-Wa,--noexecstack");
    }
    // zlib's names get a z_ prefix everywhere, which matters on Windows, where nothing else hides them. PCRE2 is linked
    // statically, with no import or export decoration.
    for string.["Z_PREFIX", "PCRE2_STATIC", "PCRE2_EXPORT=", "PCRE2_EXP_DECL=", "PCRE2_EXP_DEFN="] array_add(*common, tprint("%1%2", D, it));

    // What libgit2's own code is compiled with: its include folders, the generated headers and its dependencies'.
    git_flags: [..] string;
    array_add(*git_flags, ..common);
    for string.["src/libgit2", "src/util", "include"] array_add(*git_flags, tprint("%1%2/%3", I, upstream, it));
    array_add(*git_flags, tprint("%1%2", I, gen));
    for string.["zlib", "llhttp", "pcre2", "xdiff"] array_add(*git_flags, tprint("%1%2/%3", I, deps, it));
    if linux {
        array_add(*git_flags, tprint("-I%/include", mbedtls));
        // The same mbedTLS configuration as the library itself: threading changes the size of its structures.
        array_add(*git_flags, "-DMBEDTLS_USER_CONFIG_FILE=\"git2_mbedtls_config.h\"");
    }

    groups: [..] Source_Group;

    zlib := array_add(*groups);
    zlib.name = "zlib";
    add_matching(*zlib.sources, tprint("%/zlib", deps), ".c");
    array_add(*zlib.flags, ..common);
    for string.["NO_VIZ", "STDC", "NO_GZIP", "HAVE_SYS_TYPES_H", "HAVE_STDINT_H", "HAVE_STDDEF_H"] array_add(*zlib.flags, tprint("%1%2", D, it));
    array_add(*zlib.flags, tprint("%1%2/zlib", I, deps));

    llhttp := array_add(*groups);
    llhttp.name = "llhttp";
    add_matching(*llhttp.sources, tprint("%/llhttp", deps), ".c");
    array_add(*llhttp.flags, ..common);
    array_add(*llhttp.flags, tprint("%1%2/llhttp", I, deps));

    pcre2 := array_add(*groups);
    pcre2.name = "pcre2";
    for PCRE2_SOURCES array_add(*pcre2.sources, tprint("%/pcre2/%", deps, it));
    array_add(*pcre2.flags, ..common);
    array_add(*pcre2.flags, tprint("%HAVE_CONFIG_H", D), tprint("%PCRE2_CODE_UNIT_WIDTH=8", D));
    array_add(*pcre2.flags, tprint("%1%2/pcre2", I, gen), tprint("%1%2/pcre2", I, deps));

    xdiff := array_add(*groups);
    xdiff.name = "xdiff";
    add_matching(*xdiff.sources, tprint("%/xdiff", deps), ".c");
    array_add(*xdiff.flags, ..git_flags);

    util := array_add(*groups);
    util.name = "util";
    add_matching(*util.sources, tprint("%/src/util", upstream), ".c");
    add_matching(*util.sources, tprint("%/src/util/allocators", upstream), ".c");
    add_matching(*util.sources, tprint("%/src/util/%", upstream, ifx windows then "win32" else "unix"), ".c");
    array_add(*util.sources, tprint("%/src/util/hash/collisiondetect.c", upstream));
    array_add(*util.sources, tprint("%/sha1dc_sha1.c", gen), tprint("%/sha1dc_ubc_check.c", gen));
    array_add(*util.sources, tprint("%/src/util/hash/builtin.c", upstream));
    array_add(*util.sources, tprint("%/src/util/hash/rfc6234/sha224-256.c", upstream));
    array_add(*util.flags, ..git_flags);

    git := array_add(*groups);
    git.name = "libgit2";
    add_matching(*git.sources, tprint("%/src/libgit2", upstream), ".c");
    add_matching(*git.sources, tprint("%/src/libgit2/streams", upstream), ".c");
    add_matching(*git.sources, tprint("%/src/libgit2/transports", upstream), ".c");
    array_add(*git.sources, "tools/git2_jai.c");
    array_add(*git.flags, ..git_flags);

    if linux {
        tls := array_add(*groups);
        tls.name = "mbedtls";
        add_matching(*tls.sources, tprint("%/library", mbedtls), ".c");
        array_add(*tls.flags, ..common);
        array_add(*tls.flags, tprint("-I%/include", mbedtls), tprint("-I%/library", mbedtls), tprint("-I%", gen));
        array_add(*tls.flags, "-DMBEDTLS_USER_CONFIG_FILE=\"git2_mbedtls_config.h\"");
    }

    check_counts(groups, linux);

    // Each group's objects go in their own folder: libgit2 has sources with the same base name in different folders
    // (util/thread.c and util/win32/thread.c, for one).
    objects_root := tprint("%/obj-%", work, platform);
    jobs: [..] Compile_Job;
    for group: groups {
        for source: group.sources {
            sub := "";
            if contains(source, "/win32/") sub = "/win32";
            else if contains(source, "/unix/") sub = "/unix";
            else if contains(source, "/streams/") sub = "/streams";
            else if contains(source, "/transports/") sub = "/transports";
            else if contains(source, "/allocators/") sub = "/allocators";
            else if contains(source, "/hash/") sub = "/hash";
            dir := tprint("%1/%2%3", objects_root, group.name, sub);
            job := array_add(*jobs);
            job.source = source;
            job.flags = group.flags;
            job.object = tprint("%/%.%", dir, path_strip_extension(path_filename(source)), ifx windows then "obj" else "o");
        }
    }
    seen: [..] string;
    for jobs {
        if array_find(seen, it.object) die("two sources would both compile to %: give one its own folder in this script", it.object);
        array_add(*seen, it.object);
    }
    print("% sources\n", jobs.count);
    compile_all(jobs, macos);

    objects: [..] string;
    for jobs array_add(*objects, it.object);

    if windows {
        archive_objects(objects, output);
    } else {
        merged := tprint("%/git2-%.o", work, platform);
        if macos merge_macos(objects, merged, work, platform);
        else merge_linux(objects, merged, work, platform);
        archive_objects(.[merged], output);
        if linux check_glibc_symbols(output);
        if platform == "linux-x64" check_needs_no_libgcc(output);
    }

    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
}

// deps/pcre2/CMakeLists.txt's PCRE2_SOURCES.
PCRE2_SOURCES :: string.[
    "pcre2_auto_possess.c", "pcre2_chartables.c", "pcre2_chkdint.c", "pcre2_compile.c", "pcre2_compile_cgroup.c",
    "pcre2_compile_class.c", "pcre2_config.c", "pcre2_context.c", "pcre2_convert.c", "pcre2_dfa_match.c",
    "pcre2_error.c", "pcre2_extuni.c", "pcre2_find_bracket.c", "pcre2_maketables.c", "pcre2_match.c",
    "pcre2_match_data.c", "pcre2_match_next.c", "pcre2_newline.c", "pcre2_ord2utf.c", "pcre2_pattern_info.c",
    "pcre2_script_run.c", "pcre2_serialize.c", "pcre2_string_utils.c", "pcre2_study.c", "pcre2_substitute.c",
    "pcre2_substring.c", "pcre2_tables.c", "pcre2_ucd.c", "pcre2_valid_utf.c", "pcre2_xclass.c",
];

// Added to mbedTLS's default configuration. libgit2 shares one TLS configuration and random generator between all
// connections, which may run on several threads at once, and PSA (which TLS 1.3 uses) requires the locking too.
MBEDTLS_USER_CONFIG :: #string END
// Written by bindings/git2/tools/build_libs.jai.
#define MBEDTLS_THREADING_C
#define MBEDTLS_THREADING_PTHREAD
// Divides big numbers without the compiler's 128-bit division, which is a call into libgcc. See check_needs_no_libgcc.
#define MBEDTLS_NO_UDBL_DIVISION
END

// How many files each group has in this version, so a change upstream stops the build rather than going unseen.
check_counts :: (groups: [] Source_Group, linux: bool) {
    // util's count includes the platform folder: 3 unix files or 12 win32 ones.
    for groups {
        want := -1;
        if it.name == "zlib" want = 9;
        if it.name == "llhttp" want = 3;
        if it.name == "pcre2" want = 30;
        if it.name == "xdiff" want = 7;
        if it.name == "libgit2" want = 132;
        if it.name == "mbedtls" want = 109;
        if it.name == "util" {
            unix := 0;
            for s: it.sources if contains(s, "/unix/") unix += 1;
            want = ifx unix then 37 else 46;
        }
        if want >= 0 && it.sources.count != want {
            die("% has % sources, expected %: check this script's lists against upstream's CMakeLists.txt", it.name, it.sources.count, want);
        }
    }
}

// Appends the files in `dir` (not below it) ending in `suffix`, sorted, as CMake's file(GLOB) and list(SORT) do.
add_matching :: (list: *[..] string, dir: string, suffix: string) {
    found: [..] string;
    for file_list(dir) {
        path := replace(it, "\\", "/");
        if ends_with(path, suffix) array_add(*found, path);
    }
    if !found.count die("no % files in %", suffix, dir);
    quick_sort(found, compare_strings);
    array_add(list, ..found);
}

// ---- Generated headers -----------------------------------------------------------------------------------------

// What CMake's checks find on each platform, for src/util/git2_features.h.in.
write_features_header :: (upstream: string, gen: string, platform: string) {
    on: [..] string;
    array_add(*on, "GIT_THREADS", "GIT_ARCH_64", "GIT_USE_NSEC", "GIT_REGEX_BUILTIN", "GIT_HTTPS",
        "GIT_HTTPPARSER_BUILTIN", "GIT_SHA1_COLLISIONDETECT", "GIT_SHA256_BUILTIN", "GIT_COMPRESSION_BUILTIN",
        // cmake/SelectSSH.cmake's USE_SSH=exec: libgit2 runs the system's `ssh` program. Nothing is linked for it.
        "GIT_SSH", "GIT_SSH_EXEC");
    if begins_with(platform, "linux") {
        // getentropy has been in glibc since 2.25; qsort_r since 2.8.
        array_add(*on, "GIT_USE_STAT_MTIM", "GIT_USE_FUTIMENS", "GIT_QSORT_GNU", "GIT_MBEDTLS",
            "GIT_RAND_GETENTROPY", "GIT_RAND_GETLOADAVG", "GIT_IO_POLL", "GIT_IO_SELECT");
    } else if begins_with(platform, "macos") {
        // getentropy isn't in unistd.h on macOS, where CMake looks for it, so rand.c reads /dev/urandom instead.
        array_add(*on, "GIT_USE_STAT_MTIMESPEC", "GIT_USE_FUTIMENS", "GIT_QSORT_BSD", "GIT_SECURE_TRANSPORT",
            "GIT_USE_ICONV", "GIT_RAND_GETLOADAVG", "GIT_IO_POLL", "GIT_IO_SELECT");
    } else {
        array_add(*on, "GIT_WINHTTP", "GIT_QSORT_MSC", "GIT_IO_WSAPOLL");
    }
    configure(tprint("%/src/util/git2_features.h.in", upstream), tprint("%/git2_features.h", gen), on, .[]);
}

// deps/pcre2/CMakeLists.txt's settings, and its checks' answers.
write_pcre2_config :: (upstream: string, gen: string, windows: bool) {
    on: [..] string;
    array_add(*on, "SUPPORT_PCRE2_8", "SUPPORT_UNICODE", "HAVE_ASSERT_H", "HAVE_SYS_STAT_H", "HAVE_SYS_TYPES_H");
    if windows array_add(*on, "HAVE_WINDOWS_H", "HAVE_BUILTIN_ASSUME");
    else array_add(*on, "HAVE_DIRENT_H", "HAVE_UNISTD_H", "HAVE_BUILTIN_MUL_OVERFLOW", "HAVE_BUILTIN_UNREACHABLE");
    values := string.[
        "PCRE2_LINK_SIZE", "2", "PCRE2_HEAP_LIMIT", "20000000", "PCRE2_MATCH_LIMIT", "10000000",
        "PCRE2_MATCH_LIMIT_DEPTH", "MATCH_LIMIT", "PCRE2_MAX_VARLOOKBEHIND", "255", "NEWLINE_DEFAULT", "2",
        "PCRE2_PARENS_NEST_LIMIT", "250", "PCRE2GREP_BUFSIZE", "20480", "PCRE2GREP_MAX_BUFSIZE", "1048576",
    ];
    make_directory_if_it_does_not_exist(tprint("%/pcre2", gen));
    configure(tprint("%/deps/pcre2/config.h.in", upstream), tprint("%/pcre2/config.h", gen), on, values);
}

// CMake's configure_file: `#cmakedefine NAME [value]` becomes `#define NAME [value]` for the names in `on` and a
// comment otherwise, and `@NAME@` becomes its value from the pairs in `values`. Dies on a name with no value.
configure :: (input: string, output: string, on: [] string, values: [] string) {
    text, ok := read_entire_file(input);
    if !ok die("cannot read %", input);
    used: [..] string;
    builder: String_Builder;
    print_to_builder(*builder, "/* Written by bindings/git2/tools/build_libs.jai from %. */\n", path_filename(input));
    for line: split(text, "\n") {
        trimmed := trim(line);
        if begins_with(trimmed, "#cmakedefine ") {
            rest := trim(slice(trimmed, 13, trimmed.count - 13));
            name := rest;
            space := find_index_from_left(rest, " ");
            if space >= 0 name = slice(rest, 0, space);
            if array_find(on, name) {
                print_to_builder(*builder, "#define %\n", rest);
                array_add(*used, name);
            } else {
                print_to_builder(*builder, "/* #undef % */\n", name);
            }
            continue;
        }
        out := line;
        while true {
            at := find_index_from_left(out, "@");
            if at < 0 break;
            close_at := find_index_from_left(slice(out, at + 1, out.count - at - 1), "@");
            if close_at < 0 break;
            name := slice(out, at + 1, close_at);
            value := "";
            found := false;
            for i: 0..values.count / 2 - 1 if values[i * 2] == name {
                value = values[i * 2 + 1];
                found = true;
            }
            if !found die("% names @%@, which this script gives no value", input, name);
            out = tprint("%1%2%3", slice(out, 0, at), value, slice(out, at + close_at + 2, out.count - at - close_at - 2));
        }
        print_to_builder(*builder, "%\n", out);
    }
    for on if !array_find(used, it) die("% has no #cmakedefine %", input, it);
    write_entire_file(output, builder_to_string(*builder));
}

// The public headers, as installed, and the licenses.
vendor_headers :: (upstream: string, mbedtls: string, linux: bool) {
    for string.["vendor/include/git2/sys", "vendor/licenses"] make_directory_if_it_does_not_exist(it, recursive = true);
    copy_file(tprint("%/include/git2.h", upstream), "vendor/include/git2.h");
    count := 0;
    for sub: string.["git2", "git2/sys"] for file_list(tprint("%/include/%", upstream, sub)) {
        if !ends_with(it, ".h") continue;
        copy_file(it, tprint("vendor/include/%/%", sub, path_filename(it)));
        count += 1;
    }
    if count < 80 die("only % public headers in %/include", count, upstream);
    copy_file(tprint("%/COPYING", upstream), "vendor/licenses/libgit2-COPYING");
    copy_file(tprint("%/deps/llhttp/LICENSE-MIT", upstream), "vendor/licenses/llhttp-LICENSE-MIT");
    copy_file(tprint("%/deps/pcre2/LICENCE.md", upstream), "vendor/licenses/pcre2-LICENCE.md");
    copy_file(tprint("%/deps/zlib/LICENSE", upstream), "vendor/licenses/zlib-LICENSE");
    if linux copy_file(tprint("%/LICENSE", mbedtls), "vendor/licenses/mbedtls-LICENSE");
}

// ---- Compiling, in parallel -------------------------------------------------------------------------------------

Compile_Job :: struct {
    source: string;
    object: string;
    flags: [] string;
}

// Compiles every job, `jobs=N` at a time, with the same compiler and flags as `compile_c` in build_common.jai. Dies
// on the first failure, after the running ones finish.
compile_all :: (jobs: [] Compile_Job, macos: bool) {
    limit := 8;
    if option("jobs") limit = max(1, string_to_int(option("jobs")));
    Running :: struct {
        process: Process;
        job: *Compile_Job;
    };
    running: [..] *Running;
    next := 0;
    failed := false;
    done := 0;
    while next < jobs.count || running.count {
        while !failed && next < jobs.count && running.count < limit {
            job := *jobs[next];
            next += 1;
            make_directory_if_it_does_not_exist(path_strip_filename(job.object), recursive = true);
            args: [..] string;
            #if OS == .WINDOWS {
                array_add(*args, "cl", "/nologo", "/c", "/O2", "/MD", tprint("/Fo%", job.object));
            } else {
                array_add(*args, "cc");
                if macos array_add(*args, "-mmacosx-version-min=11.0");
                array_add(*args, "-c", "-O2", "-fPIC", "-o", job.object);
            }
            array_add(*args, ..job.flags);
            array_add(*args, job.source);
            r := New(Running);
            r.job = job;
            if !create_process(*r.process, ..args) die("could not start % for %", args[0], job.source);
            array_add(*running, r);
        }
        if !failed && next >= jobs.count && !running.count break;
        i := 0;
        while i < running.count {
            r := running[i];
            ok, result := get_process_result(*r.process, 0);
            if ok && result.type == .STILL_RUNNING {
                i += 1;
                continue;
            }
            deinit(*r.process);
            if !ok || result.type != .EXITED || result.exit_code != 0 {
                print("error: compiling % failed (%)\n", r.job.source, result);
                failed = true;
            } else {
                done += 1;
                if done % 50 == 0 print("compiled % of %\n", done, jobs.count);
            }
            array_unordered_remove_by_index(*running, i);
        }
        if failed && !running.count break;
        sleep_milliseconds(5);
    }
    if failed die("compiling failed");
    print("compiled % files\n", done);
}

// ---- Merging and checking ----------------------------------------------------------------------------------------

is_public :: (name: string) -> bool {
    for PUBLIC_PREFIXES if begins_with(name, it) return true;
    return false;
}

// `nm -g` on `path`: the names of the global definitions (or, with `undefined`, the undefined names), without macOS's
// leading underscore.
symbols :: (path: string, macos: bool, undefined := false) -> [] string {
    tool := option_or("nm", "nm");
    args: [..] string;
    array_add(*args, tool, "-g");
    if undefined array_add(*args, "-u");
    else if macos array_add(*args, "-U");
    else array_add(*args, "--defined-only");
    array_add(*args, path);
    result, out, err := run_command(..args, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("% failed on %: %", tool, path, err);
    names: [..] string;
    for line: split(out, "\n") {
        fields: [..] string;
        for split(line, " ") if it.count array_add(*fields, it);
        if !fields.count continue;
        if !undefined && fields.count < 3 continue;
        name := fields[fields.count - 1];
        if ends_with(name, ":") continue; // an archive member's heading
        if macos {
            if !begins_with(name, "_") continue;
            name = slice(name, 1, name.count - 1);
        }
        array_add_if_unique(*names, name);
    }
    return names;
}

// The public names among the objects' global definitions, written one per line to `keep`, with macOS's underscore.
write_keep_list :: (objects: [] string, keep: string, macos: bool) -> int {
    builder: String_Builder;
    seen: [..] string;
    for object: objects for symbols(object, macos) {
        if !is_public(it) || array_find(seen, it) continue;
        array_add(*seen, it);
        print_to_builder(*builder, "%1%2\n", ifx macos then "_" else "", it);
    }
    write_entire_file(keep, builder_to_string(*builder));
    if seen.count < 800 die("only % public names in the objects", seen.count);
    return seen.count;
}

// `ld -r` without --gc-sections, which on binutils 2.38 damages unwind tables (see the jai-bindings skill).
merge_linux :: (objects: [] string, merged: string, work: string, platform: string) {
    keep := tprint("%/keep-%.txt", work, platform);
    public := write_keep_list(objects, keep, macos = false);
    joined := tprint("%/git2-%-all.o", work, platform);
    args: [..] string;
    array_add(*args, option_or("ld", "ld"), "-r", "-z", "noexecstack", "-o", joined);
    array_add(*args, ..objects);
    run(..args);
    run(option_or("objcopy", "objcopy"), "--strip-debug", tprint("--keep-global-symbols=%", keep), joined, merged);
    check_exports(merged, public, macos = false);
    check_stack_not_executable(merged);
}

// Everything not listed becomes local when `ld -r` is given a list.
merge_macos :: (objects: [] string, merged: string, work: string, platform: string) {
    keep := tprint("%/keep-%.txt", work, platform);
    public := write_keep_list(objects, keep, macos = true);
    args: [..] string;
    array_add(*args, "ld", "-r", "-o", merged, "-exported_symbols_list", keep);
    array_add(*args, ..objects);
    run(..args);
    check_exports(merged, public, macos = true);
}

// Fails unless every global definition left in `path` is a public name, and all of them are there.
check_exports :: (path: string, public: int, macos: bool) {
    names := symbols(path, macos);
    for names if !is_public(it) die("% is still global in %", it, path);
    if names.count != public die("% public names in the objects, but % global definitions in %", public, names.count, path);
    print("% global symbols, all prefixed %\n", names.count, PUBLIC_PREFIXES);
}

// Fails if the object asks for an executable stack: a .note.GNU-stack section with the X flag.
check_stack_not_executable :: (path: string) {
    tool := option_or("readelf", "readelf");
    result, out, err := run_command(tool, "-S", "-W", path, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("% failed on %: %", tool, path, err);
    for line: split(out, "\n") {
        if !contains(line, ".note.GNU-stack") continue;
        fields: [..] string;
        for split(line, " ") if it.count array_add(*fields, it);
        // [Nr] Name Type Address Off Size ES Flg Lk Inf Al. With no flags, Flg is missing and that place is ES's, a number.
        if fields.count >= 4 && contains(fields[fields.count - 4], "X") die("% asks for an executable stack", path);
        print("the stack stays non-executable\n");
        return;
    }
    die("% has no .note.GNU-stack, so linkers would make the stack executable", path);
}

// Fails if the archive needs glibc symbols newer than the oldest supported systems have, such as C23's __isoc23_strtol.
check_glibc_symbols :: (archive: string) {
    for symbols(archive, macos = false, undefined = true) {
        if begins_with(it, "__isoc23_") {
            file_delete(archive); // so nothing goes on to use it
            die("% needs % from a newer glibc: build it on an older system, or with zig cc -target ...-linux-gnu.2.28", archive, it);
        }
    }
    print("no __isoc23_ symbols needed\n");
}

// `name=value` from the command line, or "".
option :: (name: string) -> string {
    prefix := tprint("%=", name);
    for get_command_line_arguments() if begins_with(it, prefix) return slice(it, prefix.count, it.count - prefix.count);
    return "";
}

option_or :: (name: string, fallback: string) -> string {
    value := option(name);
    return ifx value then value else fallback;
}
