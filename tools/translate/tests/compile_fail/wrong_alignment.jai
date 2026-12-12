// test: compile_fail("Pair is aligned to 4 bytes, and to 8 in C")
// The helper for layout checks refuses a wrong alignment.
#import,dir "../..";
#insert LAYOUT_HELPER;
Pair :: struct { a: u8; b: s32; }
#run check_layout(type_info(Layout_Of(Pair)), 8, 4, string.["a", "b"], int.[0, 4]);   // right
#run check_layout(type_info(Layout_Of(Pair)), 8, 8, string.["a", "b"], int.[0, 4]);
main :: () { }
