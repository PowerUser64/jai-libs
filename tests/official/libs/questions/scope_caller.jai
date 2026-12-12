// Question: can a macro reach its caller's names through a parameter with the default #scope_caller? Other libraries here do.
#import "Basic";
add_one :: (caller := #scope_caller) #expand { caller.total += 1; }
main :: () {
    total := 4;
    add_one();
    if total == 5 print("PASS scope_caller\n");
    else print("FAIL scope_caller: %\n", total);
}
