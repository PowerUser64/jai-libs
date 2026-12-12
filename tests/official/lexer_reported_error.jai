// Question: does Lexer have a reported_error field, false after lexing valid text?
// Round 2 split of jai_lexer_fields (official beta 0.3.002: it compiled, then exited 1 with no line). A compile failure
// here means this name is missing or spelled differently; a FAIL line names the step the program stopped in.
#import "Basic";
Lexing :: #import "Jai_Lexer";

ID :: "lexer_reported_error";

step :: (what: string) { print("FAIL %: stopped during %\n", ID, what); }

main :: () {
    lexer: Lexing.Lexer;
    step("set_input_from_string");
    Lexing.set_input_from_string(*lexer, "abc");
    step("peek_next_token");
    Lexing.peek_next_token(*lexer);
    step("reported_error");
    error := lexer.reported_error;
    if !error print("PASS %\n", ID);
    else print("FAIL %: reported_error is true after valid text\n", ID);
}
