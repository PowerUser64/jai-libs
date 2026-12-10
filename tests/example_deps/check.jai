// Tests that an example folder's own jai-libs.toml is what gets its libraries, on the platform it runs on, from nothing:
//   jaic check.jai -interp -- <empty scratch folder>
// Give an absolute path: -interp starts in this file's folder. It needs git and a network. Each case is a fresh clone of this
// checkout's HEAD commit, so commit what you want tested. The cases that remove an entry are what make the others mean something.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";

#if OS == .LINUX && CPU == .X64        HOST :: "linux-x64";
else #if OS == .LINUX && CPU == .ARM64 HOST :: "linux-arm64";
else #if OS == .MACOS && CPU == .ARM64 HOST :: "macos-arm64";
else #if OS == .MACOS && CPU == .X64   HOST :: "macos-x64";
else #if OS == .WINDOWS && CPU == .X64 HOST :: "windows-x64";

failures := 0;

Ran :: struct { ok: bool; output: string; }

run :: (cwd: string, args: ..string) -> Ran {
    result, out, err := run_command(..args, working_directory = cwd, capture_and_return_output = true);
    return .{result.type == .EXITED && result.exit_code == 0, tprint("%\n%", out, err)};
}

fail :: (format: string, args: ..Any) {
    print("FAIL  ");
    print(format, ..args);
    print("\n");
    failures += 1;
}

check :: (condition: bool, what: string, detail := "") {
    if condition print("ok    %\n", what);
    else fail("%: %", what, detail);
}

// The build system, in a clone: a command that must work, saying all of `says`.
works :: (clone: string, what: string, args: [] string, says: [] string = .[]) {
    command: [..] string;
    array_add(*command, "jaic", "build.jai", "-interp", "--");
    array_add(*command, ..args);
    ran := run(clone, ..command);
    if !ran.ok { fail("% should have worked:\n%", what, ran.output); return; }
    for says if !contains(ran.output, it) { fail("% should say \"%\":\n%", what, it, ran.output); return; }
    print("ok    %\n", what);
}

// A command that must fail, saying all of `says`.
refused :: (clone: string, what: string, args: [] string, says: [] string) {
    command: [..] string;
    array_add(*command, "jaic", "build.jai", "-interp", "--");
    array_add(*command, ..args);
    ran := run(clone, ..command);
    if ran.ok { fail("% should have failed:\n%", what, ran.output); return; }
    for says if !contains(ran.output, it) { fail("% should say \"%\":\n%", what, it, ran.output); return; }
    print("ok    %\n", what);
}

clone_count := 0;
repo: string;
scratch: string;

fresh_clone :: () -> string {
    clone_count += 1;
    clone := tprint("%/clone-%", scratch, clone_count);
    ran := run(scratch, "git", "clone", "-q", repo, clone);
    if !ran.ok { print("FAIL  can't clone %:\n%\n", repo, ran.output); exit(1); }
    return clone;
}

// Whether `libs` or `examples` fetched this library's archive.
has_archive :: (clone: string, library: string) -> bool {
    #if OS == .WINDOWS file := tprint("%.lib", library); else file := tprint("lib%.a", library);
    return file_exists(tprint("%/bindings/%/lib/%/%", clone, library, HOST, file));
}

// Writes a manifest back without one entry of its `needs`.
remove_need :: (clone: string, manifest: string, need: string) {
    path := tprint("%/%", clone, manifest);
    text, ok := read_entire_file(path);
    entry := tprint(", \"%\"", need);
    if !ok || !contains(text, entry) { fail("% doesn't list % as this expects:\n%", manifest, need, text); return; }
    write_entire_file(path, replace(text, entry, ""));
}

libs_fetch_only_what_the_library_imports :: () {
    clone := fresh_clone();
    works(clone, "libs rnnoise", .["libs", "rnnoise"]);
    check(has_archive(clone, "rnnoise"), "it fetches rnnoise");
    check(!has_archive(clone, "soxr"), "it doesn't fetch soxr, which only its examples use");

    clone = fresh_clone();
    works(clone, "libs audio-plugin", .["libs", "audio-plugin"]);
    check(has_archive(clone, "miniaudio"), "it fetches miniaudio, which its standalone wrapper uses");
    check(!has_archive(clone, "rnnoise"), "it doesn't fetch rnnoise, which only an example uses");
    check(!has_archive(clone, "soxr"), "nor soxr");
}

examples_fetch_what_their_folders_list :: () {
    clone := fresh_clone();
    works(clone, "libs rnnoise", .["libs", "rnnoise"]);
    works(clone, "examples rnnoise, with only rnnoise here", .["examples", "rnnoise"], .["rnnoise runs resample/resample", "rnnoise builds denoise_wav/denoise_wav"]);
    check(has_archive(clone, "soxr"), "it fetched soxr");

    clone = fresh_clone();
    works(clone, "libs midi", .["libs", "midi"]);
    check(!has_archive(clone, "miniaudio"), "midi by itself needs nothing fetched");
    works(clone, "examples midi, with nothing here", .["examples", "midi"], .["midi runs audio_plugin_events/audio_plugin_events"]);
    check(has_archive(clone, "miniaudio"), "it fetched what audio-plugin needs");

    clone = fresh_clone();
    works(clone, "libs staffpad-timestretch", .["libs", "staffpad-timestretch"]);
    works(clone, "examples staffpad-timestretch, with nothing here", .["examples", "staffpad-timestretch"], .["staffpad-timestretch builds plugin/build"]);
}

offline_says_what_is_missing :: () {
    clone := fresh_clone();
    works(clone, "libs rnnoise", .["libs", "rnnoise"]);
    refused(clone, "examples rnnoise offline, with soxr missing", .["examples", "rnnoise", "offline"], .["soxr", "offline nothing can be downloaded", "With a network, run:"]);
    check(!has_archive(clone, "soxr"), "that fetched nothing");
}

// An entry taken out fails twice over: the check of what's imported, and, for a library with an archive, the build itself.
a_missing_entry_fails :: () {
    clone := fresh_clone();
    remove_need(clone, "bindings/rnnoise/examples/resample/jai-libs.toml", "soxr");
    remove_need(clone, "bindings/rnnoise/examples/denoise_wav/jai-libs.toml", "soxr");
    works(clone, "libs rnnoise", .["libs", "rnnoise"]);
    refused(clone, "examples rnnoise, with soxr taken out of its folders", .["examples", "rnnoise"], .["imports soxr", "soxr: the archive for this platform isn't here"]);
    check(!has_archive(clone, "soxr"), "soxr really wasn't here");

    clone = fresh_clone();
    remove_need(clone, "libs/midi/examples/audio_plugin_events/jai-libs.toml", "audio-plugin");
    refused(clone, "examples midi, with audio-plugin taken out of its folder", .["examples", "midi"], .["imports audio-plugin"]);

    clone = fresh_clone();
    write_entire_file(tprint("%/bindings/rnnoise/examples/uses_soxr.jai", clone), "#import \"rnnoise\";\n#import \"soxr\";\nmain :: () {}\n");
    works(clone, "libs rnnoise", .["libs", "rnnoise"]);
    refused(clone, "a single file importing another library", .["examples", "rnnoise"], .["imports soxr", "is a folder with its own"]);

    clone = fresh_clone();
    path := tprint("%/bindings/rnnoise/examples/resample/jai-libs.toml", clone);
    text := read_entire_file(path);
    write_entire_file(path, replace(text, "\"soxr\"", "\"no-such-library\""));
    works(clone, "libs rnnoise", .["libs", "rnnoise"]);
    refused(clone, "a folder listing a library that doesn't exist", .["examples", "rnnoise"], .["no-such-library", "no library has that name"]);
}

// What the check of imports must find, and what it must leave alone. A file that isn't in any list, so it's read and not built.
the_import_check_reads_code :: () {
    clone := fresh_clone();
    works(clone, "libs rnnoise", .["libs", "rnnoise"]);
    file := tprint("%/bindings/rnnoise/examples/uses_soxr.jai", clone);
    ways := string.[
        "#import\t\"soxr\";\n",
        "#import  \"soxr\";\n",
        "#import \"Basic\"; #import \"soxr\";\n",
        "S :: #import \"soxr/c\";\n",
        "S :: #import,file \"../../soxr/module.jai\";\n",
        "S :: #import,dir \"../../soxr\";\n",
    ];
    for ways {
        write_entire_file(file, it);
        refused(clone, tprint("the import check finds: %", trim(it)), .["examples", "rnnoise"], .["uses_soxr.jai imports soxr"]);
    }
    make_directory_if_it_does_not_exist(tprint("%/bindings/rnnoise/examples/modules/soxr", clone), recursive = true);
    harmless := string.[
        "// #import \"soxr\";\n",
        "/* #import \"soxr\"; */\n",
        "T :: #string END\n#import \"soxr\";\nEND\n",
        "T :: \"#import \\\"soxr\\\"\";\n",
        "S :: #import,file \"modules/soxr/module.jai\";\n",
        "#import \"soxr\";\n",  // from the modules folder beside it
    ];
    for harmless {
        write_entire_file(file, it);
        ran := run(clone, "jaic", "build.jai", "-interp", "--", "examples", "rnnoise");
        check(!contains(ran.output, "uses_soxr.jai imports"), tprint("the import check leaves alone: %", trim(it)), ran.output);
    }
}

// PACKAGE.txt says what an example folder needs, and says nothing of one needing only its library.
package_note_on_example_needs :: () {
    #if OS != .WINDOWS {
        clone := fresh_clone();
        path := tprint("%/bindings/rnnoise/examples/denoise_wav/jai-libs.toml", clone);
        text := read_entire_file(path);
        write_entire_file(path, replace(text, ", \"soxr\"", ""));
        make_directory_if_it_does_not_exist(tprint("%/.build/empty", clone), recursive = true);
        built := run(clone, "jaic", "tools/package.jai", "-exe", ".build/package");
        if !built.ok { fail("the package tool doesn't build:\n%", built.output); return; }
        packed := run(clone, tprint("%/.build/package", clone), ".build/out", "rnnoise", HOST, ".build/empty");
        if !packed.ok { fail("the package tool failed:\n%", packed.output); return; }
        unpacked := run(clone, "tar", "xzf", tprint(".build/out/rnnoise-%.tar.gz", HOST), "-O", "rnnoise/PACKAGE.txt");
        check(contains(unpacked.output, "examples/resample/ also needs, beside this folder: soxr."), "PACKAGE.txt says what an example needs", unpacked.output);
        check(!contains(unpacked.output, "denoise_wav") && !contains(unpacked.output, ": ."), "and nothing of one that needs only its library", unpacked.output);
    }
}

main :: () {
    args := get_command_line_arguments();
    if args.count < 2 { print("give an empty scratch folder\n"); exit(2); }
    scratch = args[1];
    set_working_directory(tprint("%../..", #filepath));
    repo = copy_string(get_working_directory());
    make_directory_if_it_does_not_exist(scratch, recursive = true);

    libs_fetch_only_what_the_library_imports();
    examples_fetch_what_their_folders_list();
    offline_says_what_is_missing();
    a_missing_entry_fails();
    the_import_check_reads_code();
    package_note_on_example_needs();

    print("\n");
    if failures { print("% FAILED\n", failures); exit(1); }
    print("ALL PASSED on %\n", HOST);
}
