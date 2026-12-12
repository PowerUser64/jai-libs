// Question: does set_build_options_dc(.{do_output = false}) in #run stop the executable from being written?
// The #run prints PASS. If an executable is written anyway, run_all.jai runs it and its FAIL line replaces the PASS
// (the report also shows "exe no" or "exe yes").
#import "Basic";
#import "Compiler";

ID :: "do_output_false";

#run {
    set_build_options_dc(.{do_output = false});
    print("PASS %\n", ID);
}

main :: () { print("FAIL %: an executable was written and ran\n", ID); }
