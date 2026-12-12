// Claimed difference 3.1 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: for a procedure with one return value, the official #modify must return `false, msg` / `true`; Jacket also takes just the message. This one calls it with a string, which the #modify should reject; run_all.jai reports whether our message (PROBE_SENTINEL_...) appears in the compiler output.
// This is the official (rejecting case). A compile failure is itself the answer.
#import "Basic";
#import "Compiler";

ID :: "diff_modify_single_official_form_reject";

SOURCE :: #string END
#import "Basic";
twice :: (x: $T) -> T
#modify {
    if T != int && T != float return false, tprint("%1%2: only int or float", "PROBE_SENT", "INEL_diff_modify_single_official_form_reject");
    return true;
}
{
    return x + x;
}
main :: () { twice("text"); }
END

#run,stallable {
    w := compiler_create_workspace("probe_modify_reject");
    options := get_build_options(w);
    options.output_type = .NO_OUTPUT;
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_string(SOURCE, w);
    result := "no COMPLETE message";
    while true {
        message := compiler_wait_for_message();
        if message.workspace != w continue;
        if message.kind == .COMPLETE {
            result = ifx (cast(*Message_Complete) message).error_code == .NONE then "accepted" else "rejected";
            break;
        }
    }
    compiler_end_intercept(w);
    print("INFO %: the string call was %\n", ID, result);
}

main :: () {}
