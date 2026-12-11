// Question: does a workspace with Build_Options.output_type = .NO_OUTPUT type-check without writing anything?
// (Entry 7's replacement for "-check".)
#import "Basic";
#import "Compiler";

ID :: "ws_no_output";

#run,stallable {
    w := compiler_create_workspace("probe_no_output");
    options := get_build_options(w);
    options.output_type = .NO_OUTPUT;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_string("main :: () { x := 1; x += 1; }\n", w);
    result := "no COMPLETE message";
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == .COMPLETE {
            complete := cast(*Message_Complete) message;
            result = ifx complete.error_code == .NONE then "NONE" else "FAILED";
            break;
        }
    }
    compiler_end_intercept(w);
    if result == "NONE" print("PASS %\n", ID);
    else print("FAIL %: Message_Complete %\n", ID, result);
}

main :: () {}
