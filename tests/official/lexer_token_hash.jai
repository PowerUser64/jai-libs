// Question: is a "#" token of type cast(Token_Type) #char "#", as build.jai assumes?
// Round 2 split of jai_lexer_fields (official beta 0.3.002: it compiled, then exited 1 with no line). A compile failure
// here means this name is missing or spelled differently; a FAIL line names the step the program stopped in.
#import "Basic";
Lexing :: #import "Jai_Lexer";

ID :: "lexer_token_hash";

step :: (what: string) { print("FAIL %: stopped during %\n", ID, what); }

main :: () {
    lexer: Lexing.Lexer;
    step("set_input_from_string");
    Lexing.set_input_from_string(*lexer, "#import");
    step("peek_next_token");
    type := Lexing.peek_next_token(*lexer).type;
    if type == cast(Lexing.Token_Type) #char "#" print("PASS %\n", ID);
    else print("INFO %: \"#import\" starts with a token of type value % (build.jai expects 35, then an identifier)\n", ID, cast(s64) type);
}
