// Question: does Token_Type have .END_OF_INPUT, given at the end of the text?
// Round 2 split of jai_lexer_fields (official beta 0.3.002: it compiled, then exited 1 with no line). A compile failure
// here means this name is missing or spelled differently; a FAIL line names the step the program stopped in.
#import "Basic";
Lexing :: #import "Jai_Lexer";

ID :: "lexer_token_end";

step :: (what: string) { print("FAIL %: stopped during %\n", ID, what); }

main :: () {
    lexer: Lexing.Lexer;
    step("set_input_from_string");
    Lexing.set_input_from_string(*lexer, "abc");
    step("peek_next_token");
    Lexing.peek_next_token(*lexer);
    step("eat_token");
    Lexing.eat_token(*lexer);
    step("peek_next_token at the end");
    type := Lexing.peek_next_token(*lexer).type;
    if type == .END_OF_INPUT print("PASS %\n", ID);
    else print("FAIL %: the end has type value %, .END_OF_INPUT is %\n", ID, cast(s64) type, cast(s64) Lexing.Token_Type.END_OF_INPUT);
}
