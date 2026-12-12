// test: compile_fail("Pair.b is at byte 4, and at 8 in C")
// The helper for layout checks refuses a wrong offset.
#import,dir "../..";
#insert LAYOUT_HELPER;
Pair :: struct { a: u8; b: s32; }
#run check_layout(type_info(Layout_Of(Pair)), 8, 4, string.["a", "b"], int.[0, 4]);   // right
#run check_layout(type_info(Layout_Of(Pair)), 8, 4, string.["a", "b"], int.[0, 8]);
main :: () { }
