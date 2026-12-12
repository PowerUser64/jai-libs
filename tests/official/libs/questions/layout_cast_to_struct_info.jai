// Question: does `cast(*Type_Info_Struct) member.type` give the member's own struct, with its name, size and members, in #run?
#import "Basic";
Inner :: struct { x: int; y: s32; }
Outer :: struct { inner: Inner; }
describe :: (outer: *Type_Info_Struct) -> string {
    info := cast(*Type_Info_Struct) outer.members[0].type;
    return tprint("% % % %", info.name, info.runtime_size, info.members.count, info.members[1].offset_in_bytes);
}
TEXT :: #run describe(type_info(Outer));
main :: () {
    if TEXT == "Inner 16 2 8" print("PASS layout_cast_to_struct_info\n");
    else print("FAIL layout_cast_to_struct_info: \"%\"\n", TEXT);
}
