// Building a plugin: compiles an author's source file as a shared library and packages it for each format, from a
// Jai build script. A plugin's build.jai is a few lines:
//
// ```jai,ignore
// #import "audio-plugin/build";
// #run build_plugin(.{source = "gain.jai", name = "Gain"});
// ```
//
// run with `jaic build.jai -import_dir path/to/jai-libs/libs`. For CLAP it writes `<name>.clap`: a bundle folder
// with Info.plist on macOS, and on Linux and Windows the shared library itself, renamed. When the plugin exports
// VST3 too, it writes `<name>.vst3`, a bundle folder on every platform.

#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "String";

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
    // Written by a VST3 export while compiling, so its presence says to package a .vst3.
    moduleinfo := join_path(intermediate, "moduleinfo.json");
    if file_exists(moduleinfo) file_delete(moduleinfo);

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
        if !write_bundle(clap, library, b.name, bundle_id, b.version) return false;
    } else {
        if file_exists(clap) file_delete(clap);
        if !copy_file(library, clap) { print("build_plugin: couldn't copy % to %\n", library, clap); return false; }
    }
    print("build_plugin: wrote %\n", clap);

    if file_exists(moduleinfo) {
        vst3 := join_path(output_dir, tprint("%.vst3", b.name));
        bundle_id := ifx b.bundle_id then b.bundle_id else tprint("org.jai-libs.%", b.name);
        if !write_vst3_bundle(vst3, library, moduleinfo, b.name, bundle_id, b.version) return false;
        print("build_plugin: wrote %\n", vst3);
    }
    return true;
}

#scope_file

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
        if !write_bundle(bundle, library, name, bundle_id, version) return false;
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
    return true;
}

// A macOS bundle: name.clap/Contents/{Info.plist, PkgInfo, MacOS/name}.
write_bundle :: (bundle: string, library: string, name: string, bundle_id: string, version: string) -> bool {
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
</dict>
</plist>
XML, xml_escape(name), xml_escape(bundle_id), xml_escape(version));
    if !write_entire_file(tprint("%/Contents/Info.plist", bundle), plist) return false;
    if !write_entire_file(tprint("%/Contents/PkgInfo", bundle), "BNDL????") return false;
    return true;
}

xml_escape :: (s: string) -> string {
    r := replace(s, "&", "&amp;");
    r = replace(r, "<", "&lt;");
    r = replace(r, ">", "&gt;");
    return r;
}
