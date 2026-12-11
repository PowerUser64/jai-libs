// Question: does `return,invoker` in a macro return from the procedure that called the macro? midi and zstd use it.
#import "Basic";
stop_if_negative :: (n: int) #expand { if n < 0 return,invoker "negative"; }
describe :: (n: int) -> string { stop_if_negative(n); return "fine"; }
main :: () {
    if describe(-1) == "negative" && describe(1) == "fine" print("PASS return_invoker\n");
    else print("FAIL return_invoker: \"%\" and \"%\"\n", describe(-1), describe(1));
}
