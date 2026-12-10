// Builds clap-validator at commit 1ca4c22f3214089d8c422a8df096d977adfe7ce7 (2026-12-05) from source with Rust's cargo,
// into .build/clap-validator/clap-validator(.exe), and writes the commit to .build/clap-validator/commit.txt. Every
// workflow that runs clap-validator gets it this way, and caches .build/clap-validator per runner under the one key
// clap-validator-<commit>-<runner>. For CI and maintainers; needs git and cargo (Rust 1.95 or later), which plugins
// never do:
//   jaic tools/fetch_validator.jai -interp [-- force]
// It does nothing when commit.txt already names this commit, unless given `force`.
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
    set_working_directory(tprint("%..", #filepath));
    #if OS == .WINDOWS exe := "clap-validator.exe"; else exe := "clap-validator";
    dest := ".build/clap-validator";
    output := tprint("%/%", dest, exe);
    stamp := tprint("%/commit.txt", dest);

    built, have_stamp := read_entire_file(stamp, log_errors = false);
    if have_stamp && trim(built) == COMMIT && file_exists(output) && !wants_force() {
        print("fetch_validator: % is clap-validator at commit %, built before\n", output, COMMIT);
        return;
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
    run(output, "--version");
    if !write_entire_file(stamp, tprint("%\n", COMMIT)) die("fetch_validator: couldn't write %", stamp);
    print("fetch_validator: % is clap-validator at commit % (it calls itself 0.4.1, its last release)\n", output, COMMIT);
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
