// Question: does #type,distinct make a separate type that converts with cast? (Entry 20; 8 lines.)
#import "Basic";

ID :: "type_distinct";

Meters :: #type,distinct float;

double_it :: (m: Meters) -> Meters { return cast(Meters)(cast(float) m * 2); }

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    m := cast(Meters) 1.5;
    if cast(float) double_it(m) == 3.0 print("PASS %\n", ID);
    else print("FAIL %: wrong value\n", ID);
}
