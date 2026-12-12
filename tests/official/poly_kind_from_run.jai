// Question: can a polymorphic procedure choose its body by a constant enum that `#run` worked out from type info, and use a type that `#run` took
// out of type info? The ORM reads and writes every value that way.
#import "Basic";

ID :: "poly_kind_from_run";

Kind :: enum u8 { OTHER; NUMBER; LIST; }

kind_of :: (t: *Type_Info) -> Kind {
    if t.type == .INTEGER return .NUMBER;
    if t.type == .ARRAY   return .LIST;
    return .OTHER;
}

item_type :: (t: *Type_Info) -> Type {
    array := cast(*Type_Info_Array) t;
    return (cast(*Type) *array.element_type).*;
}

describe :: (p: *$T) -> int {
    KIND :: #run kind_of(type_info(T));
    #if KIND == .NUMBER {
        return cast(int) p.*;
    } else #if KIND == .LIST {
        Item :: #run item_type(type_info(T));
        items := cast(*Item) p;
        sum := 0;
        for 0..p.count - 1 sum += describe(items + it);
        return sum;
    } else {
        return -1;
    }
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    numbers: [3] u16 = .[1, 2, 3];
    flag := true;
    a, b := describe(*numbers), describe(*flag);
    if a == 6 && b == -1 print("PASS %\n", ID); else print("FAIL %: % and %\n", ID, a, b);
}
