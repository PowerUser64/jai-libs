// Shared by the round 7 ws_* probes: builds one program, given as text, in a workspace of its own. The loading probe imports
// Basic and Compiler.

// With an empty folder nothing is written. Otherwise the executable is <folder>/<name>.
build_text :: (name: string, source: string, folder := "", import_dir := "") -> bool {
    w := compiler_create_workspace(name);
    options := get_build_options(w);
    if folder.count {
        options.output_executable_name = name;
        options.output_path = folder;
    } else {
        options.output_type = .NO_OUTPUT;
    }
    if import_dir.count {
        paths: [..] string;
        array_add(*paths, ..options.import_path);
        array_add(*paths, import_dir);
        options.import_path = paths;
    }
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_string(source, w);
    good := false;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == .COMPLETE {
            complete := cast(*Message_Complete) message;
            good = complete.error_code == .NONE;
            break;
        }
    }
    compiler_end_intercept(w);
    return good;
}
