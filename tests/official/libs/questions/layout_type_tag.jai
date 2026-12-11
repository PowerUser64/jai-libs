// Question: does `member.type.type == .STRUCT` tell a struct member from others in #run? The layout checks ask it.
#import "Basic";
Inner :: struct { x: int; }
Outer :: struct { inner: Inner; number: int; }
is_struct :: (info: *Type_Info_Struct, index: int) -> bool { value := info.members[index]; return value.type.type == .STRUCT; }
FIRST  :: #run is_struct(type_info(Outer), 0);
SECOND :: #run is_struct(type_info(Outer), 1);
main :: () {
    if FIRST && !SECOND print("PASS layout_type_tag\n");
    else print("FAIL layout_type_tag: % and %, expected true and false\n", FIRST, SECOND);
}
