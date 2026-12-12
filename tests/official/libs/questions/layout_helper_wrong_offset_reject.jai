// Question: does the raw modules' layout check stop the compile for a struct with a wrong offset? It must, or it checks nothing. `count` is
// at byte 8, and this says 4.
#import "Basic";
Config :: struct { name: *u8 #align 8; count: s32; rate: float32; }
#run check_layout(type_info(Layout_Of(Config)), 16, 8, string.["name", "count", "rate"], int.[0, 4, 12]);
#load "raw_module_helper.jai";
main :: () { print("this must not compile\n"); }
