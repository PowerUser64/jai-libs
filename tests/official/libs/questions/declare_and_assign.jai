// Question: does `new:, old = f();` declare one name and assign the other? The examples use it.
#import "Basic";
two :: (n: int) -> int, string { return n, tprint("%", n); }
main :: () {
    a, text := two(1);
    b:, text = two(2);
    if a == 1 && b == 2 && text == "2" print("PASS declare_and_assign\n");
    else print("FAIL declare_and_assign: % % %\n", a, b, text);
}
