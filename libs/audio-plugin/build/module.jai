// Building a plugin: compiles an author's source file as a shared library and packages it for each format, from a
// Jai build script. A plugin's build.jai is a few lines:
//
// ```jai,ignore
// #import "audio-plugin/build";
// #run build_plugin(.{source = "gain.jai", name = "Gain"});
// ```
//
// run with `jaic build.jai -import_dir path/to/jai-libs/libs`. For CLAP it writes `<name>.clap`: a bundle folder
// with Info.plist on macOS, and on Linux and Windows the shared library itself, renamed. On macOS, when the plugin
// exports `.AU`, it also writes `<name>.component`, with the AudioComponents entry in its Info.plist, and signs both
// bundles ad hoc (`codesign --sign -`).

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
    set_build_options(o, w);

    // Written by the AU export at compile time; left over from an earlier build, it would make a stale .component.
    au_entry := tprint("%/AudioComponents.plist", intermediate);
    if file_exists(au_entry) file_delete(au_entry);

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

    clap := join_path(output_dir, tprint("%.clap", b.name));
    #if OS == .MACOS {
        bundle_id := ifx b.bundle_id then b.bundle_id else tprint("org.jai-libs.%", b.name);
        if !write_bundle(clap, library, b.name, bundle_id, b.version, "") return false;
        if !sign(clap) return false;
        // The library exports both formats' entry points; a .component bundle is the AU's packaging.
        entry, has_au := read_entire_file(au_entry, log_errors = false);
        if has_au {
            component := join_path(output_dir, tprint("%.component", b.name));
            extra := tprint("\t<key>AudioComponents</key>\n\t<array>\n%\t</array>\n", entry);
            if !write_bundle(component, library, b.name, tprint("%.component", bundle_id), b.version, extra) return false;
            if !sign(component) return false;
            print("build_plugin: wrote %\n", component);
        }
    } else {
        if file_exists(clap) file_delete(clap);
        if !copy_file(library, clap) { print("build_plugin: couldn't copy % to %\n", library, clap); return false; }
    }
    print("build_plugin: wrote %\n", clap);
    return true;
}

#scope_file

join_path :: (a: string, b: string) -> string {
    if !a return b;
    if ends_with(a, "/") || ends_with(a, "\\") return tprint("%1%2", a, b);
    return tprint("%1/%2", a, b);
}

// A macOS bundle: name.clap/Contents/{Info.plist, PkgInfo, MacOS/name}.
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
