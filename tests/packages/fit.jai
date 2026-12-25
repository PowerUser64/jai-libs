// Do packages fit together? Type-checks one package against those beside it, for one target, with code that nothing uses too. .github/index/packages_fit.sh runs this
// for each package and target, and puts the results together:
//     jaic tests/packages/fit.jai - <folder of modules> <library> <target> <folder for what programs write>
// Give absolute paths: compile-time code starts in this file's folder. The last line says what came of it: "RESULT fits ..." or "RESULT doesn't fit ...". Without one,
// it didn't get to the end, and that's no result.
//
// It's for a library that's published when something it needs was changed and wasn't published. audio-plugin 0.1.0-3 used a constant that the published audio-unit
// 0.1.0 didn't have, so no plugin with an Audio Unit compiled on macOS. In the repository the two are side by side and everything was right, and the packages had only been
// tried on other systems. This needs no Mac. It finds missing names and wrong types. It doesn't link, and doesn't see what compiles and behaves differently.
//
// The linux-x64 packages do for every target: the compiled files differ, and those are only looked for. So this runs on linux-x64.
//
// Each program is compiled in a workspace here, so this starts no compiler. Jacket 0.45.0 gives no memory back between workspaces, which is why it's one package and
// target at a time: all of them in one run took over 32 GB.
//
// audio-plugin's example plugins are checked too, when all that they need is there. For macOS they take help: export_plugin chooses a plugin's formats in a #run,
// which sees the machine that compiles, so from Linux it leaves out the Audio Unit. This adds the file that it loads on a Mac.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Sort";
#import "String";

Target :: struct {
    name: string;
    os: Operating_System_Tag;
    cpu: CPU_Tag;
}

TARGETS :: Target.[
    .{ "linux-x64", .LINUX, .X64 }, .{ "linux-arm64", .LINUX, .ARM64 }, .{ "macos-arm64", .MACOS, .ARM64 }, .{ "macos-x64", .MACOS, .X64 }, .{ "windows-x64", .WINDOWS, .X64 },
];

MACOS_ONLY :: string.["audio-plugin/au"]; // doesn't compile for another system

#run,stallable {
    set_build_options_dc(.{ do_output = false });
    args := get_build_options().compile_time_command_line;
    if args.count != 4 {
        stop("usage: jaic fit.jai - <modules> <library> <target> <folder to write to>");
        return;
    }
    if !(OS == .LINUX && CPU == .X64) {
        stop("this runs on linux-x64, whose packages it checks");
        return;
    }
    for TARGETS if it.name == args[2] {
        check_package(args[0], args[1], it, args[3]);
        return;
    }
    stop(tprint("no target named %", args[2]));
}

stop :: (what: string) {
    compiler_report(tprint("fit.jai: %", what));
}

check_package :: (modules: string, name: string, target: Target, scratch: string) {
    if !file_exists(tprint("%/%/module.jai", modules, name)) {
        stop(tprint("no %/module.jai in %", name, modules));
        return;
    }
    fits := true;
    count := 0;
    // Each module by itself, as an error in one can hide those in the next.
    for module: modules_of(modules, name) {
        if target.os != .MACOS && array_find(MACOS_ONLY, module) continue;
        program := tprint("#import \"Basic\";\nModule :: #import \"%\";\nmain :: () {}\n", module);
        if !compiles(tprint("% for %", module, target.name), target, modules, scratch, text = program) fits = false;
        count += 1;
    }
    if name == "audio-plugin" {
        plugins := example_plugins(modules, name);
        if !plugins.count {
            stop(tprint("% has no example plugin that can be checked", name));
            return;
        }
        for plugin: plugins {
            files: [..] string;
            array_add(*files, plugin);
            if target.os == .MACOS array_add(*files, tprint("%/audio-plugin/au/export_au.jai", modules));
            if !compiles(tprint("% for %", path_filename(plugin), target.name), target, modules, scratch, files = files) fits = false;
            count += 1;
        }
    }
    if !count {
        stop(tprint("% has nothing to check for %", name, target.name));
        return;
    }
    print("RESULT % % % % programs\n", ifx fits then "fits" else "doesn't fit", name, target.name, count);
}

// "name" and each folder in it that can be imported: "name/c", "name/gui". Examples aren't for importing.
modules_of :: (modules: string, name: string) -> [] string {
    found: [..] string;
    top := tprint("%/%", modules, name);
    for file_list(top, recursive = true, follow_directory_symlinks = false) {
        if path_filename(it) != "module.jai" continue;
        folder := slice(it, modules.count + 1, it.count - modules.count - 1 - "/module.jai".count);
        if !contains(folder, "/examples") array_add(*found, copy_string(folder));
    }
    return quick_sort(found, compare_strings);
}

// The plugins of the examples whose needs are all here.
example_plugins :: (modules: string, name: string) -> [] string {
    found: [..] string;
    for file_list(tprint("%/%/examples", modules, name), recursive = true, follow_directory_symlinks = false) {
        if path_filename(it) != "build.jai" continue;
        folder := path_strip_filename(it);
        manifest := read_entire_file(tprint("%jai-libs.toml", folder));
        needs_more := "";
        for line: split(manifest, "\n") if begins_with(line, "needs") for part, i: split(line, "\"") {
            if i % 2 == 1 && !file_exists(tprint("%/%", modules, part)) needs_more = part;
        }
        if needs_more {
            print("note  %: not checked, as % isn't here\n", folder, needs_more);
            continue;
        }
        _, after := split_after(read_entire_file(it), "source = \"");
        source, _ := split_after(after, "\"");
        if !source {
            stop(tprint("%: no source = \"...\" in it", it));
            continue;
        } // an error, so the run fails
        array_add(*found, sprint("%1%2", folder, source));
    }
    return quick_sort(found, compare_strings);
}

// What's before and after the first `by`. Both are empty if it isn't there.
split_after :: (text: string, by: string) -> string, string {
    at := find_index_from_left(text, by);
    if at < 0 return "", "";
    return slice(text, 0, at), slice(text, at + by.count, text.count - at - by.count);
}

compiles :: (label: string, target: Target, modules: string, scratch: string, text := "", files: [] string = .[]) -> bool {
    w := compiler_create_workspace(label);
    options := get_build_options(w);
    options.os_target = target.os;
    options.cpu_target = target.cpu;
    options.dead_code_elimination = .NONE; // all that's in the modules, used or not
    options.output_type = ifx files.count then .DYNAMIC_LIBRARY else .NO_OUTPUT; // a plugin asks what it's compiled as
    options.output_path = scratch; // a plugin writes its description there at compile time
    options.intermediate_path = scratch;
    options.output_executable_name = "plugin";
    options.compile_time_command_line = .[];
    paths: [..] string;
    array_add(*paths, modules);
    array_add(*paths, ..options.import_path);
    options.import_path = paths;
    set_build_options(options, w);
    set_build_options_dc(.{ do_output = false }, w);

    compiler_begin_intercept(w);
    defer compiler_end_intercept(w);
    if text add_build_string(text, w);
    for files add_build_file(it, w);
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w || message.kind != .COMPLETE continue;
        ok := (cast(*Message_Complete) message).error_code == .NONE;
        if !ok print("      in %\n", label);
        return ok;
    }
    return false;
}
