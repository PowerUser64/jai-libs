// Helpers shared by the bindings' maintainer scripts (`<lib>/tools/*.jai`). Consumers never run this.
// Load it with: #load "../../../tools/build_common.jai";
//
// Covers: naming the host platform, running tools with logging, downloading and verifying pinned source
// archives, and compiling plus archiving C sources with the host's compiler.
#import "Extensions/Environment";
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "Process";
#import "Extensions/Http";
#import "Extensions/Archive";

// The folder name under `lib/` for the host: linux-x64, linux-arm64, macos-arm64, macos-x64, windows-x64.
host_platform :: () -> string {
    #if OS == .LINUX && CPU == .X64        return "linux-x64";
    else #if OS == .LINUX && CPU == .ARM64 return "linux-arm64";
    else #if OS == .MACOS && CPU == .ARM64 return "macos-arm64";
    else #if OS == .MACOS && CPU == .X64   return "macos-x64";
    else #if OS == .WINDOWS && CPU == .X64 return "windows-x64";
    else { #assert(false, "unsupported host"); return ""; }
}

// True when the script was run with `-- force`.
wants_force :: () -> bool {
    for get_command_line_arguments() if it == "force" return true;
    return false;
}

// Fails the whole script with a message.
die :: (format: string, args: ..Any) {
    print("error: ");
    print(format, ..args);
    print("\n");
    exit(1);
}

// Runs a command, echoing it and its output. Dies when it fails unless `may_fail`. Returns the exit code.
run :: (args: ..string, cwd := "", may_fail := false) -> s32 {
    print("$");
    for args print(" %", it);
    print("\n");
    result, out, err := run_command(..args, working_directory = cwd, capture_and_return_output = true);
    if out.count print("%", out);
    if err.count print("%", err);
    ok := result.type == .EXITED && result.exit_code == 0;
    if !ok && !may_fail die("command failed: % (%)", args[0], result);
    return ifx ok then 0 else ifx result.type == .EXITED then result.exit_code else -1;
}

// ---- Downloads ---------------------------------------------------------------------------------------------

// Downloads `url` to `dest`. Follows redirects, has no size limit, streams to disk.
download :: (url: string, dest: string) {
    print("GET %\n", url);
    client: Client;
    response, failure := send(*client, .{method = .GET, url = url, timeout = 0, max_response_size = 16 << 30});
    if failure.kind != .NONE die("GET %: %", url, error_text(failure));
    defer close(*response);
    if response.status != 200 die("GET %: HTTP %", url, response.status);
    make_directory_if_it_does_not_exist(path_strip_filename(dest), recursive = true);
    file, opened := file_open(dest, for_writing = true);
    if !opened die("cannot write %", dest);
    defer file_close(*file);
    buffer: [64 * 1024] u8;
    while true {
        n, read_failure := read_some(*response, buffer);
        if read_failure.kind != .NONE die("reading %: %", url, error_text(read_failure));
        if n == 0 break;
        if !file_write(*file, buffer.data, n) die("short write to %", dest);
    }
}

// Lower-case hex SHA-256. The standard library's implementation is private, hence this one.
sha256_hex :: (data: [] u8) -> string {
    K :: u32.[
        0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
        0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
        0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
        0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2];
    rr :: (x: u32, n: u32) -> u32 #no_abc { return (x >> n) | (x << (32 - n)); }
    block :: (h: *[8] u32, p: *u8) #no_abc {
        w: [64] u32 = ---;
        for i: 0..15 w[i] = ((cast(u32)p[i*4]) << 24) | ((cast(u32)p[i*4+1]) << 16) | ((cast(u32)p[i*4+2]) << 8) | cast(u32)p[i*4+3];
        for i: 16..63 {
            a := w[i-15]; b := w[i-2];
            w[i] = w[i-16] + (rr(a,7)^rr(a,18)^(a>>3)) + w[i-7] + (rr(b,17)^rr(b,19)^(b>>10));
        }
        a, b, c, d, e, f, g, hh := h.*[0], h.*[1], h.*[2], h.*[3], h.*[4], h.*[5], h.*[6], h.*[7];
        for i: 0..63 {
            t1 := hh + (rr(e,6)^rr(e,11)^rr(e,25)) + ((e&f)^((~e)&g)) + K[i] + w[i];
            t2 := (rr(a,2)^rr(a,13)^rr(a,22)) + ((a&b)^(a&c)^(b&c));
            hh = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
        }
        h.*[0] += a; h.*[1] += b; h.*[2] += c; h.*[3] += d; h.*[4] += e; h.*[5] += f; h.*[6] += g; h.*[7] += hh;
    }
    h := u32.[0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19];
    n := data.count;
    i := 0;
    while n - i >= 64 { block(*h, data.data + i); i += 64; }
    tail: [128] u8;
    rest := n - i;
    memcpy(tail.data, data.data + i, rest);
    tail[rest] = 0x80;
    total := ifx rest < 56 then 64 else 128;
    bits := cast(u64) n * 8;
    for k: 0..7 tail[total-1-k] = cast,no_check(u8) (bits >> cast(u64)(k*8));
    block(*h, tail.data);
    if total == 128 block(*h, tail.data + 64);
    out: String_Builder;
    for h print_to_builder(*out, "%", formatInt(it, base = 16, minimum_digits = 8));
    return to_lower_copy(builder_to_string(*out));
}

// Downloads (unless already cached), verifies SHA-256 and unpacks a .zip or .tar.gz into `dest`. Entries are
// written by hand because `extract()` is unsupported on Windows in jacket 0.44.0; hence the path checks.
// With `member`, only entries whose names start with it are written, without that prefix, and with `only_containing`, only
// those whose names hold that too.
fetch_and_unpack :: (url: string, sha256: string, cache_file: string, dest: string, member := "", only_containing := "") {
    if !file_exists(cache_file) download(url, cache_file);
    bytes, ok := read_entire_file(cache_file);
    if !ok die("cannot read %", cache_file);
    actual := sha256_hex(cast([] u8) bytes);
    if actual != sha256 {
        file_delete(cache_file);
        die("sha256 mismatch for %: expected %, got %", url, sha256, actual);
    }
    limits: Archive_Limits;
    limits.max_archive = 8 << 30; limits.max_entry = 4 << 30; limits.max_total = 16 << 30;
    format := ifx ends_with(url, ".zip") then Archive_Format.ZIP else .TAR_GZIP;
    archive, failure := read_archive(cast([] u8) bytes, format, limits);
    if failure.kind != .NONE die("archive %: %", url, failure);
    defer free_archive(*archive);
    for e, i: archive.entries {
        unsafe := begins_with(e.name, "/") || contains(e.name, ":") || contains(e.name, "\\");
        for part: split(e.name, "/") if part == ".." unsafe = true;
        if unsafe die("unsafe path in archive: %", e.name);
        name := e.name;
        if begins_with(name, "./") name = slice(name, 2, name.count - 2);
        if member {
            if !begins_with(name, member) continue;
            name = slice(name, member.count, name.count - member.count);
            if !name continue;
        }
        if only_containing && !contains(name, only_containing) continue;
        path := tprint("%/%", dest, name);
        if e.kind == .DIRECTORY { make_directory_if_it_does_not_exist(path, recursive = true); continue; }
        if e.kind != .FILE continue;
        make_directory_if_it_does_not_exist(path_strip_filename(path), recursive = true);
        entry, entry_failure := read_entry(*archive, i);
        if entry_failure.kind != .NONE die("entry %: %", e.name, entry_failure);
        write_entire_file(path, entry.bytes.data, entry.bytes.count);
        free_archive(*entry);
    }
}

// ---- Prebuilt archives -------------------------------------------------------------------------------------------

// Where published archives live: release tag <lib>-<version> in this repository. Tag names and checksums are all that
// locate and check an archive, so nothing here depends on any commit's hash. Pass `-- base=<url>` to a fetch script to use a mirror.
PREBUILT_BASE :: "https://github.com/PowerUser64/jai-libs/releases/download";

// Installs this platform's compiled files from release tag `<lib>-<version>` into `dest`, if `marker` is not there yet or was
// installed from a different published archive. `dest/.prebuilt.sha256` records which one; an archive without that file
// was built here, and is kept. `sums_file` lists `<sha256>  <asset name>` lines; every download is checked against it.
// A platform without a line has not been published, and the error says what to do.
// The asset, `<lib>-<platform>.tar.gz` or `.zip` on Windows, is also the package a user downloads: `<lib>/` with the module's
// source. Only `member` (by default the platform's `<lib>/lib/<platform>/`) is unpacked here, as the rest is in this checkout.
fetch_prebuilt :: (lib: string, version: string, sums_file: string, marker: string, dest: string, member := "", only_containing := "") {
    asset := tprint("%-%.%", lib, host_platform(), ifx OS == .WINDOWS then "zip" else "tar.gz");
    wanted := ifx member then member else tprint("%/lib/%/", lib, host_platform());
    stamp := tprint("%/.prebuilt.sha256", dest);
    sums, read_ok := read_entire_file(sums_file);
    want := "";
    if read_ok for line: split(sums, "\n") {
        fields := split(line, "  ");
        if fields.count == 2 && trim(fields[1]) == asset want = trim(fields[0]);
    }
    if file_exists(marker) {
        installed, has_stamp := read_entire_file(stamp, log_errors = false);
        if !has_stamp || !want || trim(installed) == want { print("% is already installed\n", marker); return; }
        print("% is from an older published archive; replacing it\n", marker);
    }
    if !want die("no published archive for %: % has no entry for %. Build it instead: jaic tools/build_libs.jai -interp", host_platform(), sums_file, asset);
    base := PREBUILT_BASE;
    for get_command_line_arguments() if begins_with(it, "base=") base = slice(it, 5, it.count - 5);
    url := tprint("%/%-%/%", base, lib, version, asset);
    make_directory_if_it_does_not_exist(dest, recursive = true);
    cache := tprint("%/.%", dest, asset);
    fetch_and_unpack(url, want, cache, dest, wanted, only_containing);
    file_delete(cache);
    if !file_exists(marker) die("% did not contain %", asset, marker);
    write_entire_file(stamp, want);
    print("installed %\n", marker);
}

// ---- Compiling -----------------------------------------------------------------------------------------------

// Compiles each source to an object in `out_dir`, in parallel-free order, and returns the object paths.
// `flags` are passed to `cc`, or to `cl` on Windows. `.asm` goes to ml64 and `.S` goes to `cc`.
compile_c :: (sources: [] string, out_dir: string, flags: [] string) -> [] string {
    make_directory_if_it_does_not_exist(out_dir, recursive = true);
    objects: [..] string;
    for src: sources {
        base := path_strip_extension(path_filename(src));
        args: [..] string;
        #if OS == .WINDOWS {
            obj := tprint("%/%.obj", out_dir, base);
            if ends_with(src, ".asm") {
                array_add(*args, "ml64", "/nologo", "/c", tprint("/Fo%", obj), src);
            } else {
                array_add(*args, "cl", "/nologo", "/c", "/O2", "/MD", tprint("/Fo%", obj));
                array_add(*args, ..flags);
                array_add(*args, src);
            }
        } else {
            obj := tprint("%/%.o", out_dir, base);
            cc := "cc";
            // CI's publish workflow sets JAI_LIBS_CCACHE=1 to reuse objects from its last run (see publish-prebuilts.yml).
            if environment_variable("JAI_LIBS_CCACHE") == "1" array_add(*args, "ccache");
            #if OS == .MACOS  array_add(*args, cc, "-mmacosx-version-min=11.0"); else array_add(*args, cc);
            array_add(*args, "-c", "-O3", "-fPIC", "-o", obj);
            array_add(*args, ..flags);
            array_add(*args, src);
        }
        run(..args);
        array_add(*objects, obj);
    }
    return objects;
}

// Archives objects into `output` (`libX.a`, or `X.lib` on Windows), replacing what was there.
archive_objects :: (objects: [] string, output: string) {
    make_directory_if_it_does_not_exist(path_strip_filename(output), recursive = true);
    if file_exists(output) file_delete(output);
    args: [..] string;
    #if OS == .WINDOWS array_add(*args, "lib", "/nologo", tprint("/OUT:%", output));
    else array_add(*args, "ar", "rcs", output);
    array_add(*args, ..objects);
    run(..args);
}

// ---- Shared builds for compile-time use ------------------------------------------------------------------------

// The oldest glibc a published Linux `.so` may need. Ubuntu 22.04 has 2.35, and anything newer than the floor here stops
// the file loading on an older system, which shows up as "foreign procedure ... is not available here" in `#run`.
SHARED_GLIBC_FLOOR :: "2.28";

// Links `archive` whole into the shared library `output`, for `#run` on Linux. `libraries` are extra linker arguments,
// such as "-lm". Uses `zig cc` with a glibc floor of SHARED_GLIBC_FLOOR, since `cc` ties the file to this machine's glibc.
// Run the script with `-- local` to use `cc` anyway, for a file that stays on this machine; don't publish that one.
make_shared_library :: (archive: string, output: string, libraries: ..string) {
    #if OS != .LINUX die("this only makes Linux shared libraries");
    if !file_exists(archive) die("% isn't here. Build or fetch the archive first.", archive);
    local := false;
    for get_command_line_arguments() if it == "local" local = true;

    args: [..] string;
    if local {
        array_add(*args, "cc");
    } else {
        #if CPU == .X64 triple := "x86_64-linux-gnu"; else triple := "aarch64-linux-gnu";
        result := run_command("zig", "version", capture_and_return_output = true);
        if result.type != .EXITED || result.exit_code != 0 {
            die("`zig` isn't on PATH. It gives the .so a glibc % floor; run with `-- local` to use cc for this machine only.", SHARED_GLIBC_FLOOR);
        }
        array_add(*args, "zig", "cc", "-target", tprint("%.%", triple, SHARED_GLIBC_FLOOR));
    }
    array_add(*args, "-shared", "-o", output, "-Wl,--whole-archive", archive, "-Wl,--no-whole-archive");
    array_add(*args, ..libraries);
    array_add(*args, "-Wl,-z,noexecstack");
    if !local array_add(*args, "-s");   // zig adds debug info, ten times the size of blake3's code
    run(..args);

    // Check what was written, where objdump is here to do it.
    result, out := run_command("objdump", "-T", output, capture_and_return_output = true);
    if result.type == .EXITED && result.exit_code == 0 {
        newest := newest_glibc_version(out);
        print("wrote %, needing glibc %\n", output, ifx newest then newest else "(none)");
        if !local && newest && compare_versions(newest, SHARED_GLIBC_FLOOR) > 0 {
            die("% needs glibc %, newer than the floor %", output, newest, SHARED_GLIBC_FLOOR);
        }
    } else {
        print("wrote % (no objdump to check its glibc version)\n", output);
    }
    if local print("built with cc: this file needs this machine's glibc, so don't publish it\n");
}

// The highest `GLIBC_x.y[.z]` named in `objdump -T` output, or "".
newest_glibc_version :: (objdump_output: string) -> string {
    newest := "";
    rest := objdump_output;
    while true {
        found, _, after := split_from_left(rest, "GLIBC_");
        if !found break;
        end := 0;
        while end < after.count && (is_digit(after[end]) || after[end] == #char ".") end += 1;
        version := slice(after, 0, end);
        if version && (!newest || compare_versions(version, newest) > 0) newest = version;
        rest = slice(after, end, after.count - end);
    }
    return newest;
}

// Compares dotted version numbers: negative, zero or positive.
compare_versions :: (a: string, b: string) -> int {
    left := split(a, ".",, temp);
    right := split(b, ".",, temp);
    for 0..max(left.count, right.count) - 1 {
        x := ifx it < left.count then string_to_int(left[it]) else 0;
        y := ifx it < right.count then string_to_int(right[it]) else 0;
        if x != y return x - y;
    }
    return 0;
}
