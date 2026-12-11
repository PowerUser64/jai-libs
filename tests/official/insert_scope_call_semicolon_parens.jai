// Question: the same with a semicolon inside the text and parentheses around, as the ORM has them: `HOLE := (#insert,scope(call) "least;");`?
// The ORM's filters read their caller's variables by name. Its form, `#insert,scope(call) "least"` with no semicolon in the text, isn't
// accepted by the official compiler (round 6: "Semicolon expected after expression").
#import "Basic";

ID :: "insert_scope_call_semicolon_parens";

hole_code :: (text: string) -> string {
    return tprint("HOLE := (#insert,scope(call) \"%;\");", text);
}

value_of :: ($text: string, $call := #caller_code) -> int #expand {
    #insert #run hole_code(text);
    return HOLE;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    least := 30;
    got := value_of("least");
    if got == 30 && least == 30 print("PASS %: the macro read the caller's variable\n", ID);
    else print("FAIL %: read %, not 30\n", ID, got);
}
