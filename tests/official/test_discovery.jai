// Question: does BUILD_PLAN.md's test discovery work: build a file of @test procedures with no main in a workspace,
// collect their names from Message_Typechecked.procedure_headers[i].expression.notes, add a main with
// add_build_string at Message_Phase .TYPECHECKED_ALL_WE_CAN, then run the result? (The jai-format pattern.)
#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";

ID :: "test_discovery";

#run,stallable {
    dir := scratch_dir();
    w := compiler_create_workspace("probe_tests");
    options := get_build_options(w);
    options.output_executable_name = "discovered";
    options.output_path = dir;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_file(tprint("%helpers/tests_file.jai", here()), w);
    names: [..] string;
    added := false;
    result := "no COMPLETE message";
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == {
          case .TYPECHECKED;
            typechecked := cast(*Message_Typechecked) message;
            for typechecked.procedure_headers {
                header := it.expression;
                for note: header.notes if note.text == "test" array_add(*names, copy_string(header.name));
            }
          case .PHASE;
            phase := cast(*Message_Phase) message;
            if phase.phase == .TYPECHECKED_ALL_WE_CAN && !added {
                added = true;
                b: String_Builder;
                append(*b, "main :: () {\n");
                for names print_to_builder(*b, "    %();\n", it);
                append(*b, "}\n");
                add_build_string(builder_to_string(*b), w);
            }
          case .COMPLETE;
            complete := cast(*Message_Complete) message;
            result = ifx complete.error_code == .NONE then "NONE" else "FAILED";
            break;
        }
    }
    compiler_end_intercept(w);

    has_alpha, has_beta: bool;
    for names { if it == "test_alpha" has_alpha = true; if it == "test_beta" has_beta = true; }
    if !(names.count == 2 && has_alpha && has_beta) {
        print("FAIL %: found % @test procedures (alpha %, beta %), Message_Complete %\n", ID, names.count, has_alpha, has_beta, result);
        return;
    }
    if result != "NONE" { print("FAIL %: names found, but Message_Complete %\n", ID, result); return; }
    exe := tprint("%/discovered", dir);
    if !file_exists(exe) exe = tprint("%/discovered.exe", dir);
    run, output := run_command(exe, capture_and_return_output = true, timeout_ms = 20000);
    if run.exit_code == 0 && contains_text(output, "test_alpha ran") && contains_text(output, "test_beta ran") && !contains_text(output, "not_a_test")
        print("PASS %\n", ID);
    else print("FAIL %: built, but running it gave exit % and % bytes of output\n", ID, run.exit_code, output.count);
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

scratch_dir :: () -> string {
    out := tprint("%.out", here());
    make_directory_if_it_does_not_exist(out);
    dir := tprint("%/%", out, ID);
    make_directory_if_it_does_not_exist(dir);
    return dir;
}
main :: () {}
