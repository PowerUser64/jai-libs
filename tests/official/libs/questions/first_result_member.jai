// Question: can a member be read straight from a call that returns two values, as in `find_speech(...).count`? The tests do.
#import "Basic";
Found :: struct { count: int; }
two :: () -> Found, string { return .{ 3 }, "second"; }
main :: () {
    if two().count == 3 print("PASS first_result_member\n");
    else print("FAIL first_result_member\n");
}
