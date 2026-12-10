// Question: does Jai_Lexer have the names build.jai uses: Lexer, set_input_from_string, peek_next_token,
// eat_token, Token_Type .IDENT/.STRING/.END_OF_INPUT, token.ident_value.name, token.string_value and
// lexer.reported_error? (Entry 27, UNKNOWN.) build.jai:828-870 reads them.
#import "Basic";
Lexing :: #import "Jai_Lexer";

ID :: "jai_lexer_fields";

main :: () {
    lexer: Lexing.Lexer;
    Lexing.set_input_from_string(*lexer, "#import \"Basic\";");
    HASH :: cast(Lexing.Token_Type) #char "#";
    first_is_hash := Lexing.peek_next_token(*lexer).type == HASH;
    Lexing.eat_token(*lexer);
    is_ident := Lexing.peek_next_token(*lexer).type == .IDENT;
    directive := Lexing.peek_next_token(*lexer).ident_value.name;
    Lexing.eat_token(*lexer);
    is_string := Lexing.peek_next_token(*lexer).type == .STRING;
    name := Lexing.peek_next_token(*lexer).string_value;
    Lexing.eat_token(*lexer);
    Lexing.eat_token(*lexer);
    at_end := Lexing.peek_next_token(*lexer).type == .END_OF_INPUT;
    if first_is_hash && is_ident && directive == "import" && is_string && name == "Basic" && at_end && !lexer.reported_error {
        print("PASS %\n", ID);
    } else {
        print("FAIL %: hash=% ident=% directive=\"%\" string=% name=\"%\" end=% error=%\n", ID,
              first_is_hash, is_ident, directive, is_string, name, at_end, lexer.reported_error);
    }
}
