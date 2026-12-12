// Finds the scripts of this repository that can reach the network, and fails for one that isn't known to be guarded.
// It only reads the repository, with git. check.jai and network.jai run it. This file holds the words it looks for, and check.jai adds a
// submodule from this disk, so neither is searched.

// What can reach the network, among this repository's scripts. .github isn't started by build.jai. No \b here: macOS's grep
// doesn't have it.
NETWORK_WORDS :: "#import \"Extensions/(Http|Tls|Grpc|Postgres|Web|Service)|#import \"Socket\"|\"git\"[^)]*\"(clone|fetch|pull|push|ls-remote|submodule)\"|(^|[^a-zA-Z_])(curl|wget|aria2c)[^a-zA-Z_/]|\"(gh|ssh|scp|rsync|pip|pip3|uv|uvx|npm|npx|cargo|conan|vcpkg|brew|apt|apt-get|winget|choco)\"|FetchContent|ExternalProject|file\\(DOWNLOAD|urllib|http\\.client|^ *(import|from) +(requests|socket|ftplib|http)([ .]|$)";

network_scripts :: (folder: string) -> string {
    ran := run(folder, "git", "grep", "--untracked", "-lIE", NETWORK_WORDS, "--", "*.jai", "*.py", "*.sh", "*.cmake", "CMakeLists.txt", ":!.github/*", ":!*/vendor/*", ":!*/c/module.jai", ":!tests/submodule/check.jai", ":!tests/submodule/network_search.jai", ":!tests/example_deps/check.jai");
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
