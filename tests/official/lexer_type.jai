// Question: does Jai_Lexer declare a type named Lexer that a program can declare a variable of?
// Round 2 split of jai_lexer_fields (official beta 0.3.002: it compiled, then exited 1 with no line). A compile failure
// here means this name is missing or spelled differently; a FAIL line names the step the program stopped in.
#import "Basic";
Lexing :: #import "Jai_Lexer";

ID :: "lexer_type";

step :: (what: string) { print("FAIL %: stopped during %\n", ID, what); }

main :: () {
    step("declaring a Lexer");
    lexer: Lexing.Lexer;
    print("PASS %\n", ID);
}
