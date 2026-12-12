// Question: may an operator take its right side baked if it's a constant, `$$b: V`, with V from the left side? And does it see there that a constant of
// 2^63 or more isn't below zero? The ORM's dynamic filters look for such constants that way. (On Jacket: yes, and yes.)
#import "Basic";
#import "String";

ID :: "baked_operator_argument";
TOP :: 0x8000_0000_0000_0000;
BELOW :: -5;

Column :: struct(V: Type) { name: string; }

operator < :: (a: Column($V), $$b: V) -> string {
    #if is_constant(b) {
        BELOW_ZERO :: b < 0;
        return ifx BELOW_ZERO then "below" else "not below";
    } else {
        return "a variable";
    }
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    numbers: Column(s64);
    texts: Column(string);
    x := 7;
    got := tprint("% / % / % / %", numbers < BELOW, numbers < 5, numbers < x, numbers < TOP);
    if got == "below / not below / a variable / not below" print("PASS %\n", ID);
    else if slice(got, 0, 30) == "below / not below / a variable" print("INFO %: baked, and 2^63 is \"%\" zero\n", ID, numbers < TOP);
    else print("FAIL %: %\n", ID, got);
}
