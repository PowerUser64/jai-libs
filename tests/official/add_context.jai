// Question: does #add_context add a field to the context? (Entry 20; bindings/faust/module.jai:847.)
#import "Basic";

ID :: "add_context";

#add_context probe_marker: int = 41;

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    context.probe_marker += 1;
    if context.probe_marker == 42 print("PASS %\n", ID);
    else print("FAIL %: context.probe_marker is %\n", ID, context.probe_marker);
}
