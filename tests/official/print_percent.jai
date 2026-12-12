// Question: how is a percent sign written in a format string? `%%` isn't an escape on the official compiler (round 6). This is `\%`.
#import "Basic";

ID :: "print_percent";

main :: () {
    text := tprint("100\% of %", 5);
    if text == "100% of 5" print("PASS %\n", ID);
    else print("FAIL %: got \"%\"\n", ID, text);
}
