// Question: what text does a metaprogram get for a note with an argument on a procedure, @timeout(5)? The build reads each
// test's timeout from it. (note_text asked about a struct member's note, through type_info.)
#import "Basic";
#import "Compiler";

ID :: "header_note_args";

SOURCE :: #string END
slow_test :: () {} @test @timeout(5)
main :: () {}
END

#run,stallable {
    w := compiler_create_workspace("probe_note_args");
    options := get_build_options(w);
    options.output_type = .NO_OUTPUT;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_string(SOURCE, w);
    b: String_Builder;
    has_test, has_timeout: bool;
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == {
          case .TYPECHECKED;
            typechecked := cast(*Message_Typechecked) message;
            for typechecked.procedure_headers {
                header := it.expression;
                if header.name != "slow_test" continue;
                for note: header.notes {
                    print_to_builder(*b, "[%]", note.text);
                    if note.text == "test" has_test = true;
                    if note.text == "timeout(5)" has_timeout = true;
                }
            }
          case .COMPLETE;
            break;
        }
    }
    compiler_end_intercept(w);
    notes := builder_to_string(*b);
    print("% %: the notes are %\n", ifx has_test && has_timeout then "PASS" else "FAIL", ID, ifx notes.count then notes else "none");
}

main :: () {}
