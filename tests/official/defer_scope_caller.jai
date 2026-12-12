// Question: does a macro's `defer,scope(caller)` run its statement at the end of the caller's block? faust's `faust_lib_context` has it.
#import "Basic";
#import "String";

ID :: "defer_scope_caller";
order: [..] string;

scoped :: (caller := #scope_caller) #expand {
    defer,scope(caller) array_add(*order, "ended");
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
