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
    GetCurrentProcessId :: () -> u32 #foreign kernel32;
    set_offline_variable :: (value: string) { SetEnvironmentVariableA("JAI_LIBS_OFFLINE", temp_c_string(value)); }
    unset_offline_variable :: () { SetEnvironmentVariableA("JAI_LIBS_OFFLINE", null); }
    PROGRAM :: "main.exe";
    ARCHIVE :: "sqlite3.lib";
    ZSTD_ARCHIVE :: "zstd.lib";
} else {
    Posix :: #import "POSIX";
    set_offline_variable :: (value: string) { Posix.setenv("JAI_LIBS_OFFLINE", temp_c_string(value), 1); }
    unset_offline_variable :: () { Posix.unsetenv("JAI_LIBS_OFFLINE"); }
    PROGRAM :: "main";
    ARCHIVE :: "libsqlite3.a";
    ZSTD_ARCHIVE :: "libzstd.a";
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

// The compiler's message for a missing archive holds the command to run, which has to work from where the user is, as a
// shell would read it: this project's path has a space in it.
command_from_message :: (output: string) -> [] string {
    for line: split(output, "\n") {
        text := trim(line);
        if !begins_with(text, "jaic ") || !contains(text, "build.jai\" -interp -- libs sqlite") continue;
        words: [..] string;
        for piece, index: split(text, "\"") {
            if index % 2 == 1 array_add(*words, piece);   // inside quotes
            else for split(piece, " ") if it array_add(*words, it);
        }
        return words;
    }
    return .[];
}

// Every library with an archive says what to do when it's missing, rather than leaving the linker to say "not found".
every_missing_archive_has_a_message :: (project: string) {
    manifests := run(project, "git", "-C", "jai-libs", "ls-files", "bindings/*/jai-libs.toml");
    source := tprint("%/try_import.jai", project);
    for manifest: split(manifests.output, "\n") {
        manifest_path := trim(manifest);
        if !manifest_path continue;
        text := read_entire_file(tprint("%/jai-libs/%", project, manifest_path));
        if !contains(text, "\narchive =") && !begins_with(text, "archive =") continue;
        name := split(manifest_path, "/")[1];
        write_entire_file(source, tprint("#import \"%\";\nmain :: () {}\n", name));
        ran := run(project, "jaic", "try_import.jai", "-import_dir", "jai-libs/bindings", "-exe", "try_import");
        told := false;
        for line: split(ran.output, "\n") {
            words := trim(line);
            if begins_with(words, "jaic \"") || begins_with(words, "cd \"") told = true;
        }
        check(!ran.ok && told && contains(ran.output, "isn't here"), tprint("% says how to get its archive", name), ran.output);
    }
    file_delete(source);
}

// What can reach the network, among this repository's scripts. .github isn't started by build.jai. No \b here: macOS's grep
// doesn't have it.
NETWORK_WORDS :: "#import \"Extensions/(Http|Tls|Grpc|Postgres|Web|Service)|#import \"Socket\"|\"git\"[^)]*\"(clone|fetch|pull|push|ls-remote|submodule)\"|(^|[^a-zA-Z_])(curl|wget|aria2c)[^a-zA-Z_/]|\"(gh|ssh|scp|rsync|pip|pip3|uv|uvx|npm|npx|cargo|conan|vcpkg|brew|apt|apt-get|winget|choco)\"|FetchContent|ExternalProject|file\\(DOWNLOAD|urllib|http\\.client|^ *(import|from) +(requests|socket|ftplib|http)([ .]|$)";

network_scripts :: (folder: string) -> string {
    ran := run(folder, "git", "grep", "--untracked", "-lIE", NETWORK_WORDS, "--", "*.jai", "*.py", "*.sh", "*.cmake", "CMakeLists.txt", ":!.github/*", ":!*/vendor/*", ":!*/c/module.jai", ":!tests/submodule/check.jai", ":!tests/example_deps/check.jai");
    return trim(ran.output);
}

// Lines that match NETWORK_WORDS but can't reach the network, each checked by a reader: the file, the whole line as it
// stands (trimmed), and why. They aren't in `want` below, which means "reaches the network, so guards offline". A file
// is let off only if every line of it that matches is one of these and each of these still matches: another match in
// it, or a change to one of these lines, fails the check, so this can't cover a later real network call.
NETWORK_EXEMPTIONS :: string.[
    "libs/shell/tests/processes.jai", "if which(\"npm\") {", "looks npm up on PATH; no network",
    "libs/shell/tests/processes.jai", "text, text_error := output(cmd(\"npm\", \"--version\"));", "a version query only; no network",
    "tests/names/with_http.jai", "#import \"Extensions/Http\";", "names Http's types only; no_other_network_path checks that it calls nothing",
    "bindings/git2/tests/workflows.jai", "Socket :: #import \"Socket\";", "a server on 127.0.0.1 and the test's own connection to it; no_other_network_path checks that",
    "build_new/owned.jai", "// Some programs write for the build at a path: the compiler, curl, tar, and the tests. They get a folder that was made just before, with a name that can't be guessed, and the build holds it", "a comment; archive_tool.jai is what starts curl, and it is in `want`",
    "build_new/owned.jai", "// open while they work (hold_folder). On Linux the compiler, curl and tar are given the path of the open folder itself, /proc/<this process>/fd/<number>, and on Windows a held folder can't be renamed or", "a comment; archive_tool.jai is what starts curl, and it is in `want`",
];

// `found` (network_scripts' list) less the files NETWORK_EXEMPTIONS lets off, failing for any exemption that no longer
// holds exactly.
without_exemptions :: (folder: string, found: string) -> string {
    files: [..] string;
    for 0..NETWORK_EXEMPTIONS.count / 3 - 1 array_add_if_unique(*files, NETWORK_EXEMPTIONS[it * 3]);
    let_off: [..] string;
    for file: files {
        matched := run(folder, "git", "grep", "--untracked", "-hIE", NETWORK_WORDS, "--", file);
        lines: [..] string;
        for split(matched.output, "\n") if trim(it) array_add(*lines, trim(it));
        all_exempt := lines.count > 0;
        for line: lines {
            exempt := false;
            for 0..NETWORK_EXEMPTIONS.count / 3 - 1 if NETWORK_EXEMPTIONS[it * 3] == file && NETWORK_EXEMPTIONS[it * 3 + 1] == line exempt = true;
            check(exempt, tprint("% matches a network word only on its exempted lines", file), line);
            if !exempt all_exempt = false;
        }
        for 0..NETWORK_EXEMPTIONS.count / 3 - 1 {
            if NETWORK_EXEMPTIONS[it * 3] != file continue;
            text := NETWORK_EXEMPTIONS[it * 3 + 1];
            still := false;
            for lines if it == text still = true;
            check(still, tprint("%'s exempted line is there as it was (%)", file, NETWORK_EXEMPTIONS[it * 3 + 2]), text);
            if !still all_exempt = false;
        }
        if all_exempt array_add(*let_off, file);
    }
    kept: [..] string;
    for line: split(found, "\n") {
        off := false;
        for let_off if it == trim(line) off = true;
        if !off array_add(*kept, line);
    }
    return join(..kept, "\n");
}

// Only tools/build_common.jai may hold an HTTP client, where `offline` refuses it. Anything else that can reach the
// network has to be named here, with its own guard. Grepping can't prove a guard covers every path: a reader has to.
no_other_network_path :: (repo: string, scratch: string) {
    // First, that the search finds each way of doing it.
    trial := tprint("%/network_trial", scratch);
    make_directory_if_it_does_not_exist(trial, recursive = true);
    passes("a trial folder", trial, "git", "init", "-q");
    scripts := string.[
        "a.jai", "#import \"Extensions/Http\";",
        "b.jai", "main :: () { run_command(\"git\", \"fetch\", \"origin\"); }",
        "c.jai", "main :: () { run_command(\"git\", \"-C\", x, \"submodule\", \"update\"); }",
        "d.jai", "main :: () { run_command(\"sh\", \"-c\", \"curl -O https://example.com/x\"); }",
        "e.jai", "#import \"Socket\";",
        "f.py", "import urllib.request",
        "g.py", "import socket",
        "h.sh", "wget https://example.com/x",
        "i.jai", "main :: () { run_command(\"git\", \"clone\", x); }",
    ];
    for 0..scripts.count / 2 - 1 write_entire_file(tprint("%/%", trial, scripts[it * 2]), scripts[it * 2 + 1]);
    write_entire_file(tprint("%/innocent.jai", trial), "main :: () { run_command(\"git\", \"log\"); print(\"the push of a button\"); }");
    found_in_trial := network_scripts(trial);
    for 0..scripts.count / 2 - 1 check(contains(found_in_trial, scripts[it * 2]), tprint("the search finds %", scripts[it * 2 + 1]), found_in_trial);
    check(!contains(found_in_trial, "innocent"), "the search leaves ordinary git alone", found_in_trial);

    found := without_exemptions(repo, network_scripts(repo));
    want := "bindings/kbtextshape/tools/oracle/make_golden.py\nbuild_new/archive_tool.jai\nlibs/audio-plugin/tools/build_vst3_validator.jai\nlibs/audio-plugin/tools/fetch_validator.jai\ntests/build/check.py\ntests/submodule/download.jai\ntools/build_common.jai\ntools/build_common_new.jai";
    check(found == want, "the only scripts that can reach the network are the guarded ones", found);
    // download.jai is here for its server, on loopback, which it needs to count what tools/build_common.jai connects to.
    for string.["build_new/archive_tool.jai", "tests/build/check.py", "libs/audio-plugin/tools/build_vst3_validator.jai", "libs/audio-plugin/tools/fetch_validator.jai", "bindings/kbtextshape/tools/oracle/make_golden.py", "tests/submodule/download.jai", "tools/build_common_new.jai"] {
        text := read_entire_file(tprint("%/%", repo, it));
        check(contains(text, "die_if_offline") || contains(text, "JAI_LIBS_OFFLINE"), tprint("% checks for offline", it));
    }
    // with_http.jai's exempted line is an import, which would cover a later call too. A call needs a parenthesis, and the
    // file's only ones are in these two lines.
    with_http := read_entire_file(tprint("%/tests/names/with_http.jai", repo));
    check(split(with_http, "(").count == 3 && contains(with_http, "#assert !#exists(Note);") && contains(with_http, "check_http :: () -> bool {"), "tests/names/with_http.jai calls nothing", with_http);
    // git2's workflows.jai has a server of its own, on this machine. Its exempted line is an import, which would cover any connection.
    workflows := read_entire_file(tprint("%/bindings/git2/tests/workflows.jai", repo));
    local_only := true;
    sockets := 0;
    for split(workflows, "\n") {
        line := trim(it);
        if begins_with(line, "//") continue;
        if contains(line, "Socket.bind(") || contains(line, "Socket.connect(") {
            sockets += 1;
            if !contains(line, "\"127.0.0.1\"") && !contains(line, "Socket.connect(client, cast(*Socket.sockaddr) *server.address,") local_only = false;
        }
    }
    check(local_only && sockets == 2 && !contains(workflows, "Socket.getaddrinfo"), "bindings/git2/tests/workflows.jai connects only to its own server on 127.0.0.1", tprint("% lines that bind or connect", sockets));
    // git2's example talks HTTPS through its library. build.jai may only compile it.
    git2 := read_entire_file(tprint("%/bindings/git2/jai-libs.toml", repo));
    run_line := "";
    for split(git2, "\n") if begins_with(it, "run") run_line = it;
    check(run_line != "" && !contains(run_line, "clone_https"), "build.jai never runs git2's clone_https", run_line);
}

submodule_route :: (repo: string, project: string) {
    make_directory_if_it_does_not_exist(project, recursive = true);
    passes("git init", project, "git", "init", "-q");
    passes("git submodule add", project, "git", "-c", "protocol.file.allow=always", "submodule", "add", "-q", repo, "jai-libs");
    write_entire_file(tprint("%/main.jai", project), MAIN_JAI);
    every_missing_archive_has_a_message(project);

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
    // Set and not empty means offline, whatever the value.
    for string.["1", "0"] {
        set_offline_variable(it);
        refuses(tprint("JAI_LIBS_OFFLINE=%, with no archive", it), project, libs(build), .["sqlite", "offline", "With a network, run:"], no_guess);
        refuses(tprint("JAI_LIBS_OFFLINE=%, on a fetch script run by hand", it), project, .["jaic", "jai-libs/bindings/sqlite/tools/fetch.jai", "-interp"], .["offline, so not downloading"], no_guess);
        check(!file_exists(archive), "those downloaded nothing");
    }
    // Set but empty is the same as unset.
    set_offline_variable("");
    passes("JAI_LIBS_OFFLINE empty is online", project, ..libs(build));
    check(file_exists(archive), "that fetched it");
    unset_offline_variable();
    delete_directory_tree(folder);

    // A damaged download can't be got again offline, so it stays.
    zstd := tprint("%/jai-libs/bindings/zstd", project);
    make_directory_if_it_does_not_exist(tprint("%/.build", zstd));
    source_file := tprint("%/.build/zstd-%.tar.gz", zstd, "1.6.0");
    write_entire_file(source_file, "not much of an archive");
    refuses("offline, with a damaged download", project, .["jaic", build, "-interp", "--", "libs", "zstd", "force", "offline"], .["sha256 mismatch"]);
    check(file_exists(source_file), "that kept the damaged download");
    file_delete(source_file);

    file_move(moved, folder);
}

// A build from source that fails, or claims to work and doesn't, or is killed, costs nothing. The real build scripts are swapped
// for ones that behave so; every platform runs this, needing no compiler.
failed_builds_cost_nothing :: (project: string) {
    build := tprint("%/jai-libs/build.jai", project);
    zstd := tprint("%/jai-libs/bindings/zstd", project);
    script := tprint("%/tools/build_libs.jai", zstd);
    folder := tprint("%/lib/%", zstd, HOST);
    archive := tprint("%/%", folder, ZSTD_ARCHIVE);
    stamp := tprint("%/.prebuilt.sha256", folder);
    force := string.["jaic", build, "-interp", "--", "libs", "zstd", "force"];
    is_as_fetched :: (what: string, project: string, build: string, archive: string, good: string, stamp: string) {
        now := read_entire_file(archive, log_errors = false);
        check(now == good, tprint("% left the archive as it was", what));
        check(file_exists(stamp), tprint("% left its record", what));
        ran := passes(tprint("after that, % is accepted offline", what), project, "jaic", build, "-interp", "--", "libs", "zstd", "prebuilt-only", "offline");
        check(contains(ran.output, "matches its checksums"), tprint("after that, % still matches", what), ran.output);
    }

    passes("getting zstd", project, "jaic", build, "-interp", "--", "libs", "zstd");
    good := read_entire_file(archive);
    if !good { fail("no zstd archive"); return; }

    prelude := tprint("#import \"Basic\"; #import \"File\"; #import \"File_Utilities\";\nOUT :: \"lib/%/%\";\nmain :: () { set_working_directory(tprint(\"%\", #filepath)); make_directory_if_it_does_not_exist(\"lib/%\", recursive = true);\n", HOST, ZSTD_ARCHIVE, "%..", HOST);

    // Says it worked, and wrote nothing.
    write_entire_file(script, tprint("%}\n", prelude));
    refuses("a build that writes no archive", project, force, .["reported success"]);
    is_as_fetched("a build that writes no archive", project, build, archive, good, stamp);

    // Writes part of the file, then fails.
    write_entire_file(script, tprint("%write_entire_file(OUT, \"part\"); exit(1); }\n", prelude));
    refuses("a build that fails after writing", project, force, .["built from source"]);
    is_as_fetched("a build that fails after writing", project, build, archive, good, stamp);
    fetch := passes("the fetch script after that", project, "jaic", "jai-libs/bindings/zstd/tools/fetch.jai", "-interp");
    check(contains(fetch.output, "already installed"), "it finds the archive installed", fetch.output);

    // Killed part way, with no archive written: what was there before comes back.
    kept := tprint("%.before-build", folder);
    check(copy_directory(folder, kept), "a copy aside");
    file_delete(archive);
    ran_after := passes("the run after a killed build", project, "jaic", build, "-interp", "--", "libs", "zstd", "offline");
    check(contains(ran_after.output, "didn't finish"), "it says so", ran_after.output);
    check(!file_exists(kept), "it leaves nothing aside");
    is_as_fetched("a good archive", project, build, archive, good, stamp);

    // Killed part way, then a good archive comes by a fetch run by hand: it stays, and what's aside goes. A fetch adds files and
    // removes none, so what the build left beside it goes too, such as a half written shared library a program could load.
    backup := tprint("%.backup", folder);
    check(copy_directory(folder, backup), "keeping the good archive");
    make_directory_if_it_does_not_exist(kept);
    leftovers := string.["junk.so", "include/zstd.h", "include/deeper/x.h"];
    for leftovers {
        make_directory_if_it_does_not_exist(path_strip_filename(tprint("%/%", folder, it)), recursive = true);
        write_entire_file(tprint("%/%", folder, it), "left by the build");
    }
    make_directory_if_it_does_not_exist(tprint("%/empty", folder));
    fetched_after := passes("the run after a fetch following a killed build", project, "jaic", build, "-interp", "--", "libs", "zstd", "offline");
    check(contains(fetched_after.output, "keeping that"), "it keeps the good archive", fetched_after.output);
    check(!file_exists(kept), "it leaves nothing aside");
    for leftovers check(!file_exists(tprint("%/%", folder, it)), tprint("it removes %, which the fetch didn't list", it), fetched_after.output);
    check(!file_exists(tprint("%/include", folder)) && !file_exists(tprint("%/empty", folder)), "and the folders that leaves empty");
    check(contains(fetched_after.output, "removing") && contains(fetched_after.output, "junk.so"), "saying what it removed", fetched_after.output);
    is_as_fetched("a good archive", project, build, archive, good, stamp);

    // Killed after a build finished, while deleting what was there before: the next run finishes that, and asks nothing.
    done := tprint("%.after-build", folder);
    make_directory_if_it_does_not_exist(done);
    write_entire_file(tprint("%/old", done), "what was there before");
    finished := passes("the run after a build killed as it cleaned up", project, "jaic", build, "-interp", "--", "libs", "zstd", "offline");
    check(contains(finished.output, "had finished"), "it says the build had finished", finished.output);
    check(!file_exists(done), "it removes what was there before");
    is_as_fetched("a good archive", project, build, archive, good, stamp);

    // The same, but with an archive built here aside: that can't be fetched again, so it's the user's to choose.
    make_directory_if_it_does_not_exist(kept);
    write_entire_file(tprint("%/%", kept, ZSTD_ARCHIVE), "built here");
    refuses("a good archive, with one built here aside", project, .["jaic", build, "-interp", "--", "libs", "zstd", "offline"], .["what was there before", ".before-build", "Keep it", "go back"]);
    check(read_entire_file(tprint("%/%", kept, ZSTD_ARCHIVE), log_errors = false) == "built here", "that keeps the one aside");
    delete_directory_tree(kept);

    // Killed part way with an archive here that can't be checked, half written or made by hand: nothing is deleted, and nothing passes as built here.
    make_directory_if_it_does_not_exist(kept);
    check(file_delete(stamp), "no record of a fetch");
    write_entire_file(archive, "part");
    never_built := refuses("the run after a build was killed with an archive here", project, .["jaic", build, "-interp", "--", "libs", "zstd", "offline"], .["can't be checked", ".before-build", "Keep it", "go back"], .["built here"]);
    check(read_entire_file(archive, log_errors = false) == "part" && file_exists(kept), "that deletes nothing", never_built.output);

    // Choosing to keep it counts, as the user said so.
    delete_directory_tree(kept);
    kept_it := passes("the run after choosing to keep it", project, "jaic", build, "-interp", "--", "libs", "zstd", "offline");
    check(contains(kept_it.output, "built here"), "it's then called built here", kept_it.output);
    check(delete_directory_tree(folder) && file_move(backup, folder), "putting the good archive back");

    // A build that finds what was aside gone says so, rather than that it's still there, and leaves what's here.
    write_entire_file(script, tprint("%write_entire_file(OUT, \"made by something else\"); delete_directory_tree(tprint(\"lib/%.before-build\")); exit(1); }\n", prelude, HOST));
    check(copy_directory(folder, backup), "keeping the good archive");
    aside_gone := refuses("a failed build with nothing aside any more", project, .["jaic", build, "-interp", "--", "libs", "zstd", "force", "offline"], .["is gone"], .["still in"]);
    check(read_entire_file(archive, log_errors = false) == "made by something else", "it leaves what's here", aside_gone.output);
    check(delete_directory_tree(folder) && file_move(backup, folder), "putting the good archive back");

    // Two at once: the second says so, and touches nothing. Paths in the message work from anywhere.
    lock := tprint("%.lock", folder);
    make_directory_if_it_does_not_exist(lock);
    refuses("a run while another holds the lock", project, .["jaic", build, "-interp", "--", "libs", "zstd", "force", "offline"], .["my project", "jai-libs/bindings/zstd/lib/", ".lock", "another"]);
    check(read_entire_file(archive, log_errors = false) == good && file_exists(stamp), "that changed nothing");

    // The holder is alive, by its ID: this program.
    #if OS == .WINDOWS here := GetCurrentProcessId();
    else here := Posix.getpid();
    write_entire_file(tprint("%/pid", lock), tprint("%\n", here));
    refuses("a run while a live process holds the lock", project, .["jaic", build, "-interp", "--", "libs", "zstd", "force", "offline"], .["another", tprint("process %", here), "my project", "jai-libs/bindings/zstd/lib/"]);
    check(file_exists(lock) && read_entire_file(archive, log_errors = false) == good, "that changed nothing");

    // The holder is gone: no system uses an ID this high.
    write_entire_file(tprint("%/pid", lock), "2147483644\n");
    gone := passes("a run after the holder of the lock has gone", project, "jaic", build, "-interp", "--", "libs", "zstd", "offline");
    check(contains(gone.output, "taking it over"), "it says so", gone.output);
    check(!file_exists(lock), "it leaves no lock");
    is_as_fetched("a good archive", project, build, archive, good, stamp);

    // A lock from another machine or container: its ID means nothing here, so it isn't taken over, though no such process exists here.
    make_directory_if_it_does_not_exist(lock);
    write_entire_file(tprint("%/pid", lock), "2147483644\nsome other machine\n");
    refuses("a run while another machine holds the lock", project, .["jaic", build, "-interp", "--", "libs", "zstd", "force", "offline"], .["some other machine", "delete the folder", "my project"], .["taking it over"]);
    check(file_exists(lock) && read_entire_file(archive, log_errors = false) == good, "that changed nothing");

    // A process ID no system could have is a bad lock, not a crash.
    write_entire_file(tprint("%/pid", lock), "99999999999\n");
    refuses("a lock naming an impossible process", project, .["jaic", build, "-interp", "--", "libs", "zstd", "force", "offline"], .["names no process", "delete the folder"], .["at build.jai"]);
    check(delete_directory_tree(lock), "removing that lock");

    // Really killed, part way through a build, as Ctrl-C does: the next run needs nothing done first. The script waits, so it's still building then.
    write_entire_file(script, tprint("%sleep_milliseconds(15000); exit(1); }\n", prelude));
    process: Process;
    started := create_process(*process, "jaic", build, "-interp", "--", "libs", "zstd", "force", "offline", working_directory = project, capture_and_return_output = true);
    check(started, "starting a build to kill");
    machine := "";
    if started {
        waited := 0;
        while waited < 60000 && !file_exists(kept) { sleep_milliseconds(100); waited += 100; }
        check(file_exists(lock) && file_exists(kept), "it's under way, holding the lock");
        sleep_milliseconds(1000);
        // Which machine a lock from here names, for the checks after this.
        owner_text := read_entire_file(tprint("%/pid", lock), log_errors = false);
        _, _, machine = split_from_left(owner_text, #char "\n");
        machine = copy_string(trim(machine));
        kill_process(*process);
        get_process_result(*process);
        deinit(*process);
        after := passes("the run after that", project, "jaic", build, "-interp", "--", "libs", "zstd", "offline");
        check(contains(after.output, "taking it over") && contains(after.output, "didn't finish"), "it needs nothing deleted by hand", after.output);
        check(!file_exists(lock) && !file_exists(kept), "it leaves no lock, and nothing aside");
        is_as_fetched("a good archive", project, build, archive, good, stamp);
    }

    // Killed after writing an archive: nothing says if it's finished, so the next run takes the lock over, deletes nothing, and says what to do.
    write_entire_file(script, tprint("%write_entire_file(OUT, \"part\"); sleep_milliseconds(15000); exit(1); }\n", prelude));
    started = create_process(*process, "jaic", build, "-interp", "--", "libs", "zstd", "force", "offline", working_directory = project, capture_and_return_output = true);
    check(started, "starting a build that writes, to kill");
    if started {
        waited := 0;
        while waited < 60000 && read_entire_file(archive, log_errors = false) != "part" { sleep_milliseconds(100); waited += 100; }
        check(file_exists(lock) && file_exists(kept) && read_entire_file(archive, log_errors = false) == "part", "it's written part of an archive, holding the lock");
        kill_process(*process);
        get_process_result(*process);
        deinit(*process);
        after := refuses("the run after a build killed after writing", project, .["jaic", build, "-interp", "--", "libs", "zstd", "offline"], .["taking it over", "can't be checked", "half written", "Keep it", "go back", ".before-build"], .["built here"]);
        check(read_entire_file(archive, log_errors = false) == "part" && file_exists(kept), "it deletes nothing", after.output);
        check(!file_exists(lock), "it leaves no lock");
        // Going back, as the message says.
        check(delete_directory_tree(folder) && file_move(kept, folder), "going back to what was there before");
        is_as_fetched("going back", project, build, archive, good, stamp);
    }

    // A lock naming this machine and a process that's gone is taken over. One from this machine before a restart is too, though its
    // ID means nothing now: the same machine ID, with another boot ID. One with another machine ID isn't, whatever else it shares.
    check(machine != "", "a lock names its machine", machine);
    if machine {
        make_directory_if_it_does_not_exist(lock);
        write_entire_file(tprint("%/pid", lock), tprint("2147483644\n%\n", machine));
        same := passes("a run after a process on this machine left a lock", project, "jaic", build, "-interp", "--", "libs", "zstd", "offline");
        check(contains(same.output, "taking it over"), "it takes that over", same.output);
        check(contains(machine, " machine "), "a lock names the machine ID", machine);
        #if OS == .LINUX {
            boot := trim(run(project, "cat", "/proc/sys/kernel/random/boot_id").output);  // by `cat`: read_entire_file trusts /proc's size of 0
            id := trim(run(project, "cat", "/etc/machine-id").output);
            check(boot != "" && contains(machine, tprint("boot %", boot)), "a lock names this boot", machine);
            check(id != "" && contains(machine, tprint("machine %", id)), "a lock names /etc/machine-id", machine);
        }
        found_id, before_id, after_id := split_from_left(machine, " machine ");
        if found_id {
            // Another machine ID: the first character changed.
            other := tprint("% machine %0%", before_id, ifx after_id[0] == #char "0" then "1" else "0", slice(after_id, 1, after_id.count - 1));
            make_directory_if_it_does_not_exist(lock);
            write_entire_file(tprint("%/pid", lock), tprint("2147483644\n%\n", other));
            refuses("a run after a lock from another machine ID", project, .["jaic", build, "-interp", "--", "libs", "zstd", "force", "offline"], .["delete the folder", "another machine"], .["taking it over"]);
            check(file_exists(lock) && read_entire_file(archive, log_errors = false) == good, "that changed nothing");
            delete_directory_tree(lock);
        }
        #if OS != .WINDOWS {
            found, before := split_from_left(machine, " boot ");
            check(found, "a lock names the boot", machine);
            if found {
                make_directory_if_it_does_not_exist(lock);
                write_entire_file(tprint("%/pid", lock), tprint("4000000\n% boot 11111111-2222-3333-4444-555555555555\n", before));
                // Written during this boot, it may be a live owner's on a cloned machine or in a sandbox sharing this one's IDs.
                refuses("a run after a lock naming another boot, written since this one began", project, .["jaic", build, "-interp", "--", "libs", "zstd", "force", "offline"], .["process 4000000", "delete the folder"], .["taking it over"]);
                check(file_exists(lock) && read_entire_file(archive, log_errors = false) == good, "that changed nothing");
                passes("dating the lock to 2000", project, "touch", "-t", "200001010000", tprint("%/pid", lock));
                restarted := passes("a run after a lock from before a restart", project, "jaic", build, "-interp", "--", "libs", "zstd", "offline");
                check(contains(restarted.output, "before it restarted, so taking it over"), "it takes that over, saying why", restarted.output);
                check(!file_exists(lock), "it leaves no lock");
                is_as_fetched("a good archive", project, build, archive, good, stamp);
                // A live ID from before a restart is someone else's now, so it's taken over: but only if the lock was written
                // before this boot began, as a boot ID can be faked while its owner runs. Written now, it's refused.
                #if OS == .WINDOWS here_now := GetCurrentProcessId(); else here_now := Posix.getpid();
                make_directory_if_it_does_not_exist(lock);
                write_entire_file(tprint("%/pid", lock), tprint("%\n% boot 00000000-0000-0000-0000-000000000000\n", here_now, before));
                refuses("a run after a lock naming a live ID and another boot, written since this one began", project, .["jaic", build, "-interp", "--", "libs", "zstd", "force", "offline"], .[tprint("process %", here_now), "delete the folder"], .["taking it over"]);
                check(file_exists(lock) && read_entire_file(archive, log_errors = false) == good, "that changed nothing");
                passes("dating the lock to 2000", project, "touch", "-t", "200001010000", tprint("%/pid", lock));
                live := passes("a run after a lock from before a restart naming a live ID", project, "jaic", build, "-interp", "--", "libs", "zstd", "offline");
                check(contains(live.output, "before it restarted"), "it takes that over", live.output);
                check(!file_exists(lock), "it leaves no lock");
                // No machine ID, or systemd's "uninitialized" before a first boot finishes, the same on every computer then: the
                // same host and namespace with another boot could be another computer, so never taken over. Linux only: the
                // machine ID files replaced in a mount namespace.
                #if OS == .LINUX { found_m, before_m := split_from_left(before, " machine "); if found_m {
                    hidden := #string END
printf "$5" > "$4/id"
for f in /etc/machine-id /var/lib/dbus/machine-id; do [ -e "$f" ] && { mount --bind "$4/id" "$f" || exit 90; }; done
echo "id=[$(cat /etc/machine-id)]"
mkdir -p "$2"
printf '2147483644\n%s%s boot 00000000-0000-0000-0000-000000000000\n' "$1" "$6" > "$2/pid"
jaic "$3" -interp -- libs zstd force offline; echo "rc=$?"
END;
                    // Each: what the machine ID files hold, and what the lock says after the host and namespace.
                    cases := string.["", "", "uninitialized\n", " machine uninitialized"];
                    for 0..cases.count / 2 - 1 {
                        content := cases[it * 2];
                        no_id := run(project, "unshare", "-rm", "bash", "-c", hidden, "script", before_m, lock, build, project, content, cases[it * 2 + 1]);
                        check(contains(no_id.output, tprint("id=[%]", trim(content))) && contains(no_id.output, "rc=1") && contains(no_id.output, "before a restart") && !contains(no_id.output, "taking it over"), tprint("with a machine ID of \"%\", a lock from another boot isn't taken over", trim(content)), no_id.output);
                        check(file_exists(lock) && read_entire_file(archive, log_errors = false) == good, "that changed nothing");
                        delete_directory_tree(lock);
                    }
                    file_delete(tprint("%/id", project));
                } }
            }
        }
    }

    // A boot ID faked in a mount namespace while a real `libs` holds the lock: the lock was written since this boot began, so
    // it isn't taken over, and the two never work on one folder. Linux only: `unshare`.
    #if OS == .LINUX {
        write_entire_file(script, tprint("%sleep_milliseconds(15000); exit(1); }\n", prelude));
        holder: Process;
        holding := create_process(*holder, "jaic", build, "-interp", "--", "libs", "zstd", "force", "offline", working_directory = project, capture_and_return_output = true);
        check(holding, "starting a build that holds the lock");
        if holding {
            waited := 0;
            while waited < 60000 && !file_exists(kept) { sleep_milliseconds(100); waited += 100; }
            owner_before := read_entire_file(tprint("%/pid", lock), log_errors = false);
            check(owner_before != "", "it holds the lock");
            faked := #string END
printf '11111111-2222-3333-4444-555555555555\n' > "$3/fake_boot_id"
mount --bind "$3/fake_boot_id" /proc/sys/kernel/random/boot_id || exit 90
echo "boot=[$(cat /proc/sys/kernel/random/boot_id)]"
jaic "$1" -interp -- libs zstd offline; echo "rc=$?"
END;
            second := run(project, "unshare", "-rm", "bash", "-c", faked, "script", build, lock, project);
            check(contains(second.output, "boot=[11111111-2222-3333-4444-555555555555]"), "the namespace has another boot ID", second.output);
            check(contains(second.output, "rc=1") && contains(second.output, "is working on it") && !contains(second.output, "taking it over"), "a live owner's lock isn't taken over for a faked boot ID", second.output);
            check(read_entire_file(tprint("%/pid", lock), log_errors = false) == owner_before && file_exists(kept), "the owner still holds it, with its work aside", second.output);
            file_delete(tprint("%/fake_boot_id", project));
            kill_process(*holder);
            get_process_result(*holder);
            deinit(*holder);
            after := passes("the run after that owner is killed", project, "jaic", build, "-interp", "--", "libs", "zstd", "offline");
            check(contains(after.output, "taking it over") && contains(after.output, "didn't finish"), "then it's taken over", after.output);
            is_as_fetched("a good archive", project, build, archive, good, stamp);
        }
    }

    // With no host name, a lock still names this machine as it's read back, so one left here is taken over. Linux only: `unshare`.
    #if OS == .LINUX {
        write_entire_file(script, tprint("%sleep_milliseconds(15000); exit(1); }\n", prelude));
        nameless := #string END
python3 -I -c 'import socket; socket.sethostname("")' || exit 90
python3 -I -c 'import socket, sys; sys.exit(socket.gethostname() != "")' || exit 91
lock=$1; build=$2
jaic "$build" -interp -- libs zstd force offline > /dev/null 2>&1 &
p=$!
for i in $(seq 600); do [ -s "$lock/pid" ] && [ -e "$lock/../$(basename "$lock" .lock).before-build" ] && break; sleep 0.1; done
sleep 1
echo "machine=[$(sed -n 2p "$lock/pid")]"
kill -9 $p; wait $p
jaic "$build" -interp -- libs zstd offline; echo "after=$?"
END;
        nameless_ran := run(project, "unshare", "-ru", "bash", "-c", nameless, "script", lock, build);
        check(contains(nameless_ran.output, "machine=[pid:["), "with no host name, a lock names the machine with nothing before it", nameless_ran.output);
        check(contains(nameless_ran.output, "taking it over") && contains(nameless_ran.output, "after=0"), "and one left by a killed build is taken over", nameless_ran.output);
        check(!file_exists(lock) && !file_exists(kept), "it leaves no lock, and nothing aside");
        is_as_fetched("a good archive", project, build, archive, good, stamp);
    }

    // Nothing here needs writing, so a lib/ that can't be written is no reason to stop, or to blame another `libs`.
    #if OS != .WINDOWS if Posix.geteuid() != 0 {
        library_lib := path_strip_filename(folder);
        passes("making lib/ read-only", project, "chmod", "555", library_lib);
        read_only := run(project, "jaic", build, "-interp", "--", "libs", "zstd", "offline");
        passes("making it writable", project, "chmod", "755", library_lib);
        check(read_only.ok && !contains(read_only.output, "another"), "a read-only lib/ with its archive here is fine", read_only.output);
    }

    // A real one: the archive it writes counts, unstamped, as built here.
    write_entire_file(script, tprint("%write_entire_file(OUT, \"built here\"); }\n", prelude));
    passes("a build that works", project, ..force);
    check(!file_exists(stamp), "it leaves no record of a fetch");
    check(!file_exists(tprint("%.before-build", folder)) && !file_exists(tprint("%.after-build", folder)), "it leaves nothing aside");
    check(!file_exists(lock), "it leaves no lock");
    // A shared build from the old code would give `#run` different results from the program.
    for string.["libzstd.so"] check(!file_exists(tprint("%/%", folder, it)), tprint("it keeps no % from before", it));
    ran := passes("what it built counts offline", project, "jaic", build, "-interp", "--", "libs", "zstd", "offline");
    check(contains(ran.output, "built here"), "and is called built here", ran.output);
    refuses("but not as prebuilt", project, .["jaic", build, "-interp", "--", "libs", "zstd", "prebuilt-only", "offline"], .["wasn't fetched"]);

    passes("putting the script back", zstd, "git", "checkout", "--", "tools/build_libs.jai");
    delete_directory_tree(folder);
    passes("getting zstd again", project, "jaic", build, "-interp", "--", "libs", "zstd");
}

// A full disk: a filesystem too small for the archive, in a mount namespace. Nothing partial is ever accepted, and an
// older archive already there stays as it was. Linux only: `unshare` again.
disk_full :: (project: string) {
    #if OS == .LINUX {
        build := tprint("%/jai-libs/build.jai", project);
        lib := tprint("%/jai-libs/bindings/zstd/lib", project);
        folder := tprint("%/%", lib, HOST);
        total := 0;
        for file_list(folder) total += read_entire_file(it).count;
        size := total * 3 / 4 / 1024;   // More than the compressed download, less than the download and the files together
        passes("a copy for later", project, "cp", "-r", lib, tprint("%.good", lib));

        script := #string END
lib=$1; folder=$2; archive=$3; build=$4; empty_kb=$5; older_kb=$6
mount -t tmpfs -o size=${older_kb}k tmpfs "$lib" || exit 99
cp -r "$lib.good/." "$lib/" || exit 98
sed -i '1s/.*/an older release/' "$folder/.prebuilt.sha256" || exit 97
jaic "$build" -interp -- libs zstd prebuilt-only; echo "older=$?"
cmp "$archive" "$lib.good/$(basename "$folder")/$(basename "$archive")"; echo "older_same=$?"
head -1 "$folder/.prebuilt.sha256"
umount "$lib" || exit 96
mount -t tmpfs -o size=${empty_kb}k tmpfs "$lib" || exit 95
jaic "$build" -interp -- libs zstd prebuilt-only; echo "empty=$?"
jaic "$build" -interp -- libs zstd offline; echo "empty_offline=$?"
jaic "$build" -interp -- libs zstd; echo "empty_online=$?"
END;
        ran := run(project, "unshare", "-rm", "bash", "-c", script, "script", lib, folder, tprint("%/%", folder, ZSTD_ARCHIVE), build, tprint("%", size), tprint("%", size + total / 1024));
        for string.["older_same=0", "an older release"] check(contains(ran.output, it), tprint("a full disk leaves an older archive: %", it), ran.output);
        for string.["older=0", "empty=0", "empty_offline=0", "empty_online=0"] check(!contains(ran.output, it), tprint("a full disk is an error, not: %", it), ran.output);
        for string.["older=", "empty=", "empty_offline=", "empty_online="] check(contains(ran.output, it), tprint("the full disk script got to %", it), ran.output);
        delete_directory_tree(tprint("%.good", lib));
    }
}

// A cleanup that can't finish is an error, not a success that the next run then has to guess about. Not on Windows: chmod.
cleanup_fails :: (project: string) {
    #if OS != .WINDOWS {
        build := tprint("%/jai-libs/build.jai", project);
        zstd := tprint("%/jai-libs/bindings/zstd", project);
        folder := tprint("%/lib/%", zstd, HOST);
        kept := tprint("%.after-build", folder);
        write_entire_file(tprint("%/tools/build_libs.jai", zstd), tprint("#import \"Basic\"; #import \"File\"; #import \"File_Utilities\";\nmain :: () { set_working_directory(tprint(\"%\", #filepath)); write_entire_file(\"lib/%/%\", \"built here\"); }\n", "%..", HOST, ZSTD_ARCHIVE));
        // A read-only folder inside: macOS won't even rename a read-only folder, so that wouldn't get as far as the cleanup.
        stuck := tprint("%/stuck", folder);
        make_directory_if_it_does_not_exist(stuck);
        write_entire_file(tprint("%/file", stuck), "x");
        passes("making a folder in the library's lib read-only", project, "chmod", "555", stuck);
        refuses("a build whose cleanup fails", project, .["jaic", build, "-interp", "--", "libs", "zstd", "force"], .[".after-build", "Delete that"], .["ALL "]);
        passes("making it writable", project, "chmod", "-R", "u+w", kept);
        delete_directory_tree(kept);
        delete_directory_tree(folder);
        passes("putting the script back", zstd, "git", "checkout", "--", "tools/build_libs.jai");
        passes("getting zstd again", project, "jaic", build, "-interp", "--", "libs", "zstd");
    }
}

// What a killed fetch leaves is never something git sees, here where audio-plugin unpacks among tracked files.
killed_fetch_stays_ignored :: (project: string) {
    #if OS != .WINDOWS {
        plugin := tprint("%/jai-libs/libs/audio-plugin", project);
        passes("audio-plugin's fetcher builds", plugin, "jaic", "tools/fetch.jai", "-exe", "tools/fetch.bin");
        limited := run(plugin, "bash", "-c", "ulimit -f 100; exec tools/fetch.bin");
        check(!limited.ok, "a size limit kills audio-plugin's fetch", limited.output);
        status := run(tprint("%/jai-libs", project), "git", "status", "--porcelain");
        check(trim(status.output) == "", "git doesn't see what that left", status.output);
    }
}

// Killed while unpacking: a file size limit stops the program in the middle of writing the archive. Windows has no such limit.
killed_while_unpacking :: (project: string) {
    #if OS != .WINDOWS {
        build := tprint("%/jai-libs/build.jai", project);
        zstd := tprint("%/jai-libs/bindings/zstd", project);
        folder := tprint("%/lib/%", zstd, HOST);
        archive := tprint("%/%", folder, ZSTD_ARCHIVE);
        whole := read_entire_file(archive);
        limit_kb := whole.count * 9 / 10 / 1024;   // More than the compressed download, less than the archive
        delete_directory_tree(folder);
        passes("the fetcher builds", zstd, "jaic", "tools/fetch.jai", "-exe", "tools/fetch.bin");
        // A write that only comes up short, with room left for the record: only checking the write itself catches it.
        short := run(zstd, "bash", "-c", tprint("trap '' XFSZ; ulimit -f %; exec tools/fetch.bin", limit_kb));
        check(!short.ok, "a short write fails the fetch", short.output);
        check(!file_exists(archive), "and installs nothing");
        limited := run(zstd, "bash", "-c", tprint("ulimit -f %; exec tools/fetch.bin", limit_kb));
        check(!limited.ok, "a size limit kills the fetch while it writes the archive", limited.output);
        check(!file_exists(archive) || read_entire_file(archive) == whole, "no partial archive is in place");
        refuses("after that, offline doesn't accept what's here", project, .["jaic", build, "-interp", "--", "libs", "zstd", "offline"], .["With a network, run:"]);
        passes("a run with a network repairs it", project, "jaic", build, "-interp", "--", "libs", "zstd");
        check(read_entire_file(archive) == whole, "with the whole archive");
    }
}

// Where no connection is possible: `offline` works, and the same command without it tries to connect.
no_network_route :: (project: string) {
    #if OS != .LINUX return;
    probe := run(project, "unshare", "-rn", "true");
    if !probe.ok { fail("unshare -rn isn't allowed here, so nothing was tried with no network:\n%", probe.output); return; }
    build := tprint("%/jai-libs/build.jai", project);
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
    project := tprint("%/my project", scratch);
    teammate := tprint("%/teammate", scratch);
    make_directory_if_it_does_not_exist(scratch, recursive = true);
    unset_offline_variable();

    no_other_network_path(repo, scratch);
    submodule_route(repo, project);
    if !failures {
        teammate_route(project, teammate);
        offline_route(project);
        failed_builds_cost_nothing(project);
        killed_while_unpacking(project);
        disk_full(project);
        cleanup_fails(project);
        killed_fetch_stays_ignored(project);
        no_network_route(project);
        end := passes("git status at the end", tprint("%/jai-libs", project), "git", "status", "--porcelain");
        check(trim(end.output) == "", "the submodule is clean at the end", end.output);
    }

    print("\n");
    if failures { print("% FAILED\n", failures); exit(1); }
    print("ALL PASSED on %\n", HOST);
}
