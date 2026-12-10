// Tests using this repository as a submodule of someone else's project, on the platform it runs on, and `offline`:
//   jaic check.jai -interp -- <empty scratch folder>
// Give an absolute path: -interp starts in this file's folder. It needs git, and a network, as it fetches sqlite and zstd.
// The submodule comes from this checkout's HEAD commit, so commit what you want tested. On Linux it also runs `offline` where
// no connection is possible, with `unshare`, and shows that the same command without `offline` tries one.
// It fails on a new script that can reach the network without going through the guard: see no_other_network_path.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";

#if OS == .WINDOWS {
    kernel32 :: #system_library "kernel32";
    SetEnvironmentVariableA :: (name: *u8, value: *u8) -> s32 #foreign kernel32;
    set_offline_variable :: (on: bool) { SetEnvironmentVariableA("JAI_LIBS_OFFLINE", ifx on then "1".data else null); }
    PROGRAM :: "main.exe";
    ARCHIVE :: "sqlite3.lib";
} else {
    Posix :: #import "POSIX";
    set_offline_variable :: (on: bool) { if on Posix.setenv("JAI_LIBS_OFFLINE", "1", 1); else Posix.unsetenv("JAI_LIBS_OFFLINE"); }
    PROGRAM :: "main";
    ARCHIVE :: "libsqlite3.a";
}

#if OS == .LINUX && CPU == .X64        HOST :: "linux-x64";
else #if OS == .LINUX && CPU == .ARM64 HOST :: "linux-arm64";
else #if OS == .MACOS && CPU == .ARM64 HOST :: "macos-arm64";
else #if OS == .MACOS && CPU == .X64   HOST :: "macos-x64";
else #if OS == .WINDOWS && CPU == .X64 HOST :: "windows-x64";

MAIN_JAI :: #string END
#import "Basic";
#import "sqlite";

main :: () {
    db := open_sqlite(":memory:");
    defer close(*db);
    answer := query_value(db, int, "select 6 * 7");
    print("%\n", answer);
}
END

JACKET_TOML :: #string END
[project]
entry = ["main.jai"]
import-path = ["jai-libs/bindings", "jai-libs/libs"]
END

failures := 0;

fail :: (format: string, args: ..Any) {
    print("FAIL  ");
    print(format, ..args);
    print("\n");
    failures += 1;
}

Ran :: struct { ok: bool; output: string; }

// Runs a command and returns whether it succeeded and all it printed.
run :: (cwd: string, args: ..string) -> Ran {
    result, out, err := run_command(..args, working_directory = cwd, capture_and_return_output = true);
    return .{result.type == .EXITED && result.exit_code == 0, tprint("%\n%", out, err)};
}

passes :: (what: string, cwd: string, args: ..string) -> Ran {
    ran := run(cwd, ..args);
    if ran.ok print("ok    %\n", what);
    else fail("% should have worked:\n%", what, ran.output);
    return ran;
}

// A command that must fail, saying all of `says` and none of `never`.
refuses :: (what: string, cwd: string, args: [] string, says: [] string, never: [] string = .[]) -> Ran {
    ran := run(cwd, ..args);
    if ran.ok { fail("% should have failed:\n%", what, ran.output); return ran; }
    for says if !contains(ran.output, it) { fail("% should say \"%\":\n%", what, it, ran.output); return ran; }
    for never if contains(ran.output, it) { fail("% shouldn't say \"%\":\n%", what, it, ran.output); return ran; }
    print("ok    %\n", what);
    return ran;
}

check :: (condition: bool, what: string, detail := "") {
    if condition print("ok    %\n", what);
    else fail("%: %", what, detail);
}

prints_42 :: (what: string, cwd: string) {
    ran := passes(tprint("% runs", what), cwd, tprint("%/%", cwd, PROGRAM));
    check(trim(ran.output) == "42", tprint("% prints 42", what), ran.output);
}

// The compiler's message for a missing archive holds the command to run, which has to work from where the user is.
command_from_message :: (output: string) -> [] string {
    for line: split(output, "\n") {
        text := trim(line);
        if begins_with(text, "jaic ") && contains(text, "build.jai -interp -- libs sqlite") return split(text, " ");
    }
    return .[];
}

// Only tools/build_common.jai may hold an HTTP client, where `offline` refuses it. Anything else needs its own guard, as
// tools/build_vst3_validator.jai has for git.
no_other_network_path :: (repo: string) {
    ran := run(repo, "git", "grep", "-lE", "Extensions/Http|\"(curl|wget|aria2c)\"|FetchContent|ExternalProject|\"git\", \"clone\"", "--", "*.jai", ":!tests/submodule/check.jai");
    found := trim(ran.output);
    want := "libs/audio-plugin/tools/build_vst3_validator.jai\ntools/build_common.jai";
    check(found == want, "the only scripts that can reach the network are the guarded ones", found);
    guard := run(repo, "git", "grep", "-l", "die_if_offline", "--", "libs/audio-plugin/tools/build_vst3_validator.jai");
    check(guard.ok, "build_vst3_validator.jai checks for offline");
}

submodule_route :: (repo: string, project: string) {
    make_directory_if_it_does_not_exist(project, recursive = true);
    passes("git init", project, "git", "init", "-q");
    passes("git submodule add", project, "git", "-c", "protocol.file.allow=always", "submodule", "add", "-q", repo, "jai-libs");
    write_entire_file(tprint("%/main.jai", project), MAIN_JAI);

    ran := refuses("building with no archive", project, .["jaic", "main.jai", "-import_dir", "jai-libs/bindings", "-exe", "main"], .["sqlite: the archive for this platform isn't here"]);
    command := command_from_message(ran.output);
    check(command.count > 0, "the message gives a command", ran.output);
    if !command.count return;
    passes("the command in the message, from the project", project, ..command);

    archive := tprint("%/jai-libs/bindings/sqlite/lib/%/%", project, HOST, ARCHIVE);
    check(file_exists(archive), "the archive arrived");
    check(file_exists(tprint("%/jai-libs/bindings/sqlite/lib/%/.prebuilt.sha256", project, HOST)), "it was downloaded, not built");
    passes("the quick start builds", project, "jaic", "main.jai", "-import_dir", "jai-libs/bindings", "-exe", "main");
    prints_42("the quick start", project);

    status := passes("git status in the submodule", tprint("%/jai-libs", project), "git", "status", "--porcelain");
    check(trim(status.output) == "", "the submodule stays clean", status.output);

    write_entire_file(tprint("%/jacket.toml", project), JACKET_TOML);
    jacket := passes("jacket run", project, "jacket", "run");
    check(contains(jacket.output, "42"), "jacket run prints 42", jacket.output);
    file_delete(tprint("%/jacket.toml", project));
}

teammate_route :: (project: string, teammate: string) {
    write_entire_file(tprint("%/.gitignore", project), "main\nmain.exe\nmain.pdb\nmain.obj\n.build/\n");
    passes("git add", project, "git", "add", "main.jai", ".gitignore", ".gitmodules", "jai-libs");
    passes("git commit", project, "git", "-c", "user.name=check", "-c", "user.email=check@example.com", "commit", "-q", "-m", "Use jai-libs");
    passes("a teammate clones", path_strip_filename(teammate), "git", "clone", "-q", project, teammate);
    passes("git submodule update --init", teammate, "git", "-c", "protocol.file.allow=always", "submodule", "update", "--init", "-q");
    passes("the teammate's libs", teammate, "jaic", "jai-libs/build.jai", "-interp", "--", "libs", "sqlite");
    passes("the teammate's build", teammate, "jaic", "main.jai", "-import_dir", "jai-libs/bindings", "-exe", "main");
    prints_42("the teammate's program", teammate);
}

offline_route :: (project: string) {
    build := tprint("%/jai-libs/build.jai", project);
    libs :: (build: string, extra: ..string) -> [] string {
        args: [..] string;
        array_add(*args, "jaic", build, "-interp", "--", "libs", "sqlite");
        array_add(*args, ..extra);
        return args;
    }
    folder := tprint("%/jai-libs/bindings/sqlite/lib/%", project, HOST);
    archive := tprint("%/%", folder, ARCHIVE);
    good, read_ok := read_entire_file(archive);
    if !read_ok { fail("can't read %", archive); return; }

    ran := passes("offline, with the archive here", project, ..libs(build, "offline"));
    check(contains(ran.output, "matches its checksums"), "it checked the checksums", ran.output);
    passes("offline and prebuilt-only, with the archive here", project, ..libs(build, "offline", "prebuilt-only"));

    // A rebuild needs upstream's source, which isn't here.
    refuses("offline and force, with no source here", project, libs(build, "offline", "force"), .["sqlite", "offline", "With a network, run:"], .["GET http"]);
    check(file_exists(archive) && file_exists(tprint("%/.prebuilt.sha256", folder)), "that left the archive and its record in place");
    passes("and it still counts as fetched", project, ..libs(build, "offline", "prebuilt-only"));

    write_entire_file(archive, tprint("%x", good));
    refuses("offline, with a damaged archive", project, libs(build, "offline"), .["doesn't match its checksums", "With a network, run:"], .["GET http"]);
    check(file_exists(archive), "that left the damaged archive where it was");
    write_entire_file(archive, good);

    moved := tprint("%.moved", folder);
    file_move(folder, moved);
    no_guess := string.["GET http", "ALL "];
    refuses("offline, with no archive", project, libs(build, "offline"), .["sqlite", "offline", "With a network, run:"], no_guess);
    check(!file_exists(archive), "that downloaded nothing");
    refuses("offline and prebuilt-only, with no archive", project, libs(build, "offline", "prebuilt-only"), .["sqlite: its archive isn't here", "With a network, run:"], no_guess);
    check(!file_exists(archive), "that downloaded nothing");

    // The variable alone does the same, for build.jai and for a script run by hand.
    set_offline_variable(true);
    refuses("JAI_LIBS_OFFLINE, with no archive", project, libs(build), .["sqlite", "offline", "With a network, run:"], no_guess);
    refuses("JAI_LIBS_OFFLINE, on a fetch script run by hand", project, .["jaic", "jai-libs/bindings/sqlite/tools/fetch.jai", "-interp"], .["offline, so not downloading"], no_guess);
    set_offline_variable(false);
    check(!file_exists(archive), "those downloaded nothing");

    file_move(moved, folder);
}

// Where no connection is possible: `offline` works, and the same command without it tries to connect.
no_network_route :: (project: string) {
    #if OS != .LINUX return;
    probe := run(project, "unshare", "-rn", "true");
    if !probe.ok { fail("unshare -rn isn't allowed here, so nothing was tried with no network:\n%", probe.output); return; }
    build := tprint("%/jai-libs/build.jai", project);
    passes("getting zstd too, with a network", project, "jaic", build, "-interp", "--", "libs", "zstd");

    passes("no network: libs offline", project, "unshare", "-rn", "jaic", build, "-interp", "--", "libs", "sqlite", "zstd", "offline");
    passes("no network: examples offline", project, "unshare", "-rn", "jaic", build, "-interp", "--", "examples", "sqlite", "zstd", "offline");
    passes("no network: test offline", project, "unshare", "-rn", "jaic", build, "-interp", "--", "test", "sqlite", "zstd", "offline");
    passes("no network: the program", project, "unshare", "-rn", tprint("%/%", project, PROGRAM));

    folder := tprint("%/jai-libs/bindings/sqlite/lib/%", project, HOST);
    moved := tprint("%.moved", folder);
    file_move(folder, moved);
    refuses("no network: offline with no archive", project, .["unshare", "-rn", "jaic", build, "-interp", "--", "libs", "sqlite", "offline"], .["sqlite", "offline", "With a network, run:"], .["GET http"]);
    // This one is the control: without `offline` the same command tries, and only the namespace stops it.
    refuses("no network: without offline it tries to connect", project, .["unshare", "-rn", "jaic", build, "-interp", "--", "libs", "sqlite"], .["GET https://"], .["offline, so not"]);
    file_move(moved, folder);
}

main :: () {
    args := get_command_line_arguments();
    if args.count < 2 { print("give an empty scratch folder\n"); exit(2); }
    scratch := args[1];
    set_working_directory(tprint("%../..", #filepath));
    repo := copy_string(get_working_directory());
    project := tprint("%/project", scratch);
    teammate := tprint("%/teammate", scratch);
    make_directory_if_it_does_not_exist(scratch, recursive = true);
    set_offline_variable(false);

    no_other_network_path(repo);
    submodule_route(repo, project);
    if !failures {
        teammate_route(project, teammate);
        offline_route(project);
        no_network_route(project);
    }

    print("\n");
    if failures { print("% FAILED\n", failures); exit(1); }
    print("ALL PASSED on %\n", HOST);
}
