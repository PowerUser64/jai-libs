// Question: does get_filename, from the Compiler module, name the file that a procedure header in Message_Typechecked was written in? The build tells its own @test
// procedures from those in the compiler's modules so: in round 6 the module String had one, and it was run as a test of ours.
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";

ID :: "header_filename";

#run,stallable {
    dir := scratch_dir();
    source := tprint("%/with_test.jai", dir);
    write_entire_file(source, "#import \"String\";\nours :: () { join(\"a\", \"b\"); } @test\nmain :: () { ours(); }\n");
    w := compiler_create_workspace("probe_filename");
    options := get_build_options(w);
    options.output_type = .NO_OUTPUT;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_file(source, w);
    ours, others, unnamed: int;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == .TYPECHECKED {
            for (cast(*Message_Typechecked) message).procedure_headers {
                header := it.expression;
                is_test := false;
                for header.notes if it.text == "test" is_test = true;
                if !is_test continue;
                file := get_filename(header);
                if !file.count unnamed += 1;
                else if file.count >= 13 && string.{13, file.data + file.count - 13} == "with_test.jai" ours += 1;
                else others += 1;
            }
        }
        if message.kind == .COMPLETE break;
    }
    compiler_end_intercept(w);
    print("% %: @test procedures in our file: % (1 wanted), in other files: %, with no file: % (0 wanted)\n", ifx ours == 1 && unnamed == 0 then "PASS" else "FAIL", ID, ours, others, unnamed);
}

here :: () -> string {
    dir := #filepath;
    if dir.count && dir[dir.count-1] != #char "/" && dir[dir.count-1] != #char "\\" return tprint("%/", dir);
    return dir;
}

scratch_dir :: () -> string {
    out := tprint("%.out", here());
    make_directory_if_it_does_not_exist(out);
    dir := tprint("%/%", out, ID);
    make_directory_if_it_does_not_exist(dir);
    return dir;
}

main :: () {}
