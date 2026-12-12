// Question: the same through a constant, `FOUND :: #insert,scope(call) "#exists(name);";`?
// The ORM reports a misspelled name in a filter this way. Without the semicolon the official compiler rejects the text (round 6).
#import "Basic";

ID :: "insert_scope_exists_constant";

check_code :: (name: string) -> string {
    return tprint("FOUND :: #insert,scope(call) \"#exists(%);\";", name);
}

caller_has :: ($name: string, $call := #caller_code) -> bool #expand {
    #insert #run check_code(name);
    return FOUND;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    least := 30;
    has := caller_has("least");
    has_not := caller_has("surely_no_such_name_1234");
    if has && !has_not && least == 30 print("PASS %: true for a name the caller has, false for one it hasn't\n", ID);
    else print("FAIL %: % for a name the caller has, % for one it hasn't\n", ID, has, has_not);
}
