// Question: when a macro that uses `return,invoker` is used in another macro, does it return from the procedure that uses the outer one, and do that procedure's
// defers run? testkit's skip_unless_exists calls the test module's skip so.
#import "Basic";

ID :: "return_invoker_nested";

steps: string;
stop :: () #expand { return,invoker; }
stop_if :: (yes: bool) #expand { if yes stop(); }
work :: (yes: bool) {
    defer steps = tprint("%1d", steps);
    stop_if(yes);
    steps = tprint("%1w", steps);
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    work(true);
    first := copy_string(steps);
    steps = "";
    work(false);
    print("% %: stopped gives \"%\" (d wanted), not stopped gives \"%\" (wd wanted)\n", ifx first == "d" && steps == "wd" then "PASS" else "FAIL", ID, first, steps);
}
