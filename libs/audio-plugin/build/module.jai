// Building a plugin: compiles an author's source file as a shared library and packages it for each format, from a
// Jai build script. A plugin's build.jai is a few lines:
//
// ```jai,ignore
// #import "audio-plugin/build";
// #run build_plugin(.{source = "gain.jai", name = "Gain"});
// ```
//
// run with `jaic build.jai -import_dir path/to/jai-libs/libs`. It packages the library for each format the source
// exports: for CLAP, `<name>.clap`; for VST2, `<name>.vst` on macOS, `<name>.so` on Linux and `<name>.dll` on
// Windows. On macOS each is a bundle folder with an Info.plist; elsewhere it's the shared library itself, renamed.
// On macOS, an AU export also gives `<name>.component`, with the AudioComponents entry in its Info.plist, and
// every bundle is signed ad hoc (`codesign --sign -`), which arm64 Macs need before loading code.
// For VST3, `<name>.vst3`: a bundle folder on every platform, with Contents/Resources/moduleinfo.json.
// For STANDALONE, `<name>` (`<name>.exe` on Windows): the plugin as a program of its own, on the audio devices, from
// a second compile of the source as an executable (see audio-plugin/standalone). It needs bindings/miniaudio.

#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "String";
#import "Process";

Plugin_Build :: struct {
    source: string;                     // the file that calls export_plugin, relative to the build script
    name: string;                       // the file name of what's written, without an extension: "Gain"
    output_dir := "";                   // relative to the build script; default its folder
    bundle_id := "";                    // macOS CFBundleIdentifier; default "org.jai-libs." + name
    version := "1.0.0";                 // macOS CFBundleVersion
    optimized := true;                  // an optimized build; false for one easier to debug
    import_dirs: [] string;             // more folders to import modules from, relative to the build script
    link_args: [] string;               // more linker arguments, as -link_arg takes them ("--gc-sections" is translated for each linker)
}

// Builds `b`, whose paths are relative to the folder of the build script calling this. Returns false, having
// printed why, if anything failed. Call it from `#run` in a build script.
build_plugin :: (b: Plugin_Build, loc := #caller_location) -> ok: bool {
    here := path_strip_filename(loc.fully_pathed_filename);
    libs := tprint("%../..", #filepath);        // this module is libs/audio-plugin/build/
    bindings := tprint("%../../../bindings", #filepath);
    output_dir := ifx b.output_dir then join_path(here, b.output_dir) else here;
    intermediate := join_path(output_dir, tprint(".build/%", b.name));
    make_directory_if_it_does_not_exist(intermediate, recursive = true);

    set_build_options_dc(.{do_output = false});
    w := compiler_create_workspace(tprint("% plugin", b.name));
    o := get_build_options(w);
    o.output_type = .DYNAMIC_LIBRARY;
    o.output_path = intermediate;
    o.intermediate_path = intermediate;
    #if OS == .WINDOWS      o.output_executable_name = b.name;                 // .dll is appended
    else #if OS == .MACOS   o.output_executable_name = tprint("%.dylib", b.name);
    else                    o.output_executable_name = tprint("%.so", b.name);
    if b.optimized set_optimization(*o, .OPTIMIZED);
    imports: [..] string;
    array_add(*imports, ..o.import_path);
    array_add(*imports, libs, bindings);
    for b.import_dirs array_add(*imports, join_path(here, it));
    o.import_path = imports;
    if b.link_args {
        link: [..] string;
        array_add(*link, ..o.additional_linker_arguments);
        array_add(*link, ..b.link_args);
        o.additional_linker_arguments = link;
    }
    set_build_options(o, w);

    // Each format's export file leaves <format>.format here while compiling: see note_exported_format. The AU export
    // also writes its Info.plist entry, AudioComponents.plist.
    for string.["CLAP", "VST2", "AU", "VST3", "STANDALONE", "LV2"] {
        marker := tprint("%/%.format", intermediate, it);
        if file_exists(marker) file_delete(marker);
    }
    au_entry := tprint("%/AudioComponents.plist", intermediate);
    if file_exists(au_entry) file_delete(au_entry);
    if file_exists(tprint("%/AUViewClass.txt", intermediate)) file_delete(tprint("%/AUViewClass.txt", intermediate));
    for string.["LV2_RUNTIME.txt", "manifest.ttl", tprint("%.ttl", b.name)] if file_exists(tprint("%/%", intermediate, it)) file_delete(tprint("%/%", intermediate, it));

    compiler_begin_intercept(w);
    add_build_file(join_path(here, b.source), w);
    failed := false;
    while true {
        message := compiler_wait_for_message();
        if message.kind == .COMPLETE {
            failed = (cast(*Message_Complete) message).error_code != .NONE;
            break;
        }
    }
    compiler_end_intercept(w);
    if failed { print("build_plugin: % didn't compile\n", b.source); return false; }

    #if OS == .WINDOWS      library := tprint("%/%.dll", intermediate, b.name);
    else #if OS == .MACOS   library := tprint("%/%.dylib", intermediate, b.name);
    else                    library := tprint("%/%.so", intermediate, b.name);
    if !file_exists(library) { print("build_plugin: the compiler said it built %, but it isn't there\n", library); return false; }

    wrote := 0;
    if file_exists(tprint("%/CLAP.format", intermediate)) {
        if !package(library, join_path(output_dir, tprint("%.clap", b.name)), b) return false;
        wrote += 1;
    }
    if file_exists(tprint("%/VST2.format", intermediate)) {
        #if OS == .WINDOWS    vst2 := tprint("%.dll", b.name);
        else #if OS == .MACOS vst2 := tprint("%.vst", b.name);
        else                  vst2 := tprint("%.so", b.name);
        if !package(library, join_path(output_dir, vst2), b) return false;
        wrote += 1;
    }
    if file_exists(tprint("%/VST3.format", intermediate)) {
        // The VST3 export also wrote moduleinfo.json here, from the same procedures as its factory.
        vst3 := join_path(output_dir, tprint("%.vst3", b.name));
        bundle_id := ifx b.bundle_id then b.bundle_id else tprint("org.jai-libs.%", b.name);
        if !write_vst3_bundle(vst3, library, tprint("%/moduleinfo.json", intermediate), b.name, bundle_id, b.version) return false;
        print("build_plugin: wrote %\n", vst3);
        wrote += 1;
    }
    if file_exists(tprint("%/LV2.format", intermediate)) {
        lv2 := join_path(output_dir, tprint("%.lv2", b.name));
        if !write_lv2_bundle(lv2, library, intermediate, b) return false;
        print("build_plugin: wrote %\n", lv2);
        wrote += 1;
    }
    #if OS == .MACOS if file_exists(tprint("%/AU.format", intermediate)) {
        entry, has_entry := read_entire_file(au_entry, log_errors = false);
        if !has_entry { print("build_plugin: % exports AU, but wrote no %\n", b.source, au_entry); return false; }
        extra := tprint("\t<key>AudioComponents</key>\n\t<array>\n%\t</array>\n", entry);
        // The editor's view factory class is in every copy of the library, under one name, and a process that loads the
        // CLAP or VST3 copy too would have two classes of that name, and NSBundle might find the wrong one. The
        // .component's copy gets a name of its own, which its CocoaUI property gives: see audio-plugin/au/view.jai.
        view_class, has_class := read_entire_file(tprint("%/AUViewClass.txt", intermediate), log_errors = false);
        if !has_class { print("build_plugin: % exports AU, but wrote no AUViewClass.txt\n", b.source); return false; }
        component_class := copy_string(view_class,, temp);
        component_class[16] = #char "C";     // "JaiAUViewFactory_..." to "JaiAUViewFactoryC..."
        if !package(library, join_path(output_dir, tprint("%.component", b.name)), b, extra, ".component", view_class, component_class) return false;
        wrote += 1;
    }
    if file_exists(tprint("%/STANDALONE.format", intermediate)) {
        if !build_standalone(b, here, output_dir, intermediate, imports) return false;
        wrote += 1;
    }
    if !wrote { print("build_plugin: % exports no format; does it call export_plugin?\n", b.source); return false; }
    // Every editor draws its text in Noto Sans, built into the plugin from libs/font, whose license (SIL OFL 1.1)
    // must go with it: copied into <name>-licenses/ beside the plugin.
    licenses := join_path(output_dir, tprint("%-licenses", b.name));
    make_directory_if_it_does_not_exist(licenses);
    if !copy_file(tprint("%/font/data/OFL.txt", libs), tprint("%/NotoSans-OFL.txt", licenses)) {
        print("build_plugin: couldn't copy libs/font/data/OFL.txt into %\n", licenses);
        return false;
    }
    print("build_plugin: wrote %/NotoSans-OFL.txt\n", licenses);
    return true;
}

#scope_file

// Compiles the source again, as an executable whose `main` is audio-plugin/standalone's: `<name>` in `output_dir`.
build_standalone :: (b: Plugin_Build, here: string, output_dir: string, intermediate: string, imports: [] string) -> bool {
    w := compiler_create_workspace(tprint("% standalone", b.name));
    o := get_build_options(w);
    o.output_type = .EXECUTABLE;
    o.output_path = output_dir;
    o.intermediate_path = tprint("%/standalone", intermediate);
    make_directory_if_it_does_not_exist(o.intermediate_path, recursive = true);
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
    compiler_begin_intercept(w);
    add_build_file(join_path(here, b.source), w);
    failed := false;
    while true {
        message := compiler_wait_for_message();
        if message.kind == .COMPLETE {
            failed = (cast(*Message_Complete) message).error_code != .NONE;
            break;
        }
    }
    compiler_end_intercept(w);
    if failed { print("build_plugin: % didn't compile as a standalone program\n", b.source); return false; }
    #if OS == .WINDOWS exe := join_path(output_dir, tprint("%.exe", b.name));
    else               exe := join_path(output_dir, b.name);
    if !file_exists(exe) { print("build_plugin: the compiler said it built %, but it isn't there\n", exe); return false; }
    print("build_plugin: wrote %\n", exe);
    return true;
}

// Writes the library as `path`: a bundle on macOS, a renamed copy elsewhere.
package :: (library: string, path: string, b: Plugin_Build, extra := "", id_suffix := "", rename_from := "", rename_to := "") -> bool {
    #if OS == .MACOS {
        bundle_id := ifx b.bundle_id then b.bundle_id else tprint("org.jai-libs.%", b.name);
        if !write_bundle(path, library, b.name, tprint("%1%2", bundle_id, id_suffix), b.version, extra) return false;
        if rename_from && !rename_in_binary(tprint("%/Contents/MacOS/%", path, b.name), rename_from, rename_to) return false;
        if !sign(path) return false;
    } else {
        if file_exists(path) file_delete(path);
        if !copy_file(library, path) { print("build_plugin: couldn't copy % to %\n", library, path); return false; }
    }
    print("build_plugin: wrote %\n", path);
    return true;
}

// Replaces the one NUL-terminated string `from` in the file at `path` with `to`, of the same length.
rename_in_binary :: (path: string, from: string, to: string) -> bool {
    assert(from.count == to.count);
    bytes, ok := read_entire_file(path);
    if !ok { print("build_plugin: can't read %\n", path); return false; }
    defer free(bytes);
    found := -1;
    for i: 1..bytes.count - from.count - 1 {
        if bytes[i - 1] != 0 || bytes[i + from.count] != 0 continue;
        if slice(bytes, i, from.count) != from continue;
        if found >= 0 { print("build_plugin: % is in % twice\n", from, path); return false; }
        found = i;
    }
    if found < 0 { print("build_plugin: no % in %\n", from, path); return false; }
    memcpy(bytes.data + found, to.data, to.count);
    return write_entire_file(path, bytes);
}

join_path :: (a: string, b: string) -> string {
    if !a return b;
    if ends_with(a, "/") || ends_with(a, "\\") return tprint("%1%2", a, b);
    return tprint("%1/%2", a, b);
}

// A .vst3 bundle, on every platform: name.vst3/Contents/<x86_64-linux, aarch64-linux, x86_64-win>/name.<so, vst3>,
// or on macOS Contents/MacOS/name with Info.plist and PkgInfo; and Contents/Resources/moduleinfo.json.
write_vst3_bundle :: (bundle: string, library: string, moduleinfo: string, name: string, bundle_id: string, version: string) -> bool {
    if file_exists(bundle) delete_directory_tree(bundle);
    #if OS == .MACOS {
        if !write_bundle(bundle, library, name, bundle_id, version, "") return false;
    } else {
        #if OS == .WINDOWS      binary := tprint("%/Contents/x86_64-win/%.vst3", bundle, name);
        else #if CPU == .ARM64  binary := tprint("%/Contents/aarch64-linux/%.so", bundle, name);
        else                    binary := tprint("%/Contents/x86_64-linux/%.so", bundle, name);
        make_directory_if_it_does_not_exist(path_strip_filename(binary), recursive = true);
        if !copy_file(library, binary) { print("build_plugin: couldn't copy % to %\n", library, binary); return false; }
    }
    resources := tprint("%/Contents/Resources", bundle);
    make_directory_if_it_does_not_exist(resources, recursive = true);
    if !copy_file(moduleinfo, tprint("%/moduleinfo.json", resources)) { print("build_plugin: couldn't copy % into %\n", moduleinfo, bundle); return false; }
    #if OS == .MACOS if !sign(bundle) return false;     // last, so the signature covers moduleinfo.json
    return true;
}

// An LV2 bundle, the same folder on every platform: name.lv2/{manifest.ttl, name.ttl, name.<so, dylib, dll>}. The
// Turtle is what the plugin's compile wrote beside the library, or, for a plugin with run-time parameters
// (LV2_RUNTIME.txt there), what the built library writes when a small program loads it: see audio-plugin/lv2.
write_lv2_bundle :: (bundle: string, library: string, intermediate: string, b: Plugin_Build) -> bool {
    binary := path_filename(library);
    runtime := tprint("%/LV2_RUNTIME.txt", intermediate);
    if file_exists(runtime) && !write_lv2_ttl_from_library(library, intermediate, binary, b.name) return false;
    if file_exists(bundle) delete_directory_tree(bundle);
    make_directory_if_it_does_not_exist(bundle, recursive = true);
    if !copy_file(library, tprint("%/%", bundle, binary)) { print("build_plugin: couldn't copy % into %\n", library, bundle); return false; }
    for string.["manifest.ttl", tprint("%.ttl", b.name)] {
        if !copy_file(tprint("%/%", intermediate, it), tprint("%/%", bundle, it)) { print("build_plugin: the LV2 export wrote no %\n", it); return false; }
    }
    // The editor's font license goes inside the bundle too, since hosts and users copy an .lv2 folder as a whole.
    if !copy_file(tprint("%../../font/data/OFL.txt", #filepath), tprint("%/NotoSans-OFL.txt", bundle)) { print("build_plugin: couldn't copy the font's OFL.txt into %\n", bundle); return false; }
    #if OS == .MACOS {
        result, out, err := run_command("codesign", "--force", "--sign", "-", tprint("%/%", bundle, binary), capture_and_return_output = true);
        if result.type != .EXITED || result.exit_code != 0 { print("build_plugin: codesign failed:\n%\n%\n", out, err); return false; }
    }
    return true;
}

// Builds and runs a program that loads the plugin library and calls its audio_plugin_lv2_ttl, which writes the Turtle
// with the parameters only the running library knows.
write_lv2_ttl_from_library :: (library: string, intermediate: string, binary: string, name: string) -> bool {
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
JAI, replace(tprint("%../", #filepath), "\\", "/"), replace(library, "\\", "/"), replace(intermediate, "\\", "/"), binary, name);
    if !write_entire_file(source, program) return false;
    #if OS == .WINDOWS exe := tprint("%/lv2_ttl.exe", intermediate); else exe := tprint("%/lv2_ttl", intermediate);
    result, out, err := run_command("jaic", source, "-exe", exe, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 { print("build_plugin: building % failed:\n%\n%\n", source, out, err); return false; }
    result, out, err = run_command(exe, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 { print("build_plugin: % failed:\n%\n%\n", exe, out, err); return false; }
    return true;
}

// A macOS bundle: name.clap, name.vst or name.component, /Contents/{Info.plist, PkgInfo, MacOS/name}. `extra` goes
// into Info.plist's dictionary.
write_bundle :: (bundle: string, library: string, name: string, bundle_id: string, version: string, extra: string) -> bool {
    if file_exists(bundle) delete_directory_tree(bundle);
    macos := tprint("%/Contents/MacOS", bundle);
    make_directory_if_it_does_not_exist(macos, recursive = true);
    if !copy_file(library, tprint("%/%", macos, name)) { print("build_plugin: couldn't copy % into %\n", library, bundle); return false; }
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
    if !write_entire_file(tprint("%/Contents/Info.plist", bundle), plist) return false;
    if !write_entire_file(tprint("%/Contents/PkgInfo", bundle), "BNDL????") return false;
    return true;
}

// An ad-hoc signature over the whole bundle, which arm64 Macs require before loading code, and which seals Info.plist.
sign :: (bundle: string) -> bool {
    result, out, err := run_command("codesign", "--force", "--sign", "-", bundle, capture_and_return_output = true);
    if result.type == .EXITED && result.exit_code == 0 return true;
    print("build_plugin: codesign --sign - % failed (it comes with Xcode's command line tools):\n%\n%\n", bundle, out, err);
    return false;
}

xml_escape :: (s: string) -> string {
    r := replace(s, "&", "&amp;");
    r = replace(r, "<", "&lt;");
    r = replace(r, ">", "&gt;");
    return r;
}
