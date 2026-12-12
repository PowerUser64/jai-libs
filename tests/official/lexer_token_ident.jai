// Question: does Token_Type have .IDENT, given to an identifier?
// Round 2 split of jai_lexer_fields (official beta 0.3.002: it compiled, then exited 1 with no line). A compile failure
// here means this name is missing or spelled differently; a FAIL line names the step the program stopped in.
#import "Basic";
Lexing :: #import "Jai_Lexer";

ID :: "lexer_token_ident";

step :: (what: string) { print("FAIL %: stopped during %\n", ID, what); }

main :: () {
    lexer: Lexing.Lexer;
    step("set_input_from_string");
    Lexing.set_input_from_string(*lexer, "abc");
    step("peek_next_token");
    type := Lexing.peek_next_token(*lexer).type;
    if type == .IDENT print("PASS %\n", ID);
    else print("FAIL %: an identifier has type value %, .IDENT is %\n", ID, cast(s64) type, cast(s64) Lexing.Token_Type.IDENT);
}
