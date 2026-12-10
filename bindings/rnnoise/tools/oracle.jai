// Builds upstream's own rnnoise_demo and dump_weights_blob with upstream's autotools, runs them, and writes what they
// output as the golden data the tests compare with: tests/golden/<simd>.txt and tests/golden/weights_blob.txt.
// For maintainers and CI's oracle job (rnnoise.yml), on Linux or macOS; consumers never run it:
//   jaic tools/oracle.jai -interp
//   jaic tools/oracle.jai -interp -- target=linux-arm64 runner=/path/to/qemu-aarch64-wrapper     (from x64 Linux)
// Needs sh, make, a C compiler, and for the arm64 build `zig` (as the cross compiler) and a way to run arm64 programs.
//
// The one addition to upstream's build is tools/include/os_support.h on the include path (CPPFLAGS), which 0.2 needs
// for arm64 and doesn't ship: see build_libs.jai.
//
// It's upstream's build, from the same pinned release tarball as tools/build_libs.jai, with configure's defaults plus
// `--enable-x86-rtcd` on x64 (as the archive has it) and CFLAGS="-O2 -ffp-contract=off": the archive is built without
// floating-point contraction, so the oracle is too (see build_libs.jai). Pass `cflags=...` to try others.
// `--disable-dependency-tracking` changes no compiler flags that affect the code: it's a one-off build, and configure's
// tracking bootstrap fails with the make on GitHub's macOS runners.
//
// Each case in tests/signals.jai's ORACLE_CASES is written as 16-bit PCM and given to rnnoise_demo, which reads 480
// samples at a time, denoises, converts each output back to 16 bits by C's truncation, and drops the first frame. The
// output's FNV-1a hash, length and RMS go in tests/golden/<simd>.txt, named for the code path the CPU runs: RNNoise
// picks AVX2, SSE4.1 or SSE2 code at run time on x64, NEON on arm64, and they round differently. On x64 the name also
// carries the CPU's RCPPS fingerprint (tools/include/rcp_signature.h, printed by tools/rcp_signature.c, built here):
// that code's tanh and sigmoid start from the approximate reciprocal instruction, whose results differ between Intel
// and AMD, so tests/golden/avx2-<fingerprint>.txt. Pass `out=<folder>` to write there instead of tests/golden, as CI
// does to compare with upstream on its own machine (rnnoise.yml's oracle job).
#load "../../../tools/build_common.jai";
#load "../tests/signals.jai";

VERSION :: "0.2";
URL :: "https://github.com/xiph/rnnoise/releases/download/v0.2/rnnoise-0.2.tar.gz";
SHA256 :: "90fce4b00b9ff24c08dbfe31b82ffd43bae383d85c5535676d28b0a2b11c0d37"; // as in build_libs.jai

main :: () {
    set_working_directory(tprint("%..", #filepath));
    root := get_working_directory();
    platform := host_platform();
    if option("target") platform = option("target");
    cross := platform != host_platform();
    x64 := ends_with(platform, "x64");

    simd := option("simd");
    if !simd simd = detect_simd(platform);
    if !simd die("can't tell which code path this CPU runs; pass simd=avx2, sse4.1, sse2 or neon");
    if x64 && !cross {
        make_directory_if_it_does_not_exist(tprint("%/.build", root), recursive = true);   // absent when the archive was fetched
        signature_program := tprint("%/.build/rcp_signature", root);
        run("cc", "-O2", "-Itools/include", "-o", signature_program, "tools/rcp_signature.c");
        result, out := run_command(signature_program, capture_and_return_output = true);
        if result.type != .EXITED || result.exit_code != 0 die("tools/rcp_signature.c failed");
        simd = tprint("%-%", simd, trim(out));
    }

    work := ".build";
    fetch_and_unpack(URL, SHA256, tprint("%/rnnoise-%.tar.gz", work, VERSION), work);
    source := tprint("%/%/rnnoise-%", root, work, VERSION);
    // fetch_and_unpack doesn't keep the tarball's file modes. configure is run through sh, but the Makefile runs
    // install-sh itself as MKDIR_P where `mkdir -p` isn't GNU's, as on macOS.
    run("chmod", "+x", tprint("%/install-sh", source));
    build := tprint("%/%/oracle-%", root, work, platform);
    make_directory_if_it_does_not_exist(build, recursive = true);

    cflags := option_or("cflags", "-O2 -ffp-contract=off");
    configure: [..] string;
    array_add(*configure, "sh", tprint("%/configure", source), "--disable-shared", "--disable-doc", "--disable-maintainer-mode", "--disable-dependency-tracking", tprint("CFLAGS=%", cflags), tprint("CPPFLAGS=-I%/tools/include", root));
    if x64 array_add(*configure, "--enable-x86-rtcd");
    if cross {
        if platform != "linux-arm64" die("only target=linux-arm64 is set up for cross builds");
        // `cc=` names the cross compiler, a single program (a wrapper around `zig cc -target aarch64-linux-gnu`, say).
        if !option("cc") die("pass cc=<a C compiler for arm64 Linux>");
        array_add(*configure, "--host=aarch64-linux-gnu", tprint("CC=%", option("cc")));
    }
    if !file_exists(tprint("%/Makefile", build)) run(..configure, cwd = build);
    run("make", "-j4", "examples/rnnoise_demo", "dump_weights_blob", cwd = build);

    runner := option("runner");
    if cross && !runner die("pass runner=<program> to run arm64 programs, such as a qemu-aarch64 wrapper");

    golden: String_Builder;
    print_to_builder(*golden, "# Written by tools/oracle.jai from upstream's rnnoise_demo % (built with CFLAGS=\"%\"%) on %.\n", VERSION, cflags, ifx x64 then " and --enable-x86-rtcd" else "", platform);
    print_to_builder(*golden, "# case input_fnv1a64 output_samples output_fnv1a64 output_rms\n");
    for name: ORACLE_CASES {
        input := oracle_input(name);
        in_path := tprint("%/%.in.s16", build, name);
        out_path := tprint("%/%.out.s16", build, name);
        write_entire_file(in_path, as_bytes(input).data, as_bytes(input).count);
        demo: [..] string;
        if runner array_add(*demo, runner);
        array_add(*demo, tprint("%/examples/rnnoise_demo", build), in_path, out_path);
        run(..demo, cwd = build);
        data, ok := read_entire_file(out_path);
        if !ok die("rnnoise_demo wrote nothing to %", out_path);
        output: [] s16;
        output.data = cast(*s16) data.data;
        output.count = data.count / 2;
        rms := sqrt(mean_power(output)) / 32768;
        // Trimmed because formatFloat pads a dropped trailing zero with a space, which would make a sixth field.
        rms_text := trim(tprint("%", formatFloat(rms, trailing_width = 9)));
        print_to_builder(*golden, "% 0x% % 0x% %\n", name, hex(fnv1a64(as_bytes(input))), output.count, hex(fnv1a64(cast([] u8) data)), rms_text);
    }
    golden_dir := option_or("out", "tests/golden");
    make_directory_if_it_does_not_exist(golden_dir, recursive = true);
    target := tprint("%/%.txt", golden_dir, simd);
    write_entire_file(target, builder_to_string(*golden));
    print("wrote %\n", target);

    // dump_weights_blob writes weights_blob.bin into its working folder.
    blob_run: [..] string;
    if runner array_add(*blob_run, runner);
    array_add(*blob_run, tprint("%/dump_weights_blob", build));
    run(..blob_run, cwd = build);
    blob, ok := read_entire_file(tprint("%/weights_blob.bin", build));
    if !ok die("dump_weights_blob wrote no weights_blob.bin");
    line := tprint("% 0x% %\n", blob.count, hex(fnv1a64(cast([] u8) blob)), sha256_hex(cast([] u8) blob));
    blob_file := tprint("%/weights_blob.txt", golden_dir);
    previous, had := read_entire_file(blob_file);
    if had && !ends_with(previous, line) die("weights_blob.bin on % differs from what % holds:\n%", platform, blob_file, line);
    write_entire_file(blob_file, tprint("# Written by tools/oracle.jai from upstream's dump_weights_blob %: size fnv1a64 sha256\n%", VERSION, line));
    print("wrote %: %", blob_file, line);
}

hex :: (x: u64) -> string {
    return tprint("%", formatInt(x, base = 16, minimum_digits = 16));
}

// The code path RNNoise picks, read from what the system says the CPU has, in the order x86/x86cpu.c tests it.
detect_simd :: (platform: string) -> string {
    if ends_with(platform, "arm64") return "neon";
    #if OS == .MACOS {
        // Other names than the Linux code's below: #if opens no scope.
        sysctl, features := run_command("sysctl", "-n", "machdep.cpu.features", "machdep.cpu.leaf7_features", capture_and_return_output = true);
        if sysctl.type != .EXITED || sysctl.exit_code != 0 return "";
        words := split(to_upper_copy(replace(features, "\n", " ")), " ");
        has_word :: (words: [] string, w: string) -> bool {
            for words if trim(it) == w return true;
            return false;
        }
        if has_word(words, "AVX2") && has_word(words, "FMA") return "avx2";
        if has_word(words, "SSE4.1") return "sse4.1";
        return "sse2";
    }
    #if OS != .LINUX return "";
    // read_entire_file sees /proc files as empty, so ask cat.
    result, cpuinfo := run_command("cat", "/proc/cpuinfo", capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 return "";
    first_flags := "";
    for line: split(cpuinfo, "\n") if begins_with(line, "flags") {
        first_flags = line;
        break;
    }
    has :: (flags: string, name: string) -> bool {
        for split(flags, " ") if it == name return true;
        return false;
    }
    if has(first_flags, "avx2") && has(first_flags, "fma") return "avx2";
    if has(first_flags, "sse4_1") return "sse4.1";
    return "sse2";
}

option :: (name: string) -> string {
    prefix := tprint("%=", name);
    for get_command_line_arguments() if begins_with(it, prefix) return slice(it, prefix.count, it.count - prefix.count);
    return "";
}

option_or :: (name: string, fallback: string) -> string {
    value := option(name);
    return ifx value then value else fallback;
}
