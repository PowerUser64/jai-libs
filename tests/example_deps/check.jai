// Tests that an example folder's own jai-libs.toml is what gets its libraries, on the platform it runs on, from nothing:
//   jaic tests/example_deps/check.jai -exe .build/example_deps_check && .build/example_deps_check <empty scratch folder> [new]
// With `new` it asks build_new.jai, which takes build.jai's place later. Give an absolute path. It needs git and a network. Each case is a fresh clone of this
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

new_build := false;

// The only place that knows how the build is started.
build_command :: (args: [] string) -> [] string {
    command: [..] string;
    if new_build array_add(*command, "jaic", "build_new.jai", "-");
    else         array_add(*command, "jaic", "build.jai", "-interp", "--");
    array_add(*command, ..args);
    return command;
}

// Where the two say the same thing in other words.
either :: (old: [] string, new: [] string) -> [] string { return ifx new_build then new else old; }

// The build system, in a clone: a command that must work, saying all of `says`.
works :: (clone: string, what: string, args: [] string, says: [] string = .[]) {
    ran := run(clone, ..build_command(args));
    if !ran.ok { fail("% should have worked:\n%", what, ran.output); return; }
    for says if !contains(ran.output, it) { fail("% should say \"%\":\n%", what, it, ran.output); return; }
    print("ok    %\n", what);
}

// A command that must fail, saying all of `says`.
refused :: (clone: string, what: string, args: [] string, says: [] string) {
    ran := run(clone, ..build_command(args));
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

// The old build reads every file in examples/, and the new one compiles those that the manifest lists, and sees what each brings in.
add_example :: (clone: string, library: string, name: string) {
    path := tprint("%/bindings/%/jai-libs.toml", clone, library);
    text := read_entire_file(path);
    if !contains(text, "\nrun = [") { fail("% has no `run = [`", path); return; }
    write_entire_file(path, replace(text, "\nrun = [", tprint("\nrun = [\"%\", ", name)));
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
    works(clone, "examples rnnoise, with only rnnoise here", .["examples", "rnnoise"], either(
        .["rnnoise runs resample/resample", "rnnoise builds denoise_wav/denoise_wav"],
        .["example bindings/rnnoise/examples/resample/resample: builds and runs", "example bindings/rnnoise/examples/denoise_wav/denoise_wav: builds"]));
    check(has_archive(clone, "soxr"), "it fetched soxr");

    clone = fresh_clone();
    works(clone, "libs midi", .["libs", "midi"]);
    check(!has_archive(clone, "miniaudio"), "midi by itself needs nothing fetched");
    works(clone, "examples midi, with nothing here", .["examples", "midi"], either(
        .["midi runs audio_plugin_events/audio_plugin_events"],
        .["example libs/midi/examples/audio_plugin_events/audio_plugin_events: builds and runs"]));
    check(has_archive(clone, "miniaudio"), "it fetched what audio-plugin needs");

    clone = fresh_clone();
    works(clone, "libs staffpad-timestretch", .["libs", "staffpad-timestretch"]);
    works(clone, "examples staffpad-timestretch, with nothing here", .["examples", "staffpad-timestretch"], either(
        .["staffpad-timestretch builds plugin/build"],
        .["example ports/staffpad-timestretch/examples/plugin/build: builds"]));
}

offline_says_what_is_missing :: () {
    clone := fresh_clone();
    works(clone, "libs rnnoise", .["libs", "rnnoise"]);
    refused(clone, "examples rnnoise offline, with soxr missing", .["examples", "rnnoise", "offline"], either(
        .["soxr", "offline nothing can be downloaded", "With a network, run:"],
        .["soxr", "offline nothing can be downloaded", "With a network, "]));
    check(!has_archive(clone, "soxr"), "that fetched nothing");
}

// An entry taken out fails twice over: the check of what's imported, and, for a library with an archive, the build itself.
a_missing_entry_fails :: () {
    clone := fresh_clone();
    remove_need(clone, "bindings/rnnoise/examples/resample/jai-libs.toml", "soxr");
    remove_need(clone, "bindings/rnnoise/examples/denoise_wav/jai-libs.toml", "soxr");
    works(clone, "libs rnnoise", .["libs", "rnnoise"]);
    refused(clone, "examples rnnoise, with soxr taken out of its folders", .["examples", "rnnoise"], either(
        .["imports soxr", "soxr: the archive for this platform isn't here"],
        .["brings in soxr, which bindings/rnnoise/examples/resample/jai-libs.toml doesn't list", "soxr: the archive for this platform isn't here"]));
    check(!has_archive(clone, "soxr"), "soxr really wasn't here");

    clone = fresh_clone();
    remove_need(clone, "libs/midi/examples/audio_plugin_events/jai-libs.toml", "audio-plugin");
    refused(clone, "examples midi, with audio-plugin taken out of its folder", .["examples", "midi"], either(
        .["imports audio-plugin"], .["brings in audio-plugin, which libs/midi/examples/audio_plugin_events/jai-libs.toml doesn't list"]));

    clone = fresh_clone();
    write_entire_file(tprint("%/bindings/rnnoise/examples/uses_soxr.jai", clone), "#import \"rnnoise\";\n#import \"soxr\";\nmain :: () {}\n");
    if new_build add_example(clone, "rnnoise", "uses_soxr");
    works(clone, "libs rnnoise", .["libs", "rnnoise"]);
    refused(clone, "a single file importing another library", .["examples", "rnnoise"], either(
        .["imports soxr", "is a folder with its own"], .["brings in soxr, which bindings/rnnoise/jai-libs.toml doesn't list"]));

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
    // A modules/ folder counts only if the compiler would find the module there: an empty one, it passes over for the library.
    modules := tprint("%/bindings/rnnoise/examples/modules", clone);
    make_directory_if_it_does_not_exist(tprint("%/soxr", modules), recursive = true);
    write_entire_file(file, "#import \"soxr\";\n");
    refused(clone, "the import check finds: an import past an empty modules/soxr", .["examples", "rnnoise"], .["uses_soxr.jai imports soxr"]);
    write_entire_file(tprint("%/soxr/module.jai", modules), "\n");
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
        ran := run(clone, ..build_command(.["examples", "rnnoise"]));
        check(!contains(ran.output, "uses_soxr.jai imports"), tprint("the import check leaves alone: %", trim(it)), ran.output);
    }
    file_delete(file);

    // A file loaded from a folder below finds the main program's modules/ too, so that's not the library either.
    nested := tprint("%/bindings/rnnoise/examples/parts/uses_soxr.jai", clone);
    make_directory_if_it_does_not_exist(path_strip_filename(nested));
    write_entire_file(nested, "#import \"soxr\";\n");
    ran := run(clone, ..build_command(.["examples", "rnnoise"]));
    check(!contains(ran.output, "uses_soxr.jai imports"), "the import check leaves alone: a file below examples/ using examples/modules", ran.output);
    // modules/soxr.jai counts as much as modules/soxr/module.jai.
    delete_directory_tree(tprint("%/soxr", modules));
    write_entire_file(tprint("%/soxr.jai", modules), "\n");
    ran = run(clone, ..build_command(.["examples", "rnnoise"]));
    check(!contains(ran.output, "uses_soxr.jai imports"), "the import check leaves alone: an import of modules/soxr.jai", ran.output);
    delete_directory_tree(modules);
    refused(clone, "the import check finds: a file below examples/ with no modules/ to use", .["examples", "rnnoise"], .["parts/uses_soxr.jai imports soxr"]);
    delete_directory_tree(path_strip_filename(nested));

    // What the lexer objects to, the compiler may not: either way its message says which file it's in.
    write_entire_file(file, "#import \"rnnoise\";\nmain :: () { print(\"%\\%\"); }\n");
    ran = run(clone, ..build_command(.["examples", "rnnoise"]));
    check(!contains(ran.output, "unknown string escape") || contains(ran.output, "that's in"), "a message from the lexer names its file", ran.output);
    check(!contains(ran.output, "unknown string escape") || contains(ran.output, "uses_soxr.jai, which this reads"), "the right file", ran.output);
    file_delete(file);

    // The library's own module: what it imports is what `needs` lists. Its tools/ aren't the module.
    module_file := tprint("%/bindings/rnnoise/extra.jai", clone);
    write_entire_file(module_file, "#import \"soxr\";\n");
    refused(clone, "the import check finds: the library's module importing a library it doesn't need", .["examples", "rnnoise"], .["extra.jai imports soxr", "doesn't list in `needs`"]);
    file_delete(module_file);
    tool := tprint("%/bindings/rnnoise/tools/uses_soxr.jai", clone);
    write_entire_file(tool, "#import \"soxr\";\n");
    works(clone, "the import check leaves alone: a tool", .["examples", "rnnoise"]);
    file_delete(tool);
    // modules/ beside a module file holds what it imports, as the compiler searches it first.
    write_entire_file(module_file, "#import \"soxr\";\n");
    make_directory_if_it_does_not_exist(tprint("%/bindings/rnnoise/modules/soxr", clone), recursive = true);
    write_entire_file(tprint("%/bindings/rnnoise/modules/soxr/module.jai", clone), "\n");
    works(clone, "the import check leaves alone: a module importing from modules/ beside it", .["examples", "rnnoise"]);
    file_delete(module_file);
    delete_directory_tree(tprint("%/bindings/rnnoise/modules", clone));
    // A file in vendor/ isn't the module by its place, but one the module `#load`s is.
    vendored := tprint("%/bindings/rnnoise/vendor/v.jai", clone);
    make_directory_if_it_does_not_exist(path_strip_filename(vendored));
    write_entire_file(vendored, "#import \"soxr\";\n");
    works(clone, "the import check leaves alone: a vendored file nothing loads", .["examples", "rnnoise"]);
    module_path := tprint("%/bindings/rnnoise/module.jai", clone);
    module_text := read_entire_file(module_path);
    write_entire_file(module_path, tprint("%\n#load \"vendor/../vendor/v.jai\";\n", module_text));
    refused(clone, "the import check finds: an import in a file the module loads from vendor/", .["examples", "rnnoise"], .["vendor/v.jai imports soxr", "doesn't list in `needs`"]);
    write_entire_file(module_path, module_text);
    file_delete(vendored);
    // tests/ deeper in, as in bindings/sqlite/orm/tests, isn't the module either.
    nested_test := tprint("%/bindings/rnnoise/part/tests/t.jai", clone);
    make_directory_if_it_does_not_exist(path_strip_filename(nested_test), recursive = true);
    write_entire_file(nested_test, "#import \"soxr\";\n");
    works(clone, "the import check leaves alone: a test in a folder below the module", .["examples", "rnnoise"]);
    delete_directory_tree(tprint("%/bindings/rnnoise/part", clone));

    // A single file may use what its library needs on every platform, not what it needs only on Windows: `libs` fetches that only there.
    clone = fresh_clone();
    write_entire_file(tprint("%/bindings/sherpa-onnx/examples/uses_onnxruntime.jai", clone), "#import \"sherpa-onnx\";\n#import \"onnxruntime\";\nmain :: () {}\n");
    refused(clone, "a single file importing a library its library needs only on Windows", .["examples", "sherpa-onnx"], .["uses_onnxruntime.jai imports onnxruntime", "doesn't need on every platform"]);
}

// The new build learns from the compiler what a program brings in. So it needs none of the old one's care with comments and strings, and it doesn't see a file that no program compiles.
the_compiler_sees_imports :: () {
    clone := fresh_clone();
    works(clone, "libs rnnoise soxr", .["libs", "rnnoise", "soxr"]);
    add_example(clone, "rnnoise", "uses_soxr");
    file := tprint("%/bindings/rnnoise/examples/uses_soxr.jai", clone);
    for string.[
        "#import\t\"soxr\";\n",
        "#import \"Basic\"; #import \"soxr\";\n",
        "S :: #import \"soxr/c\";\n",
        "S :: #import,file \"../../soxr/module.jai\";\n",
        "S :: #import,dir \"../../soxr\";\n",
    ] {
        write_entire_file(file, tprint("%main :: () {}\n", it));
        refused(clone, tprint("the build finds: %", trim(it)), .["imports", "rnnoise"], .["brings in soxr, which bindings/rnnoise/jai-libs.toml doesn't list"]);
    }
    for string.[
        "// #import \"soxr\";\n",
        "/* #import \"soxr\"; */\n",
        "T :: #string END\n#import \"soxr\";\nEND\n",
        "T :: \"#import \\\"soxr\\\"\";\n",
    ] {
        write_entire_file(file, tprint("%main :: () {}\n", it));
        works(clone, tprint("the build leaves alone: %", trim(it)), .["imports", "rnnoise"]);
    }
    // From modules/ beside the program, which the compiler searches first, so it isn't the library.
    modules := tprint("%/bindings/rnnoise/examples/modules", clone);
    make_directory_if_it_does_not_exist(tprint("%/soxr", modules), recursive = true);
    write_entire_file(file, "#import \"soxr\";\nmain :: () {}\n");
    refused(clone, "the build finds: an import past an empty modules/soxr", .["imports", "rnnoise"], .["brings in soxr"]);
    write_entire_file(tprint("%/soxr/module.jai", modules), "\n");
    works(clone, "the build leaves alone: an import from modules/", .["imports", "rnnoise"]);
    delete_directory_tree(modules);
    write_entire_file(file, "main :: () {}\n");

    // The library's own module, and a file that it loads from vendor/.
    vendored := tprint("%/bindings/rnnoise/vendor/v.jai", clone);
    make_directory_if_it_does_not_exist(path_strip_filename(vendored));
    write_entire_file(vendored, "#import \"soxr\";\n");
    works(clone, "the build leaves alone: a vendored file nothing loads", .["imports", "rnnoise"]);
    module_path := tprint("%/bindings/rnnoise/module.jai", clone);
    module_text := read_entire_file(module_path);
    write_entire_file(module_path, tprint("%\n#load \"vendor/../vendor/v.jai\";\n", module_text));
    refused(clone, "the build finds: an import in a file the module loads from vendor/", .["imports", "rnnoise"], .["brings in soxr, which bindings/rnnoise/jai-libs.toml doesn't list"]);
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
    if args.count < 2 || args.count > 3 || (args.count == 3 && args[2] != "new") { print("usage: example_deps_check <empty scratch folder> [new]\n"); exit(2); }
    scratch = args[1];
    new_build = args.count == 3;
    set_working_directory(tprint("%../..", #filepath));
    repo = copy_string(get_working_directory());
    make_directory_if_it_does_not_exist(scratch, recursive = true);

    libs_fetch_only_what_the_library_imports();
    examples_fetch_what_their_folders_list();
    offline_says_what_is_missing();
    a_missing_entry_fails();
    if new_build the_compiler_sees_imports();
    else         the_import_check_reads_code();
    package_note_on_example_needs();

    print("\n");
    if failures { print("% FAILED\n", failures); exit(1); }
    print("ALL PASSED on %\n", HOST);
}
