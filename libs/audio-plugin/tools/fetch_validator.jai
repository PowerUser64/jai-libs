// Builds clap-validator at commit 1ca4c22f3214089d8c422a8df096d977adfe7ce7 (2026-12-05) from source with Rust's cargo,
// into .build/clap-validator/clap-validator(.exe), and writes the commit, the platform and the program's own machine
// type (read from its ELF, Mach-O or PE header) to .build/clap-validator/commit.txt. Every workflow that runs
// clap-validator gets it this way, and caches .build/clap-validator per platform under the one key
// clap-validator/<commit>/<platform>. For CI and maintainers; needs git and cargo (Rust 1.95 or later), which plugins
// never do:
//   jaic tools/fetch_validator.jai -interp [-- force]
// It builds nothing when commit.txt matches this commit, this platform and the program's header, and the program runs
// (`--version` exits 0), unless given `force`. Anything else, such as another platform's program restored from a cache,
// is rebuilt. `-- machine <absolute path>...` only prints the machine type it reads from each file's header, to test that.
//
// Why a commit and not the release: 0.4.1, the last release (built from 152b982), deadlocks in its preset crawl on a
// plugin with two or more factory presets (fixed upstream in 91ee840) and divides by zero in param-conversions on a
// plugin with no parameters (fixed in 1a75a3c). The program still calls itself 0.4.1 (its Cargo.toml's version), so
// this prints the commit, and so does every later run of this script.
//
// The source is fetched by its full commit hash and checked against it before building, and cargo builds it with
// `--locked`, so only the dependencies its Cargo.lock names, with their checksums. On Windows, run it from PowerShell or
// cmd, not Git's bash, whose own link.exe comes before MSVC's on its PATH.
// clap-validator is MIT-licensed, and only runs beside the plugins: nothing of it is linked or committed.
#load "../../../tools/build_common.jai";

COMMIT :: "1ca4c22f3214089d8c422a8df096d977adfe7ce7";
REPOSITORY :: "https://github.com/free-audio/clap-validator.git";

main :: () {
    args := get_command_line_arguments();
    for args if it == "machine" {
        for i: it_index + 1..args.count - 1 print("% %\n", machine_of(args[i]), args[i]);
        return;
    }
    set_working_directory(tprint("%..", #filepath));
    #if OS == .WINDOWS exe := "clap-validator.exe"; else exe := "clap-validator";
    dest := ".build/clap-validator";
    output := tprint("%/%", dest, exe);
    stamp := tprint("%/commit.txt", dest);

    platform := host_platform();
    expected := stamp_text(platform, machine_of(output));
    if !wants_force() {
        reason := "";
        built, have_stamp := read_entire_file(stamp, log_errors = false);
        if !file_exists(output)                             reason = "there's no program";
        else if !have_stamp                                 reason = "there's no commit.txt";
        else if machine_of(output) != machine_of_platform(platform) reason = tprint("the program is for %, not this %", machine_of(output), platform);
        else if built != expected                           reason = tprint("commit.txt says\n%but this needs\n%", built, expected);
        else if !runs(output)                               reason = "the program doesn't run";
        if !reason {
            print("fetch_validator: % is clap-validator at commit % for % (%), built before\n", output, COMMIT, platform, machine_of(output));
            return;
        }
        print("fetch_validator: building, since %\n", reason);
    }

    source := ".build/clap-validator-src";
    if git_head(source) != COMMIT {
        die_if_offline("fetching clap-validator's source", "With a network, run this again without it.");
        if !file_exists(tprint("%/.git", source)) {
            make_directory_if_it_does_not_exist(source, recursive = true);
            run("git", "init", "--quiet", source);
        }
        run("git", "-C", source, "fetch", "--quiet", "--depth", "1", REPOSITORY, COMMIT);
        run("git", "-C", source, "checkout", "--quiet", "--force", "--detach", "FETCH_HEAD");
    }
    // The checkout must be that commit, with nothing changed in it, or this fails rather than building something else.
    head := git_head(source);
    if head != COMMIT die("fetch_validator: % is at %, not %", source, head, COMMIT);
    changed := git_output(source, "status", "--porcelain", "--untracked-files=no");
    if changed die("fetch_validator: % has changes to its files:\n%", source, changed);

    // cargo downloads the crates Cargo.lock names, even when the source is here already.
    die_if_offline("building clap-validator, whose crates cargo downloads", "With a network, run this again without it.");
    print("fetch_validator: building clap-validator at commit % with cargo\n", COMMIT);
    run("cargo", "--version");
    run("cargo", "build", "--release", "--locked", "--bin", "clap-validator", cwd = source);
    from := tprint("%/target/release/%", source, exe);
    if !file_exists(from) die("fetch_validator: the build has no %", from);
    make_directory_if_it_does_not_exist(dest, recursive = true);
    // A failed build must not leave an older program looking like this commit's.
    file_delete(stamp);
    if !copy_file(from, output) die("fetch_validator: couldn't copy % to %", from, output);
    #if OS != .WINDOWS run("chmod", "+x", output);
    if machine_of(output) != machine_of_platform(platform) die("fetch_validator: cargo built a program for %, not %", machine_of(output), platform);
    run(output, "--version");
    if !write_entire_file(stamp, stamp_text(platform, machine_of(output))) die("fetch_validator: couldn't write %", stamp);
    print("fetch_validator: % is clap-validator at commit % for % (%; it calls itself 0.4.1, its last release)\n", output, COMMIT, platform, machine_of(output));
}

stamp_text :: (platform: string, machine: string) -> string {
    return tprint("commit %\nplatform %\nmachine %\n", COMMIT, platform, machine);
}

runs :: (program: string) -> bool {
    result, out := run_command(program, "--version", capture_and_return_output = true);
    return result.type == .EXITED && result.exit_code == 0 && begins_with(out, "clap-validator");
}

// The machine type in a program's header: "x86_64" or "aarch64", "unknown" for anything else, or "none" without a file.
machine_of_platform :: (platform: string) -> string {
    if ends_with(platform, "-x64") return "x86_64";
    if ends_with(platform, "-arm64") return "aarch64";
    return "unknown";
}

machine_of :: (path: string) -> string {
    data, ok := read_entire_file(path, log_errors = false);
    if !ok return "none";
    b := cast([] u8) data;
    u16le :: (b: [] u8, at: int) -> u32 { return (cast(u32) b[at]) | ((cast(u32) b[at + 1]) << 8); }
    u32le :: (b: [] u8, at: int) -> u32 { return u16le(b, at) | (u16le(b, at + 2) << 16); }
    if b.count >= 20 && b[0] == 0x7F && b[1] == #char "E" && b[2] == #char "L" && b[3] == #char "F" {   // ELF, e_machine
        m := u16le(b, 18);
        if m == 0x3E return "x86_64";
        if m == 0xB7 return "aarch64";
        return "unknown";
    }
    if b.count >= 8 && u32le(b, 0) == 0xFEEDFACF {                                                     // 64-bit Mach-O, cputype
        m := u32le(b, 4);
        if m == 0x01000007 return "x86_64";
        if m == 0x0100000C return "aarch64";
        return "unknown";
    }
    if b.count >= 0x40 && b[0] == #char "M" && b[1] == #char "Z" {                                     // PE, Machine
        at := cast(int) u32le(b, 0x3C);
        if at + 6 > b.count || u32le(b, at) != 0x4550 return "unknown";
        m := u16le(b, at + 4);
        if m == 0x8664 return "x86_64";
        if m == 0xAA64 return "aarch64";
        return "unknown";
    }
    return "unknown";
}

// The commit checked out in `dir`, or "" if it isn't a checkout yet.
git_head :: (dir: string) -> string {
    if !file_exists(tprint("%/.git", dir)) return "";
    result, out := run_command("git", "-C", dir, "rev-parse", "HEAD", capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 return "";
    return trim(out);
}

git_output :: (dir: string, args: ..string) -> string {
    command: [..] string;
    array_add(*command, "git", "-C", dir);
    array_add(*command, ..args);
    result, out, err := run_command(..command, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("fetch_validator: git % failed: %", args[0], err);
    return trim(out);
}
