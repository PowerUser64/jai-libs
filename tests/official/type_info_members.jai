// Question: does type_info(T) list a struct's members with names, offsets and types? (Entry 31; 133 lines.)
#import "Basic";

ID :: "type_info_members";

Pair :: struct { a: s32; b: float64; }

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    info := type_info(Pair);
    ok := info.members.count == 2
       && info.members[0].name == "a" && info.members[0].type == type_info(s32)
       && info.members[1].name == "b" && info.members[1].offset_in_bytes == 8
       && info.members[1].type.type == .FLOAT;
    if ok print("PASS %\n", ID);
    else print("FAIL %: % members\n", ID, info.members.count);
}
