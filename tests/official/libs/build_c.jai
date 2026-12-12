// Builds one C file into a static archive with the BuildCpp module, at compile time. run_libs.jai starts the compiler on it:
//     <compiler> build_c.jai - <archive without its ending> <C file>
#import "Basic";
#import "Compiler";
#import "BuildCpp";

#run {
    set_build_options_dc(.{do_output = false});
    words := get_build_options().compile_time_command_line;
    for words if it == "-" { words = array_view(words, it_index + 1); break; }
    if words.count != 2 { print("@@lib c usage\n"); return; }
    ok := build_cpp_static_lib(words[0], words[1]);
    if ok print("@@lib c ok\n");
    else  print("@@lib c failed\n");
}

main :: () {}
