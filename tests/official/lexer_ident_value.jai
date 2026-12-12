// Question: does an identifier token have ident_value.name holding its text?
// Round 2 split of jai_lexer_fields (official beta 0.3.002: it compiled, then exited 1 with no line). A compile failure
// here means this name is missing or spelled differently; a FAIL line names the step the program stopped in.
#import "Basic";
Lexing :: #import "Jai_Lexer";

ID :: "lexer_ident_value";

step :: (what: string) { print("FAIL %: stopped during %\n", ID, what); }

main :: () {
    lexer: Lexing.Lexer;
    step("set_input_from_string");
    Lexing.set_input_from_string(*lexer, "abc");
    step("peek_next_token");
    token := Lexing.peek_next_token(*lexer);
    step("ident_value.name");
    name := token.ident_value.name;
    if name == "abc" print("PASS %\n", ID);
    else print("FAIL %: ident_value.name has % bytes\n", ID, name.count);
}
