// Question: does `header.location.enclosing_load.fully_pathed_filename` tell which file a procedure in a type-checked message is from?
// Test discovery by the note @test needs it: the official standard library has a procedure with that note too (round 6), which must not
// be taken for one of the file being tested.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";

ID :: "header_file_by_location";

#run,stallable {
    source := tprint("%helpers/tests_file.jai", here());
    w := compiler_create_workspace("probe_headers");
    options := get_build_options(w);
    options.output_type = .NO_OUTPUT;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_file(source, w);
    add_build_string("main :: () { test_alpha(); test_beta(); }\n", w);
    from_file, elsewhere: int;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == .COMPLETE break;
        if message.kind != .TYPECHECKED continue;
        for (cast(*Message_Typechecked) message).procedure_headers {
            header := it.expression;
            path := header.location.enclosing_load.fully_pathed_filename;
            if ends_with_name(path, "tests_file.jai") from_file += 1;
            else elsewhere += 1;
            if header.name == "test_alpha" && !ends_with_name(path, "tests_file.jai") print("INFO %: test_alpha isn't given its file\n", ID);
        }
    }
    compiler_end_intercept(w);
    if from_file >= 2 && elsewhere > 0 print("PASS %: some procedures are from the file, and some from elsewhere\n", ID);
    else print("FAIL %: % procedures from the file, % from elsewhere\n", ID, from_file, elsewhere);
}

ends_with_name :: (path: string, name: string) -> bool {
    if path.count < name.count return false;
    end: string;
    end.data = path.data + path.count - name.count;
    end.count = name.count;
    return end == name;
}

here :: () -> string {
    dir := #filepath;
    if dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" return tprint("%/", dir);
    return dir;
}

main :: () {}
