// Question: can a polymorphic procedure whose body comes from `#insert #run` call itself for a struct that holds an array of itself?
// The JSON code reads and writes every type that way. It also passes a constant bool along.
#import "Basic";

ID :: "poly_recursive_insert";

Node :: struct { value: int; kids: [] Node; }

total :: (p: *$T, $double: bool) -> int {
    INFO :: #run cast(*Type_Info) T;
    #if INFO.type == .STRUCT {
        sum := 0;
        #insert #run -> string {
            b: String_Builder;
            for type_info(T).members print_to_builder(*b, "sum += total(*p.%, %);\n", it.name, double);
            return builder_to_string(*b);
        };
        return sum;
    } else #if INFO.type == .ARRAY {
        sum := 0;
        for * p.* sum += total(it, double);
        return sum;
    } else {
        #if double return p.* * 2; else return p.*;
    }
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    leaves := Node.[.{value = 3}, .{value = 4}];
    root := Node.{value = 5, kids = leaves};
    once, twice := total(*root, false), total(*root, true);
    if once == 12 && twice == 24 print("PASS %\n", ID); else print("FAIL %: % and %\n", ID, once, twice);
}
