// Question: how does a `*Type_Info` become a `Type`, to print its name or to compare it? `cast(Type) info` works on Jacket only (round 6:
// "Invalid cast."). This reads the pointer's own bytes as a Type.
#import "Basic";

ID :: "type_from_type_info";

Thing :: struct { x: int; }

main :: () {
    info := cast(*Type_Info) type_info(Thing);
    t := (cast(*Type) *info).*;
    text := tprint("%", t);
    if t == Thing && text == "Thing" print("PASS %: equal to the type, and prints as its name\n", ID);
    else print("FAIL %: equal: %, prints as \"%\"\n", ID, t == Thing, text);
}
