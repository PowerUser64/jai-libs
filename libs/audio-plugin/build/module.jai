// Building a plugin: compiles an author's source file as a shared library and packages it for each format, from a
// Jai build script. A plugin's build.jai is a few lines:
//
// ```jai,ignore
// #import "audio-plugin/build";
// #run build_plugin(.{source = "gain.jai", name = "Gain"});
// ```
//
// run with `jaic build.jai -import_dir path/to/jai-libs/libs`. It packages the library for each format the source
// exports: for CLAP, `<name>.clap`. On macOS that's a bundle folder with an Info.plist; elsewhere it's the shared
// library itself, renamed.
// On macOS, an AU export also gives `<name>.component`, with the AudioComponents entry in its Info.plist, and
// every bundle is signed ad hoc (`codesign --sign -`), which arm64 Macs need before loading code.
// For VST3, `<name>.vst3`: a bundle folder on every platform, with Contents/Resources/moduleinfo.json.
// For STANDALONE, `<name>` (`<name>.exe` on Windows): the plugin as a program of its own, on the audio devices, from
// a second compile of the source as an executable (see audio-plugin/standalone). It needs bindings/miniaudio.
//
// Building again writes over the files it names, and deletes no folder: what else is in a bundle stays. See bundle.jai. What
// can't be built or written is a compile error, and no file of the last build has changed then, unless a disk was full, a file in
// use, or, on Windows, a folder closed to this user, or codesign refused a bundle for something that signing_problem in bundle.jai
// doesn't look for: it names what it knows of.

#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "String";
#import "Process";

#load "bundle.jai";     // putting files into a bundle
#load "symbols.jai";    // whether what was built has all that it calls

Plugin_Build :: struct {
    source: string;                     // the file that calls export_plugin, relative to the build script
    name: string;                       // the file name of what's written, without an extension: "Gain"
    output_dir := "";                   // relative to the build script; default its folder
    bundle_id := "";                    // macOS CFBundleIdentifier; default "org.jai-libs." + name
    version := "1.0.0";                 // macOS CFBundleVersion
    optimized := true;                  // an optimized build; false for one easier to debug
    import_dirs: [] string;             // more folders to import modules from, relative to the build script
    check_symbols := true;              // on Linux, refuse a plugin that calls what none of its libraries has: see symbols.jai
    link_args: [] string;               // more linker arguments, as -link_arg takes them ("--gc-sections" is translated for each linker)
}

// Builds `b`, whose paths are relative to the folder of the build script calling this. Call it from `#run` in a build script.
// Returns true if it worked. If anything fails, it reports a compile error that says why. Jacket ends the `#run` there, so nothing
// after the call happens, such as the build of a second plugin. Don't count on that or on a false: a compiler may go on after an
// error, and the build has failed either way.
build_plugin :: (b: Plugin_Build, loc := #caller_location) -> ok: bool {
    set_build_options_dc(.{do_output = false});
    problem := build(b, path_strip_filename(loc.fully_pathed_filename));
    if problem compiler_report(tprint("build_plugin: %", problem), loc);
    return !problem;
}

#scope_file

build :: (b: Plugin_Build, here: string) -> problem: string {
    problem := name_problem(b.name);
    if problem return problem;
    libs := tprint("%../..", #filepath);        // this module is libs/audio-plugin/build/
    bindings := tprint("%../../../bindings", #filepath);
    output_dir := ifx b.output_dir then join_path(here, b.output_dir) else here;
    work := tprint(".build/%", b.name);
    intermediate := join_path(output_dir, work);
    problem = make_work_folder(output_dir, work);
    if problem return problem;

    // Two builds of one plugin at once write the same files, and one takes the other's away half way.
    only, busy := lock(tprint("%/lock", intermediate));
    if busy return tprint("another build of % is at work in %. Run them one after the other, or give them different output_dirs", b.name, intermediate);
    defer unlock(only);

    // What this library writes there itself, new each time. Each format's export file leaves <format>.format while compiling: see
    // note_exported_format. The library goes too, so that an old one isn't taken for this build's.
    binary_file := library_file(b.name);
    problem = clear_work_files(output_dir, work, .["CLAP.format", "AU.format", "VST3.format", "STANDALONE.format", "LV2.format",
        "AudioComponents.plist", "AUViewClass.txt", "au_view_factory.s", "au_view_factory.o", "component", "moduleinfo.json", "LV2_RUNTIME.txt",
        "manifest.ttl", tprint("%.ttl", b.name), "lv2_ttl.jai", "lv2_ttl", "lv2_ttl.exe", "exports.map", binary_file]);
    if problem return problem;

    w := compiler_create_workspace(tprint("% plugin", b.name));
    o := get_build_options(w);
    o.output_type = .DYNAMIC_LIBRARY;
    o.output_path = intermediate;
    o.intermediate_path = intermediate;
    o.output_executable_name = library_name(b.name);
    if b.optimized set_optimization(*o, .OPTIMIZED);
    imports: [..] string;
    // This library's own first: it imports modules such as `font` and `clap`, and others of the same name aren't those. The official compiler
    // has its own modules and the command line's folders in `import_path`. On Jacket that's empty here, and those come after it in any case.
    array_add(*imports, libs);
    if file_exists(bindings) array_add(*imports, bindings);     // not there when everything is in one folder
    for b.import_dirs array_add(*imports, join_path(here, it));
    array_add(*imports, ..o.import_path);
    o.import_path = imports;
    link: [..] string;
    array_add(*link, ..o.additional_linker_arguments);
    array_add(*link, ..b.link_args);
    problem = limit_exports(intermediate, *link);
    if problem return problem;
    o.additional_linker_arguments = link;
    set_build_options(o, w);

    library := tprint("%/%", intermediate, binary_file);
    if !compile(w, join_path(here, b.source)) return tprint("% didn't compile", b.source);
    if !file_exists(library) return tprint("the compiler said it built %, but it isn't there", library);
    #if OS == .LINUX if b.check_symbols {
        problem = missing_symbols_problem(library);
        if problem return problem;
    }

    // Everything that can fail before a file is written comes first.
    files: [..] Put;
    wrote: [..] string;
    sign: [..] string;      // macOS: what codesign signs, once it's all written
    bundle_id := ifx b.bundle_id then b.bundle_id else tprint("org.jai-libs.%", b.name);
    has :: (intermediate: string, format: string) -> bool { return file_exists(tprint("%/%.format", intermediate, format)); }

    if has(intermediate, "CLAP") {
        clap := join_path(output_dir, tprint("%.clap", b.name));
        #if OS == .MACOS {
            add_mac_bundle(*files, clap, library, b.name, bundle_id, b.version);
            array_add(*sign, clap);
        } else {
            array_add(*files, .{folder = output_dir, inside = tprint("%.clap", b.name), source = library, any_folder = true});
        }
        array_add(*wrote, clap);
    }
    if has(intermediate, "VST3") {
        // Contents/<x86_64-linux, aarch64-linux, x86_64-win>/name.<so, vst3>, or on macOS Contents/MacOS/name with Info.plist and
        // PkgInfo. The VST3 export also wrote moduleinfo.json, from the same procedures as its factory.
        vst3 := join_path(output_dir, tprint("%.vst3", b.name));
        #if OS == .MACOS {
            add_mac_bundle(*files, vst3, library, b.name, bundle_id, b.version);
            array_add(*sign, vst3);
        } else {
            #if OS == .WINDOWS      binary := tprint("Contents/x86_64-win/%.vst3", b.name);
            else #if CPU == .ARM64  binary := tprint("Contents/aarch64-linux/%.so", b.name);
            else                    binary := tprint("Contents/x86_64-linux/%.so", b.name);
            array_add(*files, .{folder = vst3, inside = binary, source = library});
        }
        array_add(*files, .{folder = vst3, inside = "Contents/Resources/moduleinfo.json", source = tprint("%/moduleinfo.json", intermediate)});
        array_add(*wrote, vst3);
    }
    if has(intermediate, "LV2") {
        // The same folder on every platform: name.lv2/{manifest.ttl, name.ttl, name.<so, dylib, dll>}. The Turtle is what the plugin's compile
        // wrote beside the library, or, for a plugin with run-time parameters (LV2_RUNTIME.txt there), what the built library writes when a
        // small program loads it: see audio-plugin/lv2.
        if file_exists(tprint("%/LV2_RUNTIME.txt", intermediate)) {
            problem = write_lv2_ttl_from_library(library, output_dir, work, intermediate, binary_file, b.name);
            if problem return problem;
        }
        lv2 := join_path(output_dir, tprint("%.lv2", b.name));
        for string.[binary_file, "manifest.ttl", tprint("%.ttl", b.name)] array_add(*files, .{folder = lv2, inside = it, source = tprint("%/%", intermediate, it)});
        // The editor's font license goes inside the bundle too, since hosts and users copy an .lv2 folder as a whole.
        array_add(*files, .{folder = lv2, inside = "NotoSans-OFL.txt", source = tprint("%/font/data/OFL.txt", libs)});
        #if OS == .MACOS array_add(*sign, tprint("%/%", lv2, binary_file));
        array_add(*wrote, lv2);
    }
    #if OS == .MACOS if has(intermediate, "AU") {
        entry, has_entry := read_entire_file(tprint("%/AudioComponents.plist", intermediate), log_errors = false);
        // The editor's view factory class is in every copy of the library, under one name, and a process that loads the
        // CLAP or VST3 copy too would have two classes of that name, and NSBundle might find the wrong one. The
        // .component's copy gets a name of its own, which its CocoaUI property gives: see audio-plugin/au/view.jai.
        view_class, has_class := read_entire_file(tprint("%/AUViewClass.txt", intermediate), log_errors = false);
        if !has_entry || !has_class return tprint("% exports AU, but wrote no AudioComponents.plist or no AUViewClass.txt in %", b.source, intermediate);
        component_class := copy_string(view_class,, temp);
        component_class[16] = #char "C";     // "JaiAUViewFactory_..." to "JaiAUViewFactoryC..."
        renamed := tprint("%/component", intermediate);
        problem = write_renamed(library, renamed, view_class, component_class);
        if problem return problem;
        component := join_path(output_dir, tprint("%.component", b.name));
        extra := tprint("\t<key>AudioComponents</key>\n\t<array>\n%\t</array>\n", entry);
        add_mac_bundle(*files, component, renamed, b.name, tprint("%.component", bundle_id), b.version, extra);
        array_add(*sign, component);
        array_add(*wrote, component);
    }
    if has(intermediate, "STANDALONE") {
        exe, standalone_problem := build_standalone(b, here, output_dir, work, intermediate, imports);
        if standalone_problem return standalone_problem;
        array_add(*files, .{folder = output_dir, inside = path_filename(exe), source = exe, any_folder = true, move = true});
        array_add(*wrote, join_path(output_dir, path_filename(exe)));
    }
    if !wrote return tprint("% exports no format; does it call export_plugin?", b.source);
    // Every editor draws its text in Noto Sans, built into the plugin from libs/font, whose license (SIL OFL 1.1)
    // must go with it: copied into <name>-licenses/ beside the plugin.
    licenses := join_path(output_dir, tprint("%-licenses", b.name));
    array_add(*files, .{folder = licenses, inside = "NotoSans-OFL.txt", source = tprint("%/font/data/OFL.txt", libs)});
    array_add(*wrote, tprint("%/NotoSans-OFL.txt", licenses));

    #if OS == .MACOS for sign {
        problem = signing_problem(it, b.name, codesign_finds_signature, is_same_file);
        if problem return problem;
    }
    problem = put_files(files);
    if problem return problem;
    // Last, so that a bundle's signature covers all that's in it.
    for sign {
        problem = sign_ad_hoc(it);
        if problem return problem;
    }
    for wrote print("build_plugin: wrote %\n", it);
    return "";
}

// The library's name as the compiler is told it, and the file that then gets built. The official compiler adds the ending
// itself, on every system. Jacket adds it on Windows only.
library_name :: (name: string) -> string {
    #if #exists(BUILD_OS) {
        #if OS != .WINDOWS return library_file(name);
    }
    return name;
}

library_file :: (name: string) -> string {
    #if OS == .WINDOWS      return tprint("%.dll", name);
    else #if OS == .MACOS   return tprint("%.dylib", name);
    else                    return tprint("%.so", name);
}

// The official compiler's libraries also export its run-time support (`__jai_runtime_init` and `__jai_runtime_fini`), and what
// else isn't known. On Linux that would mean that two plugins, or a plugin and its host, could find each other's. So there the
// linker, lld, is told what to export: every format's entry points. It takes a pattern for a symbol that isn't there.
limit_exports :: (intermediate: string, link: *[..] string) -> problem: string {
    #if #exists(BUILD_OS) {
        return "";      // Jacket exports what's marked #program_export, and nothing else
    } else {
        #if OS != .LINUX return "";
        path := tprint("%/exports.map", intermediate);
        if !write_entire_file(path, LINUX_EXPORTS) return tprint("couldn't write %", path);
        array_add(link, for_the_shell(tprint("--version-script=%", path)));     // the command goes through a shell
        return "";
    }
}

LINUX_EXPORTS :: #string END
{
    global: clap_entry*; GetPluginFactory*; ModuleEntry*; ModuleExit*; lv2_descriptor*; lv2ui_descriptor*; audio_plugin_lv2_ttl*;
    local: *;
};
END

// Compiles `file` in workspace `w`, whose options are set. Whether it worked.
compile :: (w: Workspace, file: string) -> bool {
    compiler_begin_intercept(w);
    add_build_file(file, w);
    ok := false;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w || message.kind != .COMPLETE continue;
        ok = (cast(*Message_Complete) message).error_code == .NONE;
        break;
    }
    compiler_end_intercept(w);
    return ok;
}

// Compiles the source again, as an executable whose `main` is audio-plugin/standalone's: `<name>` in a folder of the work folder.
build_standalone :: (b: Plugin_Build, here: string, output_dir: string, work: string, intermediate: string, imports: [] string) -> exe: string, problem: string {
    #if OS == .WINDOWS file := tprint("%.exe", b.name); else file := b.name;
    folder := tprint("%/standalone", work);
    problem := make_work_folder(output_dir, folder);
    if !problem problem = clear_work_files(output_dir, folder, .[file]);
    if problem return "", problem;
    w := compiler_create_workspace(tprint("% standalone", b.name));
    o := get_build_options(w);
    o.output_type = .EXECUTABLE;
    o.output_path = tprint("%/standalone", intermediate);
    o.intermediate_path = o.output_path;
    o.output_executable_name = b.name;      // .exe is appended on Windows
    if b.optimized set_optimization(*o, .OPTIMIZED);
    o.import_path = imports;
    if b.link_args {
        link: [..] string;
        array_add(*link, ..o.additional_linker_arguments);
        array_add(*link, ..b.link_args);
        o.additional_linker_arguments = link;
    }
    set_build_options(o, w);
    if !compile(w, join_path(here, b.source)) return "", tprint("% didn't compile as a standalone program", b.source);
    exe := tprint("%/standalone/%", intermediate, file);
    if !file_exists(exe) return "", tprint("the compiler said it built %, but it isn't there", exe);
    return exe, "";
}

// Writes the file `source` as `path` with its one NUL-terminated string `from` replaced by `to`, of the same length.
write_renamed :: (source: string, path: string, from: string, to: string) -> problem: string {
    bytes, ok := read_entire_file(source);
    if !ok return tprint("can't read %", source);
    defer free(bytes);
    problem := rename_string(bytes, from, to);
    if problem return tprint("in %: %", source, problem);
    if !write_entire_file(path, bytes) return tprint("couldn't write %", path);
    return "";
}

join_path :: (a: string, b: string) -> string {
    if !a return b;
    if ends_with(a, "/") || ends_with(a, "\\") return tprint("%1%2", a, b);
    return tprint("%1/%2", a, b);
}

// Builds and runs a program that loads the plugin library and calls its audio_plugin_lv2_ttl, which writes the Turtle
// with the parameters only the running library knows.
write_lv2_ttl_from_library :: (library: string, output_dir: string, work: string, intermediate: string, binary: string, name: string) -> problem: string {
    // A path or a name inside the program's quotes. Windows takes / for \, and elsewhere a path's own \ is kept.
    quoted :: (text: string) -> string {
        #if OS == .WINDOWS return replace(text, "\\", "/");
        return replace(replace(text, "\\", "\\\\"), "\"", "\\\"");
    }
    source := tprint("%/lv2_ttl.jai", intermediate);
    program := tprint(#string JAI
#import "Basic";
#load "%1host/library.jai";
main :: () {
    lib, error := open_shared_library("%2");
    if error { print(error); exit(1); }
    write := cast(#type (folder: *u8, binary: *u8, name: *u8) -> bool #c_call) find_symbol(lib, "audio_plugin_lv2_ttl");
    if !write { print("the library exports no audio_plugin_lv2_ttl"); exit(1); }
    if !write("%3", "%4", "%5") { print("audio_plugin_lv2_ttl couldn't write its files"); exit(1); }
}
JAI, quoted(tprint("%../", #filepath)), quoted(library), quoted(intermediate), quoted(binary), quoted(name));
    problem := make_work_folder(output_dir, tprint("%/lv2_ttl_objects", work));
    if problem return problem;
    if !write_entire_file(source, program) return tprint("couldn't write %", source);
    #if OS == .WINDOWS exe := tprint("%/lv2_ttl.exe", intermediate); else exe := tprint("%/lv2_ttl", intermediate);
    w := compiler_create_workspace(tprint("% LV2 ports", name));
    o := get_build_options(w);
    o.output_type = .EXECUTABLE;
    o.output_path = intermediate;
    o.intermediate_path = tprint("%/lv2_ttl_objects", intermediate);
    o.output_executable_name = "lv2_ttl";   // .exe is appended on Windows
    set_build_options(o, w);
    if !compile(w, source) || !file_exists(exe) return tprint("building % failed", source);
    result, out, err := run_command(exe, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 return tprint("% failed:\n%\n%", exe, out, err);
    return "";
}

// A macOS bundle: name.clap or name.component, /Contents/{Info.plist, PkgInfo, MacOS/name}. `extra` goes
// into Info.plist's dictionary.
add_mac_bundle :: (files: *[..] Put, bundle: string, library: string, name: string, bundle_id: string, version: string, extra := "") {
    array_add(files, .{folder = bundle, inside = tprint("Contents/MacOS/%", name), source = library});
    plist := tprint(#string XML
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>%1</string>
	<key>CFBundleIdentifier</key>
	<string>%2</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>%1</string>
	<key>CFBundlePackageType</key>
	<string>BNDL</string>
	<key>CFBundleShortVersionString</key>
	<string>%3</string>
	<key>CFBundleVersion</key>
	<string>%3</string>
	<key>CFBundleSignature</key>
	<string>????</string>
%4</dict>
</plist>
XML, xml_escape(name), xml_escape(bundle_id), xml_escape(version), extra);
    array_add(files, .{folder = bundle, inside = "Contents/Info.plist", text = plist});
    array_add(files, .{folder = bundle, inside = "Contents/PkgInfo", text = "BNDL????"});
}

// An ad-hoc signature, which arm64 Macs require before loading code. A bundle's covers the whole of it, and seals Info.plist.
sign_ad_hoc :: (path: string) -> problem: string {
    result, out, err := run_command("codesign", "--force", "--sign", "-", path, capture_and_return_output = true);
    if result.type == .EXITED && result.exit_code == 0 return "";
    if result.type != .EXITED return tprint("couldn't run codesign to sign % (it comes with Xcode's command line tools)", path);
    return tprint("codesign --sign - % failed:\n%\n%", path, out, err);
}

xml_escape :: (s: string) -> string {
    r := replace(s, "&", "&amp;");
    r = replace(r, "<", "&lt;");
    r = replace(r, ">", "&gt;");
    return r;
}
