// libs/audio-plugin's build_plugin from the outside: small plugins and build scripts written in a folder of each check's own, built as an author
// does, and what the build says, leaves and refuses. Every path that a build could change is in that folder, also where the build would be
// wrong: the output folder is four levels down.
//
// Nothing here starts a compiler. This file is a metaprogram: the compiler that's running it compiles each author's build script in a
// workspace of its own, as build_new does for `tests_need` (build_new/compile.jai), and checks what it did. A build that's refused makes the
// whole compile fail, on both compilers (docs/OFFICIAL_JAI_COMPATIBILITY.md, entry 13), and why it was refused is only in what the compiler
// prints. So it takes two steps, from the repository's root, with the archives that audio-plugin imports:
//
//     <compiler> tests/build_plugin/check.jai - [name...] > build_plugin.log 2>&1        its exit code says nothing
//     .build/build_plugin/said build_plugin.log .build/build_plugin/results.txt         this one does
//
// The names choose checks, by their whole name (below, in NAMES); none is all of them for this system. The first step writes its results,
// and what each build must have said, into results.txt, whose last line is DONE only if it got to its end. The second, a program that the
// first compiles (said.jai), reads the output and exits with 0 only if every check passed, every build said what it had to, and the run got
// to its end. What a refused build said is found by the script's path in the compiler's message, not by where the message is, so the order
// of what's printed doesn't matter. audio-plugin.yml runs them on every platform.
//
// Everything is in .build/build_plugin: the second step's program, the results, the plugins and what the compiler wrote. A run refuses to
// start, and writes nothing, if that folder is there: delete it first (`rm -rf .build/build_plugin`, or in PowerShell
// `Remove-Item -Recurse -Force .build\build_plugin`). Nothing here deletes it, as the official compiler has no way to delete a folder tree.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "String";
#import "Process";
#load "../../libs/audio-plugin/build/symbols.jai";     // missing_symbols
#load "../../libs/audio-plugin/build/bundle.jai";      // path_kind, and the lock that a build takes

BEGINS :: "[build_plugin] build ";      // then its number and the check's name, on a line of their own
ENDS   :: "[build_plugin] end of build ";

NAMES :: string.[
    "what_any_library_of_a_name_has_counts",
    "a_plugin_that_calls_what_nobody_has_fails_its_build",
    "a_name_with_a_dot_is_kept_whole",
    "a_refused_bundle_fails_the_build_and_changes_nothing",
    "a_name_cant_reach_outside_the_output_folder",
    "builds_of_one_plugin_finish_or_say_why_not",
    "an_audio_unit_that_isnt_built_writes_nothing",
    "nothing_is_written_through_the_work_folder",
    "a_signed_bundle_can_be_built_again",
];

run_check :: (name: string) {
    if name == {
      case "what_any_library_of_a_name_has_counts";                 what_any_library_of_a_name_has_counts();
      case "a_plugin_that_calls_what_nobody_has_fails_its_build";   a_plugin_that_calls_what_nobody_has_fails_its_build();
      case "a_name_with_a_dot_is_kept_whole";                       a_name_with_a_dot_is_kept_whole();
      case "a_refused_bundle_fails_the_build_and_changes_nothing";  a_refused_bundle_fails_the_build_and_changes_nothing();
      case "a_name_cant_reach_outside_the_output_folder";           a_name_cant_reach_outside_the_output_folder();
      case "builds_of_one_plugin_finish_or_say_why_not";            builds_of_one_plugin_finish_or_say_why_not();
      case "an_audio_unit_that_isnt_built_writes_nothing";          an_audio_unit_that_isnt_built_writes_nothing();
      case "nothing_is_written_through_the_work_folder";            nothing_is_written_through_the_work_folder();
      case "a_signed_bundle_can_be_built_again";                    a_signed_bundle_can_be_built_again();
    }
}

// Which run on this system.
for_this_system :: (name: string) -> bool {
    if name == "what_any_library_of_a_name_has_counts" || name == "a_plugin_that_calls_what_nobody_has_fails_its_build" return OS == .LINUX;
    if name == "nothing_is_written_through_the_work_folder" return OS != .WINDOWS;
    if name == "a_signed_bundle_can_be_built_again" return OS == .MACOS;
    return true;
}

// ---- This run: its folders, its results, and what the checks use. ----

repository: string;
work: string;           // .build/build_plugin, this run's own
root: string;           // the current check's own folder in it
current: string;        // the current check's name
results: String_Builder;
builds := 0;
failures := 0;
passes := 0;

note :: (line: string) { append(*results, line); append(*results, "\n"); }

// What the old tests' expect was. `build` is the build whose output says more, or 0.
expect :: (ok: bool, what: string, build := 0, loc := #caller_location) {
    line := tprint("%1 %2: %3 (check.jai:%4)%5", ifx ok then "PASS" else "FAIL", current, what, loc.line_number, ifx build then tprint(" [build %]", build) else "");
    for line if it == #char "\n" line[it_index] = #char " ";
    note(line);
    if ok passes += 1;
    else { failures += 1; print("%\n", line); }
}

// That build `build`'s part of the compiler's output holds `text`. The second step decides.
expect_said :: (build: int, text: string, loc := #caller_location) {
    note(tprint("SAYS % % %:% %", build, current, "check.jai", loc.line_number, text));
}

// `path`, if it's somewhere in the current check's folder, reached through no link, and as plain as a path gets. Otherwise the run ends here,
// before the call that it's an argument of can happen, and without a DONE.
inside :: (path: string) -> string {
    why := "";
    if path.count <= root.count + 1 || slice(path, 0, root.count) != root || path[root.count] != #char "/" why = "outside the check's folder";
    else for cast([] u8) path if it == 0 || it == #char "\\" why = "not a plain path";
    if !why {
        parts := split(slice(path, root.count + 1, path.count - root.count - 1), "/",, temp);
        so_far := root;
        for parts {
            if it == "" || it == "." || it == ".." { why = "not a plain path"; break; }
            so_far = tprint("%/%", so_far, it);
            if it_index < parts.count - 1 && path_kind(so_far) == .LINK { why = "goes through a link"; break; }
        }
    }
    if why {
        print("STOP %: % is %. Nothing more is done\n", current, path, why);
        exit(1);
    }
    return path;
}

bytes_of :: (path: string) -> string {
    bytes := read_entire_file(path, log_errors = false,, temp);
    return bytes;
}

// A plugin that gives `level` for every sample, and a build script for it. Returns the output folder, with the script beside it.
write_plugin :: (name: string, level := "0.5") -> string {
    here := tprint("%/a/b/c", root);
    make_directory_if_it_does_not_exist(inside(here), recursive = true);
    write_entire_file(inside(tprint("%/mine.jai", here)), tprint(#string JAI
#import "audio-plugin";
Mine :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.mine", name = "Mine", vendor = "jai-libs", version = "1.2.3"};
    level: float = 0.5; @Param(min=0,max=1)
    process :: (p: *Mine, b: *Process_Block) { for b.outputs for * out: it out.* = %; }
}
#insert #run export_plugin(Mine, .{formats = .[.CLAP, .VST3, .LV2, .AU]});
JAI, level));
    // As the README has it: the result isn't looked at.
    write_entire_file(inside(tprint("%/build.jai", here)), tprint("#import \"audio-plugin/build\";\n#run build_plugin(.{source = \"mine.jai\", name = \"%\", output_dir = \"out\"});\n", name));
    return tprint("%/out", here);
}

// Compiles `file` in a workspace of its own, with libs/ to import from, from the folder `run_in`, as `<compiler> <file> -import_dir <libs>`
// there would. Whether it compiled, and the number of its part of the output.
compile :: (file: string, run_in: string, target := OS, type_check_only := false, also_bindings := false) -> ok: bool, build: int {
    builds += 1;
    build := builds;
    out := tprint("%/compiled/%", work, build);     // where the compiler may write, outside the check's folder
    make_directory_if_it_does_not_exist(tprint("%/intermediate", out), recursive = true);
    set_working_directory(run_in);
    defer set_working_directory(repository);
    print("\n%1%2 %3\n", BEGINS, build, current);
    w := compiler_create_workspace(tprint("build_plugin %", build));
    options := get_build_options(w);
    options.output_executable_name = "build";
    options.output_path = out;
    options.intermediate_path = tprint("%/intermediate", out);
    options.compile_time_command_line = .[];
    if type_check_only options.output_type = .NO_OUTPUT;
    options.os_target = target;
    paths: [..] string;
    array_add(*paths, tprint("%/libs", repository));
    if also_bindings array_add(*paths, tprint("%/bindings", repository));
    array_add(*paths, ..options.import_path);
    options.import_path = paths;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_file(file, w);
    ok := false;
    while true {
        message := compiler_wait_for_message();
        if !message || message.workspace != w continue;
        if message.kind == .COMPLETE { ok = (cast(*Message_Complete) message).error_code == .NONE; break; }
    }
    compiler_end_intercept(w);
    print("%1%2 %3: %4\n", ENDS, build, current, ifx ok then "it compiled" else "it failed");
    return ok, build;
}

// The author's build script in a/b/c, as `<compiler> build.jai -import_dir <libs>` there.
run_build :: () -> ok: bool, build: int {
    here := tprint("%/a/b/c", root);
    ok, build := compile(tprint("%/build.jai", here), here);
    return ok, build;
}

// Programs that this run compiles and starts, into its folder: said.jai, and open_vst3.jai when it's needed.
compile_program :: (name: string) -> path: string {
    folder := work;
    out := tprint("%/%-objects", work, name);
    make_directory_if_it_does_not_exist(out, recursive = true);
    w := compiler_create_workspace(name);
    options := get_build_options(w);
    options.output_executable_name = name;
    options.output_path = folder;
    options.intermediate_path = out;
    options.compile_time_command_line = .[];
    paths: [..] string;
    array_add(*paths, tprint("%/libs", repository));
    array_add(*paths, tprint("%/bindings", repository));
    array_add(*paths, ..options.import_path);
    options.import_path = paths;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_file(tprint("%/tests/build_plugin/%.jai", repository, name), w);
    ok := false;
    while true {
        message := compiler_wait_for_message();
        if !message || message.workspace != w continue;
        if message.kind == .COMPLETE { ok = (cast(*Message_Complete) message).error_code == .NONE; break; }
    }
    compiler_end_intercept(w);
    #if OS == .WINDOWS path := tprint("%/%.exe", folder, name); else path := tprint("%/%", folder, name);
    if !ok || !file_exists(path) return "";
    return path;
}

#if OS == .WINDOWS      VST3_BINARY :: "Contents/x86_64-win/%.vst3";
else #if OS == .MACOS   VST3_BINARY :: "Contents/MacOS/%";
else #if CPU == .ARM64  VST3_BINARY :: "Contents/aarch64-linux/%.so";
else                    VST3_BINARY :: "Contents/x86_64-linux/%.so";
#if OS == .WINDOWS      LV2_ENDING :: ".dll";
else #if OS == .MACOS   LV2_ENDING :: ".dylib";
else                    LV2_ENDING :: ".so";

binaries :: (out: string, name: string) -> [3] string {
    result: [3] string;
    #if OS == .MACOS result[0] = tprint("%1/%2.clap/Contents/MacOS/%2", out, name);
    else             result[0] = tprint("%1/%2.clap", out, name);
    result[1] = tprint("%1/%2.vst3/%3", out, name, tprint(VST3_BINARY, name));
    result[2] = tprint("%1/%2.lv2/%2%3", out, name, LV2_ENDING);
    return result;
}

// ---- The checks. ----

#if OS == .LINUX {
    // Under a name of its own: symbols.jai has a Posix, which the official compiler may see here and Jacket doesn't.
    Posix_Here :: #import "POSIX";

    // On Linux a linker doesn't mind a procedure that no library has, and a host then can't load the plugin, or crashes. The build says
    // so, and writes nothing. The builds run in this process, so what's unset here is unset for them.
    a_plugin_that_calls_what_nobody_has_fails_its_build :: () {
        Posix_Here.unsetenv("LD_LIBRARY_PATH");
        out := write_plugin("Mine", level = "nowhere(0.5)");
        source := inside(tprint("%/a/b/c/mine.jai", root));
        script := inside(tprint("%/a/b/c/build.jai", root));
        whole := read_entire_file(source,, temp);
        write_entire_file(source, tprint("%\nnowhere_lib :: #system_library \"libc\";\nnowhere :: (x: float) -> float #foreign nowhere_lib \"jai_libs_no_such_procedure\";\n", whole));
        ok, build := run_build();
        expect(!ok, "a plugin that calls what no library has was built", build);
        expect_said(build, "Mine.so calls jai_libs_no_such_procedure, and none of the libraries that it's linked with has it");
        for binaries(out, "Mine") expect(!file_exists(it), tprint("% wasn't written", it), build);
        // Nothing is said where it's meant, and where the loader may look elsewhere.
        for string.["check_symbols = false", "link_args = .[\"-Wl,-rpath,/nowhere\"]", "link_args = .[\"-Wl,--disable-new-dtags,-rpath,/nowhere\"]"] {
            write_entire_file(script, tprint("#import \"audio-plugin/build\";\n#run build_plugin(.{source = \"mine.jai\", name = \"Mine\", output_dir = \"out\", %});\n", it));
            ok, build = run_build();
            expect(ok, tprint("with % it's built", it), build);
        }
        // One that's in a library which the plugin names.
        write_plugin("Mine", level = "nowhere(0.5)");
        write_entire_file(source, tprint("%\nnowhere_lib :: #system_library \"libm\";\nnowhere :: (x: float) -> float #foreign nowhere_lib \"tanf\";\n", whole));
        ok, build = run_build();
        expect(ok, "one that calls libm's tanf, and names libm, is built", build);
    }

    // The system's libm under the C library's name stands for an old or a new library beside the right one. No compiler in this one.
    what_any_library_of_a_name_has_counts :: () {
        Posix_Here.unsetenv("LD_LIBRARY_PATH");
        dir := root;
        find :: (name: string) -> string { for SYSTEM_FOLDERS if file_exists(tprint("%/%", it, name)) return tprint("%/%", it, name); return ""; }
        loader_name := ifx CPU == .ARM64 then "ld-linux-aarch64.so.1" else "ld-linux-x86-64.so.2";
        libm, libc, loader := find("libm.so.6"), find("libc.so.6"), find(loader_name);
        if !libm || !libc || !loader { note(tprint("SKIP %: no C library in the usual folders", current)); return; }
        write_entire_file(inside(tprint("%/libc.so.6", dir)), read_entire_file(libm,, temp));
        write_entire_file(inside(tprint("%/%", dir, loader_name)), read_entire_file(loader,, temp));       // which both name
        expect(missing_symbols(libm).count == 0, tprint("libm.so.6 lacks %", missing_symbols(libm)));
        expect(missing_symbols(libm, .[dir], cache = "").count > 0, "the wrong library alone hasn't everything");
        Posix_Here.setenv("LD_LIBRARY_PATH", "/nowhere", 1);
        expect(missing_symbols(libm, .[dir], cache = "").count == 0, "it says nothing while LD_LIBRARY_PATH is set");
        Posix_Here.unsetenv("LD_LIBRARY_PATH");
        both: [..] string;
        both.allocator = temp;
        array_add(*both, dir);
        array_add(*both, ..SYSTEM_FOLDERS);
        expect(missing_symbols(libm, both, cache = "").count == 0, tprint("with the wrong one first it lacks %", missing_symbols(libm, both, cache = "")));
        // The right one is known to ldconfig's cache only, between others.
        cache := tprint("%/cache", dir);
        write_entire_file(inside(cache), tprint("ld.so-1.7.0\0\x01junk\0libc.so.6\0/nowhere/libc.so.6\0%\0/nowhere/xlibc.so.6\0", libc));
        expect(missing_symbols(libm, .[dir], cache).count == 0, tprint("from the cache it lacks %", missing_symbols(libm, .[dir], cache)));
    }
} else {
    a_plugin_that_calls_what_nobody_has_fails_its_build :: () {}
    what_any_library_of_a_name_has_counts :: () {}
}

a_name_with_a_dot_is_kept_whole :: () {
    out := write_plugin("Gain 1.0");
    ok, build := run_build();
    expect(ok, "it's built", build);
    for binaries(out, "Gain 1.0") expect(file_exists(it), tprint("% is there", it), build);
    json := bytes_of(tprint("%/Gain 1.0.vst3/Contents/Resources/moduleinfo.json", out));
    expect(contains(json, "\"Name\": \"Gain 1.0\""), tprint("moduleinfo.json names it: %", json));
    manifest := bytes_of(tprint("%/Gain 1.0.lv2/manifest.ttl", out));
    expect(contains(manifest, join("<Gain%201.0", LV2_ENDING, ">",, temp)), tprint("manifest.ttl names the library: %", manifest));
    expect(contains(manifest, "<Gain%201.0.ttl>"), tprint("manifest.ttl names Gain 1.0.ttl: %", manifest));
    expect(file_exists(tprint("%/Gain 1.0.lv2/Gain 1.0.ttl", out)), "Gain 1.0.ttl is there");
    // A host opens it: in a program of its own, which this run compiles, so that the plugin's code doesn't run inside the compiler.
    opener := compile_program("open_vst3");
    expect(opener != "", "open_vst3.jai compiled");
    if opener {
        result, said, err := run_command(opener, tprint("%/Gain 1.0.vst3", out), capture_and_return_output = true,, temp);
        expect(result.type == .EXITED && result.exit_code == 0, tprint("a host opens Gain 1.0.vst3: %1%2", said, err));
    }
}

// Both ways a refusal was missed: the script's exit code, and files of two versions side by side.
a_refused_bundle_fails_the_build_and_changes_nothing :: () {
    out := write_plugin("Mine");
    ok, build := run_build();
    expect(ok, "it's built", build);
    before: [3] string;
    for binaries(out, "Mine") { before[it_index] = bytes_of(it); expect(before[it_index].count > 0, tprint("% was written", it), build); }

    // VST3 comes second of the three. A file stands where its folder goes.
    file_move(inside(tprint("%/Mine.vst3", out)), inside(tprint("%/kept.vst3", out)));
    write_entire_file(inside(tprint("%/Mine.vst3", out)), "not a folder");
    write_plugin("Mine", "0.25");
    ok, build = run_build();
    expect(!ok, "the build failed, with a file where Mine.vst3 goes", build);
    expect_said(build, "Mine.vst3 is a file");
    after := binaries(out, "Mine");
    expect(bytes_of(after[0]) == before[0], "the CLAP is the one before");
    expect(bytes_of(after[2]) == before[2], "the LV2 is the one before");
    expect(bytes_of(tprint("%/Mine.vst3", out)) == "not a folder", "the file where Mine.vst3 goes is as it was");

    file_delete(inside(tprint("%/Mine.vst3", out)));
    ok, build = run_build();
    expect(ok, "with it gone, it's built", build);
    for binaries(out, "Mine") expect(bytes_of(it) != before[it_index] && file_exists(it), tprint("% is the new one", it), build);
}

a_name_cant_reach_outside_the_output_folder :: () {
    for string.["../../esc", "../esc", ".."] {
        out := write_plugin(it);
        // What an old build would have left there, and nobody asked to have deleted.
        for folder: string.["a/b", "a/b/c", "a/b/c/out"] {
            make_directory_if_it_does_not_exist(inside(tprint("%/%/esc", root, folder)), recursive = true);
            write_entire_file(inside(tprint("%/%/esc/CLAP.format", root, folder)), "theirs");
        }
        ok, build := run_build();
        expect(!ok, tprint("\"%\" wasn't taken", it), build);
        expect_said(build, "build_plugin: ");
        for folder: string.["a", "a/b", "a/b/c", "a/b/c/out"] for ending: string.[".clap", ".vst3", ".lv2", "-licenses"]
            expect(!file_exists(tprint("%/%/esc%", root, folder, ending)), tprint("with \"%\" it didn't write %/esc%", it, folder, ending), build);
        for folder: string.["a/b", "a/b/c", "a/b/c/out"]
            expect(bytes_of(tprint("%/%/esc/CLAP.format", root, folder)) == "theirs", tprint("with \"%\" %/esc/CLAP.format is as it was", it, folder), build);
        expect(!file_exists(tprint("%/.build", out)), tprint("with \"%\" it made no work folder", it), build);
    }
}

// Two builds of one plugin at once would write the same files. The old test started four compilers at once, and at least one had to finish
// and the others say why not. Here they're compiled one after the other, as workspaces in one compiler are, so each must finish. Then one is
// built while this run holds the lock that a build takes, as another build would: it must say why not, and change nothing.
builds_of_one_plugin_finish_or_say_why_not :: () {
    out := write_plugin("Mine");
    // And each holds the lock while it works: the plugin's own compile, which is part of the build, tries to take it, and writes down whether it
    // could. It must not have.
    source := inside(tprint("%/a/b/c/mine.jai", root));
    held_note := inside(tprint("%/held.txt", root));
    write_entire_file(source, tprint(#string JAI
%1
#load "%2/libs/audio-plugin/build/bundle.jai";
#run {
    File :: #import "File";
    lock_file, busy := lock("%3/.build/Mine/lock");
    unlock(lock_file);
    File.write_entire_file("%4", ifx busy then "held" else "free");
}
JAI, bytes_of(source), repository, out, held_note));
    finished := 0;
    for 1..4 {
        write_entire_file(held_note, "");
        ok, build := run_build();
        expect(ok, tprint("build % of 4 finished, as nothing else held the lock", it), build);
        expect(bytes_of(held_note) == "held", tprint("build % held the lock while it compiled the plugin: %", it, bytes_of(held_note)), build);
        if ok finished += 1;
    }
    expect(finished > 0, "one of them finished");
    first: string;
    for binaries(out, "Mine") {
        bytes := bytes_of(it);
        expect(bytes.count > 0, tprint("% is there", it));
        #if OS != .MACOS { if it_index == 0 first = bytes; else expect(bytes == first, tprint("% is the same build's as the CLAP", it)); }
    }
    before: [3] string;
    for binaries(out, "Mine") before[it_index] = bytes_of(it);
    held, busy := lock(inside(tprint("%/.build/Mine/lock", out)));
    expect(!busy && held.handle >= 0, "this run holds the build's lock");
    write_plugin("Mine", "0.25");
    ok, build := run_build();
    unlock(held);
    expect(!ok, "a build while another holds the lock fails", build);
    expect_said(build, "another build of Mine is at work");
    for binaries(out, "Mine") expect(bytes_of(it) == before[it_index], tprint("% is the one before", it), build);
    ok, build = run_build();
    expect(ok, "once it's free, it's built", build);
}

// The Audio Unit's compile-time files go beside the library, and nowhere when there's none: not to the root folder, as a name with
// an empty folder before it would. A type check for macOS, on every system.
an_audio_unit_that_isnt_built_writes_nothing :: () {
    write_entire_file(inside(tprint("%/check.jai", root)), #string JAI
AU :: #import "audio-plugin/au";
#assert #run AU.compile_folder() == "";
#assert #run AU.view_factory_object(.{id = "org.example.x", name = "x", vendor = "x"}, "a", "b") == "";
main :: () {}
JAI);
    ok, build := compile(tprint("%/check.jai", root), root, target = .MACOS, type_check_only = true, also_bindings = true);
    expect(ok, "it type-checks for macOS", build);
}

#if OS != .WINDOWS {
    build_libc :: #system_library "libc";
    symlink  :: (target: *u8, path: *u8) -> s32 #foreign build_libc;
    hardlink :: (target: *u8, path: *u8) -> s32 #foreign build_libc "link";

    nothing_is_written_through_the_work_folder :: () {
        theirs := tprint("%/theirs", root);
        make_directory_if_it_does_not_exist(inside(tprint("%/Mine", theirs)), recursive = true);
        NAMES :: string.["moduleinfo.json", "CLAP.format", "VST3.format", "manifest.ttl", "Mine.ttl"];
        for NAMES { write_entire_file(inside(tprint("%/%", theirs, it)), "theirs"); write_entire_file(inside(tprint("%/Mine/%", theirs, it)), "theirs"); }
        unharmed :: (theirs: string, build: int, loc := #caller_location) {
            for NAMES {
                expect(bytes_of(tprint("%/%", theirs, it)) == "theirs", tprint("theirs/% is as it was", it), build, loc = loc);
                expect(bytes_of(tprint("%/Mine/%", theirs, it)) == "theirs", tprint("theirs/Mine/% is as it was", it), build, loc = loc);
            }
        }
        out := write_plugin("Mine");
        make_directory_if_it_does_not_exist(inside(out));

        made := symlink(temp_c_string(theirs), temp_c_string(inside(tprint("%/.build", out)))) == 0;
        expect(made, "made .build a link");
        if !made return;
        ok, build := run_build();
        expect(!ok, "with .build a link, it fails", build);
        expect_said(build, "is a link");
        unharmed(theirs, build);
        file_delete(inside(tprint("%/.build", out)));

        make_directory_if_it_does_not_exist(inside(tprint("%/.build", out)));
        made = symlink(temp_c_string(theirs), temp_c_string(inside(tprint("%/.build/Mine", out)))) == 0;
        expect(made, "made .build/Mine a link");
        if !made return;
        ok, build = run_build();
        expect(!ok, "with .build/Mine a link, it fails", build);
        expect_said(build, "is a link");
        unharmed(theirs, build);
        file_delete(inside(tprint("%/.build/Mine", out)));

        // Files there that have another name elsewhere, by a symbolic link and by a hard one.
        make_directory_if_it_does_not_exist(inside(tprint("%/.build/Mine", out)));
        for NAMES {
            path := temp_c_string(inside(tprint("%/.build/Mine/%", out, it)));
            target := temp_c_string(tprint("%/%", theirs, it));
            made = (ifx it_index & 1 then symlink(target, path) else hardlink(target, path)) == 0;
            expect(made, tprint("made .build/Mine/% a link", it));
            if !made return;
        }
        ok, build = run_build();
        expect(ok, "with links to files in the work folder, it's built", build);
        unharmed(theirs, build);
        for binaries(out, "Mine") expect(file_exists(it), tprint("% is there", it), build);
    }
} else {
    nothing_is_written_through_the_work_folder :: () {}
}

#if OS == .MACOS {
    // A signature seals a bundle's files. Building again writes new ones, beside what someone else put in, and signs again. Right in
    // Contents, codesign takes a file for a program and refuses the bundle, so there the build refuses first, with nothing written.
    a_signed_bundle_can_be_built_again :: () {
        out := write_plugin("Mine");
        ok, build := run_build();
        expect(ok, "it's built", build);
        bundles := string.["Mine.clap", "Mine.vst3", "Mine.component"];
        for bundles is_signed(tprint("%/%", out, it));
        for bundles {
            make_directory_if_it_does_not_exist(inside(tprint("%/%/Contents/Resources", out, it)));
            write_entire_file(inside(tprint("%/%/Contents/Resources/notes.txt", out, it)), "left here");
            make_directory_if_it_does_not_exist(inside(tprint("%/%/Contents/x86_64-linux", out, it)));
            write_entire_file(inside(tprint("%/%/Contents/x86_64-linux/Mine.so", out, it)), "another system's");
            // A program with a signature of its own, which the LV2's library has.
            expect(copy_file(tprint("%/Mine.lv2/Mine.dylib", out), inside(tprint("%/%/Contents/MacOS/helper.dylib", out, it))), tprint("a helper is in %", it));
        }
        write_plugin("Mine", "0.25");
        ok, build = run_build();
        expect(ok, "it's built again", build);
        for bundles {
            is_signed(tprint("%/%", out, it));
            expect(bytes_of(tprint("%/%/Contents/Resources/notes.txt", out, it)) == "left here", tprint("%/Contents/Resources/notes.txt is as it was", it));
            expect(bytes_of(tprint("%/%/Contents/x86_64-linux/Mine.so", out, it)) == "another system's", tprint("%/Contents/x86_64-linux/Mine.so is as it was", it));
        }
        // The view factory's class: the .component's copy has a name of its own, once, also the second time.
        name := bytes_of(tprint("%/.build/Mine/AUViewClass.txt", out));
        named := begins_with(name, "JaiAUViewFactory_");
        expect(named, tprint("AUViewClass.txt names a JaiAUViewFactory_: %", name));
        if !named return;
        in_library := join(name, "\0",, temp);
        in_component := replace(in_library, "JaiAUViewFactory_", "JaiAUViewFactoryC",, temp);
        expect(count_of(bytes_of(tprint("%/Mine.component/Contents/MacOS/Mine", out)), in_component) == 1, "the component's class is in it once");
        expect(count_of(bytes_of(tprint("%/Mine.component/Contents/MacOS/Mine", out)), in_library) == 0, "the library's class isn't in the component");
        expect(count_of(bytes_of(tprint("%/Mine.clap/Contents/MacOS/Mine", out)), in_library) == 1, "the library's class is in the CLAP once");

        // Where codesign wants a program, in the bundle that's signed last. libs/audio-plugin/tests/bundle.jai has the other places, and asks codesign.
        before: [3] string;
        for bundles before[it_index] = bytes_of(tprint("%/%/Contents/MacOS/Mine", out, it));
        notes := tprint("%/Mine.component/Contents/notes.txt", out);
        write_entire_file(inside(notes), "in the way");
        write_plugin("Mine", "0.75");
        ok, build = run_build();
        expect(!ok, "the build didn't take a file in Contents", build);
        expect_said(build, "Mine.component/Contents/notes.txt would keep codesign from signing");
        for bundles expect(bytes_of(tprint("%/%/Contents/MacOS/Mine", out, it)) == before[it_index], tprint("% is as it was", it), build);
        expect(bytes_of(notes) == "in the way", "notes.txt is as it was");
        file_delete(inside(notes));
        for bundles is_signed(tprint("%/%", out, it));
    }

    is_signed :: (path: string, loc := #caller_location) {
        result, out, err := run_command("codesign", "--verify", "--strict", "--verbose=2", path, capture_and_return_output = true,, temp);
        expect(result.exit_code == 0, tprint("codesign verifies %: %%", path, out, err), loc = loc);
    }

    count_of :: (text: string, part: string) -> int {
        n := 0;
        for 0..text.count - part.count if text[it] == part[0] && slice(text, it, part.count) == part n += 1;
        return n;
    }
} else {
    a_signed_bundle_can_be_built_again :: () {}
}

// ---- Nothing here starts a compiler. ----
//
// Two checks of it. Every file in tests/build_plugin is read first: none may name a compiler's program or ask for the path of the one that's
// running, and a process is started only in the two places that start what isn't one (the program that opens a VST3, and codesign). The
// code of libs/audio-plugin/build, which the builds run, may name none either (its comments tell authors how to run a script) (tests/build/no_compiler.py reads all of libs/). And
// on Linux and macOS the builds run with stand-ins first on PATH for every name of a compiler, which leave a note and fail: anything that
// starts one by name, also from inside a build, leaves that note, and the run fails. The names are written apart here, so that this file
// doesn't hold them itself.

NAMED :: string.["ja|ic", "ja|cket", "jai|-linux", "jai|-macos", "jai|.exe", "get_path_of_|running_executable", "/proc/self|/exe", "-in|terp"];
STARTS :: string.["run_|command(", "create_|process(", "posix_|spawn", "exec|v", "exec|l", "Create|ProcessW", "Shell|Execute"];
STARTS_ALLOWED :: string.["run_|command(opener, ", "run_|command(\"codesign\", "];
STAND_INS :: string.["ja|ic", "ja|cket", "j|ai", "jai|-linux", "jai|-macos"];

whole :: (word: string) -> string { return replace(word, "|", ""); }

// Reads the files. A line for each thing found, in the results.
nothing_here_names_a_compiler :: () {
    Found :: struct { files: int; starts_too: bool; problems: [..] string; }
    found: Found;
    visit :: (info: *File_Visit_Info, found: *Found) {
        text, ok := read_entire_file(info.full_name, log_errors = false);
        if !ok { array_add(*found.problems, tprint("can't read %", info.full_name)); return; }
        found.files += 1;
        for line, number: split(text, "\n") {
            // The module's comments tell authors how to run a build script.
            if !found.starts_too && begins_with(trim(line), "//") continue;
            for NAMED if contains(line, whole(it)) array_add(*found.problems, tprint("%:% names %: %", info.short_name, number + 1, whole(it), trim(line)));
            if found.starts_too for STARTS if contains(line, whole(it)) {
                allowed := false;
                for allow: STARTS_ALLOWED if contains(line, whole(allow)) allowed = true;
                if !allowed array_add(*found.problems, tprint("%:% starts a process: %", info.short_name, number + 1, trim(line)));
            }
        }
    }
    found.starts_too = true;
    visit_files(tprint("%/tests/build_plugin", repository), true, *found, visit);
    expect(found.files >= 3, tprint("read the % files in tests/build_plugin", found.files));
    // The module that the builds run: it starts codesign and its LV2 helper, but never a compiler, by name or by path.
    found.starts_too = false;
    visit_files(tprint("%/libs/audio-plugin/build", repository), true, *found, visit);
    for found.problems expect(false, it);
    expect(found.problems.count == 0, "nothing in tests/build_plugin names a compiler or starts a process but where it may, and libs/audio-plugin/build's code names none");
}

#if OS != .WINDOWS {
    stand_in_libc :: #system_library "libc";
    chmod  :: (path: *u8, mode: u32) -> s32 #foreign stand_in_libc;
    setenv :: (name: *u8, value: *u8, overwrite: s32) -> s32 #foreign stand_in_libc;
    getenv :: (name: *u8) -> *u8 #foreign stand_in_libc;
}

started_note :: () -> string { return tprint("%/a-compiler-was-started", work); }

// From here on, a compiler started by name is a stand-in. Windows finds programs by their name and .exe, which a script can't have.
put_stand_ins :: () {
    #if OS != .WINDOWS {
        folder := tprint("%/stand-ins", work);
        make_directory_if_it_does_not_exist(folder, recursive = true);
        for STAND_INS {
            path := tprint("%/%", folder, whole(it));
            write_entire_file(path, tprint("#!/bin/sh\necho \"%1 $*\" >> '%2'\nexit 99\n", whole(it), started_note()));
            chmod(temp_c_string(path), 0x1ed);     // 0755
        }
        setenv("PATH", temp_c_string(tprint("%:%", folder, to_string(getenv("PATH")))), 1);
    }
}

no_compiler_was_started :: () {
    #if OS != .WINDOWS {
        notes, there := read_entire_file(started_note(), log_errors = false);
        expect(!there, tprint("no compiler was started: %", notes));
    }
}

// ---- The run. ----

#run,stallable {
    set_build_options_dc(.{do_output = false});
    repository = copy_string(get_absolute_path(tprint("%../..", #filepath)));
    for 0..repository.count-1 if repository[it] == #char "\\" repository[it] = #char "/";
    while ends_with(repository, "/") repository.count -= 1;
    work = copy_string(tprint("%/.build/build_plugin", repository));
    // One folder, which a run makes and nobody but you deletes. So whatever is in it is this run's, and the second step can't read an older run's results.
    if file_exists(work) {
        #if OS == .WINDOWS CLEAR :: "Remove-Item -Recurse -Force .build\\build_plugin";
        else               CLEAR :: "rm -rf .build/build_plugin";
        compiler_report(tprint("%/.build/build_plugin is there from an earlier run. Delete it first, from the repository's root: %", repository, CLEAR));
        return;
    }
    make_directory_if_it_does_not_exist(work, recursive = true);

    chosen: [..] string;
    words := get_build_options().compile_time_command_line;
    for word: words {
        known := false;
        for NAMES if it == word known = true;
        if known array_add(*chosen, copy_string(word));
        else { failures += 1; note(tprint("FAIL there's no check named \"%\"", word)); }
    }
    if !words.count for NAMES if for_this_system(it) array_add(*chosen, it);

    current = "no_compiler";
    nothing_here_names_a_compiler();
    put_stand_ins();

    reader := compile_program("said");
    if !reader { print("said.jai didn't compile, so nothing can read this run's output\n"); failures += 1; note("FAIL said.jai didn't compile"); }

    for name: NAMES {
        if !array_find(chosen, name) continue;
        if !for_this_system(name) { note(tprint("SKIP %: not on this system", name)); continue; }
        current = name;
        root = copy_string(tprint("%/%", work, name));
        make_directory_if_it_does_not_exist(root, recursive = true);
        note(tprint("CHECK %", name));
        run_check(name);
    }
    current = "no_compiler";
    no_compiler_was_started();
    current = "";
    note(tprint("BUILDS %", builds));
    note("DONE");
    if !write_entire_file(tprint("%/results.txt", work), builder_to_string(*results)) { print("can't write %/results.txt\n", work); exit(1); }
    print("\nbuild_plugin: % checks passed and % failed here, in % builds. What each build had to say is checked by the second step:\n    % <this output> %/results.txt\n",
        passes, failures, builds, ifx reader then reader else "(said.jai didn't compile)", work);
    if failures compiler_report(tprint("build_plugin: % checks failed", failures));
}
