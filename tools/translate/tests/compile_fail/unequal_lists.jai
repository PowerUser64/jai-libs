// test: compile_fail("Pair: 2 members and 1 offsets")
// The helper for layout checks refuses a member without an offset.
#import,dir "../..";
#insert LAYOUT_HELPER;
Pair :: struct { a: u8; b: s32; }
#run check_layout(type_info(Layout_Of(Pair)), 8, 4, string.["a", "b"], int.[0, 4]);   // right
#run check_layout(type_info(Layout_Of(Pair)), 8, 4, string.["a", "b"], int.[0]);
main :: () { }
