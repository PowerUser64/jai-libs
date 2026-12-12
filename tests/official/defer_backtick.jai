// Question: does a macro's `` `defer `` run its statement at the end of the caller's block? The older form of `defer_scope_caller`.
#import "Basic";
#import "String";

ID :: "defer_backtick";
order: [..] string;

scoped :: () #expand {
    `defer array_add(*order, "ended");
    array_add(*order, "macro");
}

main :: () {
    {
        scoped();
        array_add(*order, "block");
    }
    array_add(*order, "after");
    got := join(..order, separator = " ");
    if got == "macro block ended after" print("PASS %\n", ID); else print("FAIL %: %\n", ID, got);
}
