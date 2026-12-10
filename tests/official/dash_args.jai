// Question: do the words after a lone "-" reach the metaprogram, read the way BUILD_PLAN.md's
// metaprogram_arguments() reads them (what follows a "-" if the list has one, else the whole list)?
// run_all.jai compiles this as: <compiler> dash_args.jai ... - alpha beta
#import "Basic";
#import "Compiler";

ID :: "dash_args";

#run {
    all := get_build_options().compile_time_command_line;
    words := all;
    for all if it == "-" { words = array_view(all, it_index + 1); break; }
    if words.count == 2 && words[0] == "alpha" && words[1] == "beta" {
        print("PASS %\n", ID);
    } else {
        print("FAIL %: got % words after the \"-\" rule (list has %)\n", ID, words.count, all.count);
    }
}

main :: () {}
