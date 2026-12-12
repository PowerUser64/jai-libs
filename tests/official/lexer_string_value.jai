// Question: does a string token have string_value holding its text without quotes?
// Round 2 split of jai_lexer_fields (official beta 0.3.002: it compiled, then exited 1 with no line). A compile failure
// here means this name is missing or spelled differently; a FAIL line names the step the program stopped in.
#import "Basic";
Lexing :: #import "Jai_Lexer";

ID :: "lexer_string_value";

step :: (what: string) { print("FAIL %: stopped during %\n", ID, what); }

main :: () {
    lexer: Lexing.Lexer;
    step("set_input_from_string");
    Lexing.set_input_from_string(*lexer, "\"xyz\"");
    step("peek_next_token");
    token := Lexing.peek_next_token(*lexer);
    step("string_value");
    value := token.string_value;
    if value == "xyz" print("PASS %\n", ID);
    else print("FAIL %: string_value is \"%\"\n", ID, value);
}
