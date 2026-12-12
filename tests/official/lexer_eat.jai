// Question: does Jai_Lexer have eat_token(*lexer), so the next peek sees the following token?
// Round 2 split of jai_lexer_fields (official beta 0.3.002: it compiled, then exited 1 with no line). A compile failure
// here means this name is missing or spelled differently; a FAIL line names the step the program stopped in.
#import "Basic";
Lexing :: #import "Jai_Lexer";

ID :: "lexer_eat";

step :: (what: string) { print("FAIL %: stopped during %\n", ID, what); }

main :: () {
    lexer: Lexing.Lexer;
    step("set_input_from_string");
    Lexing.set_input_from_string(*lexer, "abc def");
    step("first peek_next_token");
    first := cast(s64) Lexing.peek_next_token(*lexer).type;
    step("eat_token");
    Lexing.eat_token(*lexer);
    step("second peek_next_token");
    second := cast(s64) Lexing.peek_next_token(*lexer).type;
    print("INFO %: returned, type values % then %\n", ID, first, second);
}
