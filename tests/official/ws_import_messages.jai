// Question: while a metaprogram watches a workspace, does the compiler send a Message_Import for each #import
// (module_name, fully_pathed_filename, module_type) and a Message_File for each loaded file (fully_pathed_filename,
// enclosing_import)? BUILD_PLAN.md's import check relies on this. Builds helpers/import_target.jai, which imports
// Probe_Params from helpers/modules and #loads helpers/loaded.jai. Prints only what concerns files under helpers/
// (by name, from a fixed list of our own names) and whether other modules were reported: nothing about the standard library.
#import "Basic";
#import "Compiler";

ID :: "ws_import_messages";

#run,stallable {
    seen := build_and_watch("import_target.jai", "probe_import_messages");
    others := seen.total_imports > seen.imports.count;
    print("INFO %: imports [%] files [%] other modules reported too: %, complete %\n", ID,
          joined(seen.imports), joined(seen.files), ifx others then "yes" else "no", seen.complete);
}

// Builds helpers/<file> in a workspace with helpers/modules on the import path, and returns what the message loop saw.
Seen :: struct {
    // Only our own modules and files are listed, by name, so nothing about the standard library is printed.
    imports: [..] string;   // "<module_name> (<module_type>, <file name>)" for the main program and our modules
    files: [..] string;     // "<file name> (import <enclosing module or none>)" for our files
    total_imports: int;
    total_files: int;
    complete := "no COMPLETE message";
}

build_and_watch :: (file: string, name: string) -> Seen {
    seen: Seen;
    helpers := tprint("%helpers", here());
    w := compiler_create_workspace(name);
    options := get_build_options(w);
    options.output_type = .NO_OUTPUT;
    paths: [..] string;
    array_add(*paths, ..options.import_path);
    array_add(*paths, tprint("%/modules", helpers));
    options.import_path = paths;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_file(tprint("%/%", helpers, file), w);
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == {
          case .IMPORT;
            seen.total_imports += 1;
            m := cast(*Message_Import) message;
            if is_ours_module(m.module_name)
                array_add(*seen.imports, tprint("%1 (%2, %3)", m.module_name, m.module_type, base_name(m.fully_pathed_filename)));
          case .FILE;
            seen.total_files += 1;
            f := cast(*Message_File) message;
            enclosing := "none";
            if f.enclosing_import enclosing = f.enclosing_import.module_name;
            if is_ours_file(base_name(f.fully_pathed_filename), enclosing) {
                array_add(*seen.files, tprint("%1 (import %2)", base_name(f.fully_pathed_filename), enclosing));
            }
          case .COMPLETE;
            seen.complete = ifx (cast(*Message_Complete) message).error_code == .NONE then "NONE" else "FAILED";
            break;
        }
    }
    compiler_end_intercept(w);
    return seen;
}

OUR_MODULES :: string.["main", "Probe_Params", "Probe_Dir"];
OUR_FILES   :: string.["import_target.jai", "import_if_target.jai", "import_broken_target.jai", "loaded.jai"];

is_ours_module :: (name: string) -> bool {
    for OUR_MODULES if it == name return true;
    return false;
}

// A file is ours if it has one of our names, or is a module.jai that one of our modules brought in.
is_ours_file :: (name: string, enclosing: string) -> bool {
    for OUR_FILES if it == name return true;
    return name == "module.jai" && (enclosing == "Probe_Params" || enclosing == "Probe_Dir");
}

has_prefix_entry :: (list: [] string, prefix: string) -> bool {
    for list if it.count >= prefix.count && slice_of(it, prefix.count) == prefix return true;
    return false;
}

joined :: (list: [] string) -> string {
    b: String_Builder;
    for list { if it_index > 0 append(*b, "; "); append(*b, it); }
    if !list.count append(*b, "-");
    return builder_to_string(*b);
}

slice_of :: (s: string, count: int) -> string { r := s; r.count = count; return r; }

base_name :: (s: string) -> string {
    i := s.count - 1;
    while i >= 0 { if s[i] == #char "/" || s[i] == #char "\\" break; i -= 1; }
    r: string;
    r.data = s.data + i + 1;
    r.count = s.count - i - 1;
    return r;
}

contains_text :: (haystack: string, needle: string) -> bool {
    if needle.count > haystack.count return false;
    for i: 0..haystack.count - needle.count {
        match := true;
        for j: 0..needle.count-1 if haystack[i + j] != needle[j] { match = false; break; }
        if match return true;
    }
    return false;
}

here :: () -> string {
    dir := #filepath;
    if dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" return tprint("%/", dir);
    return dir;
}

main :: () {}
