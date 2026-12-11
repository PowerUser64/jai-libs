// Question: is "#string,cr" accepted, and what does it change? (Entry 21, UNKNOWN.) Prints both strings with
// \r and \n written out. This file is checked out with LF line endings (.gitattributes).
#import "Basic";

ID :: "string_cr";

PLAIN :: #string END
ab
cd
END

WITH_CR :: #string,cr END
ab
cd
END

escaped :: (s: string) -> string {
    b: String_Builder;
    for i: 0..s.count-1 {
        c := s[i];
        if c == #char "\n"      append(*b, "\\n");
        else if c == #char "\r" append(*b, "\\r");
        else if c < 32 || c > 126 print_to_builder(*b, "\\x%", formatInt(c, base = 16, minimum_digits = 2));
        else append(*b, c);
    }
    return builder_to_string(*b);
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    print("INFO %: plain=\"%\" cr=\"%\"\n", ID, escaped(PLAIN), escaped(WITH_CR));
}
