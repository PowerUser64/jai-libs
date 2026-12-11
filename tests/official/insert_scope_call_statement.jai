// Question: is a whole statement inserted in the caller's scope, with the value handed on through a variable of the program?
// The ORM's filters read their caller's variables by name. Its form, `#insert,scope(call) "least"` with no semicolon in the text, isn't
// accepted by the official compiler (round 6: "Semicolon expected after expression").
#import "Basic";

ID :: "insert_scope_call_statement";

value_of :: ($text: string, $call := #caller_code) -> int #expand {
    // The text is the caller's, so it can't see the macro's own names. It names a variable of the program instead.
    #insert,scope(call) #run tprint("handed_over = %;", text);
    return handed_over;
}

handed_over: int;

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    least := 30;
    got := value_of("least");
    if got == 30 && least == 30 print("PASS %: the macro read the caller's variable\n", ID);
    else print("FAIL %: read %, not 30\n", ID, got);
}
