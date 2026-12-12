// test: compile_fail("Pair has 0 members named c, not one")
// The helper for layout checks refuses a name that isn't a member.
#import,dir "../..";
#insert LAYOUT_HELPER;
Pair :: struct { a: u8; b: s32; }
#run check_layout(type_info(Layout_Of(Pair)), 8, 4, string.["a", "b"], int.[0, 4]);   // right
#run check_layout(type_info(Layout_Of(Pair)), 8, 4, string.["a", "c"], int.[0, 4]);
main :: () { }
