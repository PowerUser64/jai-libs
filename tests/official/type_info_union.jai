// Question: does Type_Info_Struct say that a type is a union, as textual_flags & .UNION?
#import "Basic";

ID :: "type_info_union";

Either :: union { a: int; b: float; }
Both :: struct { a: int; b: float; }

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    union_says  := (type_info(Either).textual_flags & .UNION) != 0;
    struct_says := (type_info(Both).textual_flags & .UNION) != 0;
    if union_says && !struct_says print("PASS %\n", ID); else print("FAIL %: the union says %, the struct %\n", ID, union_says, struct_says);
}
