// Builds library.jai as a shared library: test_library.so, .dylib or .dll, beside this file.
//   jaic tests/shared_library/build.jai
#import "Basic";
#import "Compiler";

#run {
    set_build_options_dc(.{do_output = false});
    w := compiler_create_workspace("test_library");
    o := get_build_options(w);
    o.output_type = .DYNAMIC_LIBRARY;
    o.output_executable_name = "test_library";      // the official compiler appends .so, .dylib or .dll, and Jacket only .dll
    #if #exists(BUILD_OS) {
        #if OS == .MACOS o.output_executable_name = "test_library.dylib";
        #if OS == .LINUX o.output_executable_name = "test_library.so";
    }
    o.output_path = #filepath;
    o.intermediate_path = tprint("%.build", #filepath);
    set_optimization(*o, .OPTIMIZED);    // the LLVM backend: the default at -O0 writes no position-independent code
    set_build_options(o, w);
    add_build_file(tprint("%library.jai", #filepath), w);
}
