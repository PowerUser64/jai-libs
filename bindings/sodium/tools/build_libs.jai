// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// This replaces libsodium's autotools and MSVC projects: every .c (and, on x64 Unix, .S) file under src/libsodium is
// compiled with `compile_c`, with the defines upstream's build.zig and builds/msvc use for each platform. Nothing but a
// C compiler is needed:
//   Linux    cc, ar, ld, objcopy, nm, readelf.
//   macOS    Xcode Command Line Tools.
//   Windows  A Visual Studio prompt (cl, lib).
//
// The release tarball is checked against SHA256 below. That hash was taken from a tarball whose minisign signature
// verified against libsodium's published key, RWQf6LRCGA9i53mlYecO4IzT51TGPpvWucNSCh1CBM0QTaLn73Y7GFO3.
//
// SIMD: libsodium compiles its SSE2, SSSE3, SSE4.1, AVX2 and AVX-512F code (BLAKE2b, Argon2, ChaCha20, Salsa20,
// Poly1305, AES-GCM, AEGIS) and its ARM Crypto code with per-function target pragmas, so every file gets the same flags
// and the archive still runs on a CPU without those extensions. `sodium_init` asks the CPU what it has and picks an
// implementation for each primitive. What makes that work is the HAVE_*INTRIN_H defines below: without them the fast
// files compile to nothing and every CPU silently gets the portable code, which is why tests/dispatch.jai times it.
// On x64 Linux and macOS, the hand-written amd64 assembly (Curve25519 "sandy2x", Salsa20 "xmm6") is built too. MSVC
// can't assemble it, and gets the C versions, as in upstream's MSVC projects.
//
// Symbols: libsodium builds with -fvisibility=hidden, but that means nothing to a static link, and some of its
// internal names have no prefix (`blake2b_*`, `argon2_*`, `escrypt_*`, `fe25519_*`, ...), which other libraries with
// BLAKE2, Argon2 or Curve25519 code could also define. On Linux and macOS the objects are merged into one relocatable
// object in which only names starting `crypto_`, `randombytes_`, `sodium_` and `_sodium_` stay global, as checked by
// `nm` below. COFF has no such step, so the Windows archive is plain objects.
//
// To cross-build for Linux, put a `cc` and `ar` for the target first on PATH, name the target and its other tools:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64 ld=ld.lld objcopy=llvm-objcopy nm=llvm-nm readelf=llvm-readelf
#load "../../../tools/build_common.jai";
#import "Sort";

VERSION :: "1.0.22";
URL :: "https://github.com/jedisct1/libsodium/releases/download/1.0.22-RELEASE/libsodium-1.0.22.tar.gz";
SHA256 :: "adbdd8f16149e81ac6078a03aca6fc03b592b89ef7b5ed83841c086191be3349";

// What the tarball has under src/libsodium, so a change in the source list stops the build rather than going unseen.
EXPECTED_C_FILES :: 141;
EXPECTED_ASM_FILES :: 7;

// Prefixes of the names left global in the merged object. Everything libsodium's headers declare starts with one.
PUBLIC_PREFIXES :: string.["crypto_", "randombytes_", "sodium_", "_sodium_"];

main :: () {
    set_working_directory(tprint("%..", #filepath));

    platform := host_platform();
    if option("target") platform = option("target");
    windows := begins_with(platform, "windows");
    macos := begins_with(platform, "macos");
    linux := begins_with(platform, "linux");
    x64 := ends_with(platform, "x64");

    output := tprint("lib/%/%", platform, ifx windows then "sodium.lib" else "libsodium.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    work := ".build";
    upstream := tprint("%/libsodium-%", work, VERSION);
    fetch_and_unpack(URL, SHA256, tprint("%/libsodium-%.tar.gz", work, VERSION), work);
    source := tprint("%/src/libsodium", upstream);

    // version.h is written by configure; upstream's build.zig and MSVC projects use this pregenerated copy.
    copy_file(tprint("%/builds/msvc/version.h", upstream), tprint("%/include/sodium/version.h", source));
    vendor_headers(source, upstream);

    defines: [..] string;
    if windows {
        // builds/msvc/properties: Common.props, ReleaseLIB.props, x64.props. common.h sets the intrinsics for MSVC.
        array_add(*defines, "SODIUM_STATIC", "NATIVE_LITTLE_ENDIAN", "_CRT_SECURE_NO_WARNINGS", "NDEBUG");
    } else {
        // build.zig's initLibConfig, for each OS and CPU.
        array_add(*defines, "_GNU_SOURCE=1", "CONFIGURED=1", "HAVE_ATOMIC_OPS=1", "HAVE_C11_MEMORY_FENCES=1",
            "HAVE_CET_H=1", "HAVE_GCC_MEMORY_FENCES=1", "HAVE_INLINE_ASM=1", "HAVE_INTTYPES_H=1", "HAVE_STDINT_H=1",
            "HAVE_TI_MODE=1", "NATIVE_LITTLE_ENDIAN=1", "TLS=_Thread_local", "HAVE_CATCHABLE_ABRT=1",
            "HAVE_CATCHABLE_SEGV=1", "HAVE_CLOCK_GETTIME=1", "HAVE_GETPID=1", "HAVE_MADVISE=1", "HAVE_MLOCK=1",
            "HAVE_MMAP=1", "HAVE_MPROTECT=1", "HAVE_NANOSLEEP=1", "HAVE_POSIX_MEMALIGN=1", "HAVE_PTHREAD=1",
            "HAVE_PTHREAD_PRIO_INHERIT=1", "HAVE_RAISE=1", "HAVE_SYSCONF=1", "HAVE_SYS_MMAN_H=1", "HAVE_SYS_PARAM_H=1",
            "HAVE_SYS_RANDOM_H=1", "HAVE_WEAK_SYMBOLS=1");
        // Beyond build.zig: getauxval, without which arm64 Linux never detects the ARM Crypto extensions (as autotools
        // would find), and explicit_bzero for sodium_memzero. glibc has had both since 2.25.
        if linux array_add(*defines, "ASM_HIDE_SYMBOL=.hidden", "HAVE_SYS_AUXV_H=1", "HAVE_GETAUXVAL=1", "HAVE_EXPLICIT_BZERO=1");
        // No ASM_HIDE_SYMBOL on macOS: `ld -r` can't keep a hidden (private extern) name global, and the merge below
        // makes every internal name local anyway.
        if macos array_add(*defines, "HAVE_ARC4RANDOM=1", "HAVE_ARC4RANDOM_BUF=1", "HAVE_GETENTROPY=1", "HAVE_MEMSET_S=1");
        if x64 {
            array_add(*defines, "HAVE_AMD64_ASM=1", "HAVE_AVX_ASM=1", "HAVE_CPUID=1", "HAVE_MMINTRIN_H=1",
                "HAVE_EMMINTRIN_H=1", "HAVE_PMMINTRIN_H=1", "HAVE_TMMINTRIN_H=1", "HAVE_SMMINTRIN_H=1",
                "HAVE_AVXINTRIN_H=1", "HAVE_AVX2INTRIN_H=1", "HAVE_AVX512FINTRIN_H=1", "HAVE_WMMINTRIN_H=1",
                "HAVE_RDRAND=1");
        } else {
            array_add(*defines, "HAVE_ARMCRYPTO=1");
        }
    }

    flags: [..] string;
    d := ifx windows then "/D" else "-D";
    for defines array_add(*flags, tprint("%1%2", d, it));
    array_add(*flags, tprint("%1%2/include/sodium", ifx windows then "/I" else "-I", source));
    if windows {
        array_add(*flags, "/W1", "/wd4146", "/wd4244", "/wd4267");
    } else {
        // build.zig's flags, plus -w: libsodium's own build shows these warnings too. -fvisibility=hidden matters only
        // to the Linux shared build for `#run`; on macOS it would stop `ld -r` keeping the prefixed internal names global.
        if !macos array_add(*flags, "-fvisibility=hidden");
        // Assembly files that compile to nothing (the parts sandy2x.S includes) get no .note.GNU-stack from GNU as,
        // which would mark the merged object, and every program linking it, as needing an executable stack.
        if linux array_add(*flags, "-Wa,--noexecstack");
        array_add(*flags, "-fno-strict-aliasing", "-fno-strict-overflow", "-fwrapv", "-flax-vector-conversions",
            "-Werror=vla", "-w");
    }

    sources := list_sources(source, include_asm = !windows);
    print("% sources\n", sources.count);

    // Many files share directory layouts, and future versions may share base names, so each object goes in a folder
    // mirroring its source's, under the platform's object folder.
    objects_root := tprint("%/obj-%", work, platform);
    objects: [..] string;
    for sources {
        relative := slice(it, source.count + 1, it.count - source.count - 1);
        out_dir := tprint("%/%", objects_root, trim_right(path_strip_filename(relative), "/"));
        array_add(*objects, ..compile_c(.[it], out_dir, flags));
    }

    if windows {
        archive_objects(objects, output);
    } else {
        merged := tprint("%/sodium-%.o", work, platform);
        if macos merge_macos(objects, merged, work, platform);
        else merge_linux(objects, merged, work, platform);
        archive_objects(.[merged], output);
    }

    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
}

// Every .c under src/libsodium, and the .S files when wanted, sorted. Checks the counts against this version's.
list_sources :: (source: string, include_asm: bool) -> [] string {
    c_files: [..] string;
    asm_files: [..] string;
    for file_list(source, recursive = true) {
        path := replace(it, "\\", "/");
        if ends_with(path, ".c") array_add(*c_files, path);
        if ends_with(path, ".S") array_add(*asm_files, path);
    }
    if c_files.count != EXPECTED_C_FILES || asm_files.count != EXPECTED_ASM_FILES {
        die("found % .c and % .S files under %, expected % and %: check the source list against upstream's Makefile.am",
            c_files.count, asm_files.count, source, EXPECTED_C_FILES, EXPECTED_ASM_FILES);
    }
    result: [..] string;
    array_add(*result, ..c_files);
    if include_asm array_add(*result, ..asm_files);
    quick_sort(result, compare_strings);
    return result;
}


// The public headers, as installed: sodium.h and sodium/*.h, without the private ones. Plus the license.
vendor_headers :: (source: string, upstream: string) {
    make_directory_if_it_does_not_exist("vendor/include/sodium", recursive = true);
    make_directory_if_it_does_not_exist("vendor/licenses", recursive = true);
    copy_file(tprint("%/include/sodium.h", source), "vendor/include/sodium.h");
    count := 0;
    for file_list(tprint("%/include/sodium", source)) {
        if !ends_with(it, ".h") continue;
        copy_file(it, tprint("vendor/include/sodium/%", path_filename(it)));
        count += 1;
    }
    if count < 70 die("only % public headers in %/include/sodium", count, source);
    copy_file(tprint("%/LICENSE", upstream), "vendor/licenses/libsodium-LICENSE");
}

is_public :: (name: string) -> bool {
    for PUBLIC_PREFIXES if begins_with(name, it) return true;
    return false;
}

// `nm -g --defined-only` on `path`: the names of the global definitions, without macOS's leading underscore.
global_definitions :: (path: string, macos: bool) -> [] string {
    tool := option_or("nm", "nm");
    args: [..] string;
    array_add(*args, tool, "-g");
    if macos array_add(*args, "-U");
    else array_add(*args, "--defined-only");
    array_add(*args, path);
    result, out, err := run_command(..args, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("% failed on %: %", tool, path, err);
    names: [..] string;
    for line: split(out, "\n") {
        fields: [..] string;
        for split(line, " ") if it.count array_add(*fields, it);
        if fields.count < 3 continue;
        name := fields[fields.count - 1];
        if macos {
            // A name without the underscore is an assembly label C can't see, such as sandy2x's second name for each
            // function; with one removed it would look like a duplicate of the C name.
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
    count := 0;
    seen: [..] string;
    for object: objects for global_definitions(object, macos) {
        if !is_public(it) || array_find(seen, it) continue;
        array_add(*seen, it);
        print_to_builder(*builder, "%1%2\n", ifx macos then "_" else "", it);
        count += 1;
    }
    write_entire_file(keep, builder_to_string(*builder));
    return count;
}

merge_linux :: (objects: [] string, merged: string, work: string, platform: string) {
    keep := tprint("%/keep-%.txt", work, platform);
    public := write_keep_list(objects, keep, macos = false);
    joined := tprint("%/sodium-%-all.o", work, platform);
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
    names := global_definitions(path, macos);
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
