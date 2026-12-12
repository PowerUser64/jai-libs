// Question: can a polymorphic procedure declare a struct of its own that holds a T, and see a *T as a pointer to it?
#import "Basic";

ID :: "poly_local_struct";

through_holder :: (member: *$T) -> T {
    Holder :: struct { value: T; }
    holder := cast(*Holder) member;
    copy := holder.*;
    return copy.value;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    a := 42;
    b := "text";
    if through_holder(*a) == 42 && through_holder(*b) == "text" print("PASS %\n", ID); else print("FAIL %: wrong values\n", ID);
}
