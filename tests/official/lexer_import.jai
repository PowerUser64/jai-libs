// Question: does a module named Jai_Lexer import? (Entry 27.)
// Round 2 split of jai_lexer_fields (official beta 0.3.002: it compiled, then exited 1 with no line). A compile failure
// here means this name is missing or spelled differently; a FAIL line names the step the program stopped in.
#import "Basic";
Lexing :: #import "Jai_Lexer";

ID :: "lexer_import";

step :: (what: string) { print("FAIL %: stopped during %\n", ID, what); }

main :: () {
    print("PASS %\n", ID);
}
