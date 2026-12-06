// Builds library.jai as a shared library: test_library.so, .dylib or .dll, beside this file.
//   jaic tests/shared_library/build.jai
#import "Basic";
#import "Compiler";

#run {
    set_build_options_dc(.{do_output = false});
    w := compiler_create_workspace("test_library");
    o := get_build_options(w);
    o.output_type = .DYNAMIC_LIBRARY;
    #if OS == .WINDOWS      o.output_executable_name = "test_library";       // .dll is appended
    else #if OS == .MACOS   o.output_executable_name = "test_library.dylib";
    else                    o.output_executable_name = "test_library.so";
    o.output_path = #filepath;
    o.intermediate_path = tprint("%.build", #filepath);
    set_optimization(*o, .OPTIMIZED);    // the LLVM backend: the default at -O0 writes no position-independent code
    set_build_options(o, w);
    add_build_file(tprint("%library.jai", #filepath), w);
}
