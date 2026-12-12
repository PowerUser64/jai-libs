// Question: does a macro with `$call := #caller_code` read a variable of its caller through `#insert,scope(call) "name"`, in text
// made by #run? The ORM's filters and query holes are built on this.
#import "Basic";

ID :: "insert_scope_call_string";

hole_code :: (text: string) -> string {
    return tprint("HOLE := (#insert,scope(call) \"%\");", text);
}

value_of :: ($text: string, $call := #caller_code) -> int #expand {
    #insert #run hole_code(text);
    return HOLE;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    least := 30;
    got := value_of("least");
    if got == 30 print("PASS %: the macro read the caller's variable\n", ID);
    else print("FAIL %: read %, not 30\n", ID, got);
}
