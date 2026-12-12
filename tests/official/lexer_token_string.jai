// Question: does Token_Type have .STRING, given to a string literal?
// Round 2 split of jai_lexer_fields (official beta 0.3.002: it compiled, then exited 1 with no line). A compile failure
// here means this name is missing or spelled differently; a FAIL line names the step the program stopped in.
#import "Basic";
Lexing :: #import "Jai_Lexer";

ID :: "lexer_token_string";

step :: (what: string) { print("FAIL %: stopped during %\n", ID, what); }

main :: () {
    lexer: Lexing.Lexer;
    step("set_input_from_string");
    Lexing.set_input_from_string(*lexer, "\"x\"");
    step("peek_next_token");
    type := Lexing.peek_next_token(*lexer).type;
    if type == .STRING print("PASS %\n", ID);
    else print("FAIL %: a string has type value %, .STRING is %\n", ID, cast(s64) type, cast(s64) Lexing.Token_Type.STRING);
}
