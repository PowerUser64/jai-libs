// Regenerates soloud/c/module.jai from vendor/include/soloud_c.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built soloud/lib/<host>/ (see tools/build_libs.jai).
//
// Openmpt_ functions are not in the archive, so the generator leaves them out, saying so for each.
#import "Basic";
#import "File";
#import "String";
#import "Bindings_Generator";

// What tools/soloud_shim.cpp adds to the C API.
SHIM :: #string END
soloud_shim_engine_created :: (engine: *void) -> void #c_call #foreign soloud_lib;
soloud_shim_engine_destroyed :: (engine: *void) -> void #c_call #foreign soloud_lib;
soloud_shim_source_destroy :: (source: *void) -> void #c_call #foreign soloud_lib;
soloud_shim_source_engine :: (source: *void) -> *void #c_call #foreign soloud_lib;
soloud_shim_DuckFilter_create :: () -> *void #c_call #foreign soloud_lib;
soloud_shim_DuckFilter_setParams :: (filter: *void, engine: *void, listen_to: u32, on_ramp: float32, off_ramp: float32, level: float32) -> s32 #c_call #foreign soloud_lib;
soloud_shim_EqFilter_create :: () -> *void #c_call #foreign soloud_lib;
soloud_shim_EqFilter_setParam :: (filter: *void, band: u32, volume: float32) -> s32 #c_call #foreign soloud_lib;

END

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "soloud/lib/windows-x64/soloud";
    else #if OS == .LINUX && CPU == .X64 archive := "soloud/lib/linux-x64/libsoloud";
    else #if OS == .LINUX archive := "soloud/lib/linux-arm64/libsoloud";
    else #if CPU == .ARM64 archive := "soloud/lib/macos-arm64/libsoloud";
    else archive := "soloud/lib/macos-x64/libsoloud";
    // The name carries a path on purpose: a bare name would also match a system libsoloud.
    array_add(*o.libraries, .{filename = archive, identifier = "soloud_lib"});
    o.generate_library_declarations = false;     // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/soloud_c.h");
    o.footer = tprint("#scope_export\n%#scope_file\n#load \"link.jai\";\n", SHIM);
    if !generate_bindings(o, "soloud/c/module.jai") exit(1);

    // The header's `Soloud_create()` is an old-style empty parameter list, which the generator reads as variadic.
    text, ok := read_entire_file("soloud/c/module.jai");
    if !ok exit(1);
    fixed := replace(text, "(varargs_0: ..Any)", "()");
    if !write_entire_file("soloud/c/module.jai", fixed) exit(1);
}
