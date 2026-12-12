// Question: does a string literal in inserted code read \x22 and \xe9 as one byte each?
#import "Basic";

ID :: "inserted_hex_escape";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    text: string;
    #insert #run -> string { return "text = \"a\\xc3\\xa9\\x0a\\\"\\\\b\";"; };
    good := text.count == 7 && text[1] == 0xc3 && text[2] == 0xa9 && text[3] == 10 && text[4] == #char "\"" && text[5] == #char "\\";
    if good print("PASS %\n", ID); else print("FAIL %: % bytes\n", ID, text.count);
}
