// Question: does the ",, temp" context argument work as the repository writes it, e.g.
// copy_string(x,, temp)? (Entry 20.)
#import "Basic";

ID :: "context_comma_comma";

main :: () {
    s := copy_string("abc",, temp);
    t := tprint("%", 1,, allocator = temp);
    if s == "abc" && t == "1" print("PASS %\n", ID);
    else print("FAIL %: got \"%\" and \"%\"\n", ID, s, t);
}
