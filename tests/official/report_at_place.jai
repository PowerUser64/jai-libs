// Question: do the ways the ORM reports a mistake in a filter type-check: at a node's place, and at a file, line and character? Nothing is reported here.
#import "Basic";
#import "Compiler";

ID :: "report_at_place";

maybe :: (really: bool, code: Code) -> bool {
    if really {
        compiler_report("PROBE", make_location(compiler_get_nodes(code)));
        compiler_report("file.jai", 1, 1, "PROBE");
        compiler_report("PROBE", #location(), mode = .WARNING);
    }
    return true;
}

ANSWER :: #run maybe(false, #code a + b);

main :: () { if ANSWER print("PASS %\n", ID); }
