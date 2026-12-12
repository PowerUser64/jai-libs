// Compiles one program with an import path of its own: jaic compile.jai - <program> <output folder> [import folder...]
// The folders are in Build_Options.import_path, where a library's #run sees them. On Jacket 0.45.0 those of -import_dir aren't.
#import "Basic";
#import "Compiler";

#run {
    set_build_options_dc(.{ do_output = false });
    words := get_build_options().compile_time_command_line;
    w := compiler_create_workspace("program");
    options := get_build_options(w);
    options.output_executable_name = "program";
    options.output_path = words[1];
    paths: [..] string;
    for words if it_index > 1 array_add(*paths, it);
    array_add(*paths, ..options.import_path);
    options.import_path = paths;
    set_build_options(options, w);
    add_build_file(words[0], w);
}

main :: () {}
