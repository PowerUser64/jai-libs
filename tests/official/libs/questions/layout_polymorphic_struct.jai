// Question: what does type_info give for a polymorphic struct with a byte before its parameter's value? The raw modules' layout checks find a
// struct's alignment that way, since there's no align_of.
#import "Basic";
Config :: struct { name: *u8; count: s32; }
Small :: struct { a, b: u16; }
After_A_Byte :: struct (T: Type) { byte: u8; value: T; }
offset_after_a_byte :: (info: *Type_Info_Struct) -> int { return info.members[1].offset_in_bytes; }
ANSWER :: #run offset_after_a_byte(type_info(After_A_Byte(Config)));
main :: () {
    small := offset_after_a_byte(type_info(After_A_Byte(Small)));
    if ANSWER == 8 && small == 2 print("PASS layout_polymorphic_struct\n");
    else print("FAIL layout_polymorphic_struct: % and %, expected 8 and 2\n", ANSWER, small);
}
