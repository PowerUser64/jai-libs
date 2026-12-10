// Question: does Jai_Lexer have the names build.jai uses: Lexer, set_input_from_string, peek_next_token,
// eat_token, Token_Type .IDENT/.STRING/.END_OF_INPUT, token.ident_value.name, token.string_value and
// lexer.reported_error? (Entry 27.) build.jai:828-870 reads them.
// Round 1 on the official compiler: compiled, then the program exited 1 with no line. It now prints a FAIL line
// naming each step before the step runs, so the last line shows where it stopped. The lexer_* probes ask about
// each name on its own.
#import "Basic";
Lexing :: #import "Jai_Lexer";

ID :: "jai_lexer_fields";

step :: (what: string) { print("FAIL %: stopped during %\n", ID, what); }

main :: () {
    lexer: Lexing.Lexer;
    step("set_input_from_string");
    Lexing.set_input_from_string(*lexer, "#import \"Basic\";");
    HASH :: cast(Lexing.Token_Type) #char "#";
    step("peek_next_token on \"#\"");
    first_is_hash := Lexing.peek_next_token(*lexer).type == HASH;
    step("eat_token after \"#\"");
    Lexing.eat_token(*lexer);
    step("peek_next_token on an identifier");
    is_ident := Lexing.peek_next_token(*lexer).type == .IDENT;
    step("ident_value.name");
    directive := Lexing.peek_next_token(*lexer).ident_value.name;
    step("eat_token after the identifier");
    Lexing.eat_token(*lexer);
    step("peek_next_token on a string");
    is_string := Lexing.peek_next_token(*lexer).type == .STRING;
    step("string_value");
    name := Lexing.peek_next_token(*lexer).string_value;
    step("eat_token after the string and the semicolon");
    Lexing.eat_token(*lexer);
    Lexing.eat_token(*lexer);
    step("peek_next_token at the end of input");
    at_end := Lexing.peek_next_token(*lexer).type == .END_OF_INPUT;
    step("reported_error");
    error := lexer.reported_error;
    if first_is_hash && is_ident && directive == "import" && is_string && name == "Basic" && at_end && !error {
        print("PASS %\n", ID);
    } else {
        print("FAIL %: hash=% ident=% directive=\"%\" string=% name=\"%\" end=% error=%\n", ID,
              first_is_hash, is_ident, directive, is_string, name, at_end, error);
    }
}
