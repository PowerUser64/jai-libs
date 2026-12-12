// test: compile_fail("Pair is 8 bytes, and 12 in C")
// The helper for layout checks refuses a wrong size.
#import,dir "../..";
#insert LAYOUT_HELPER;
Pair :: struct { a: u8; b: s32; }
#run check_layout(type_info(Layout_Of(Pair)), 8, 4, string.["a", "b"], int.[0, 4]);   // right
#run check_layout(type_info(Layout_Of(Pair)), 12, 4, string.["a", "b"], int.[0, 4]);
main :: () { }
