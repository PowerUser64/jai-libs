// Question: does the raw modules' layout check accept a struct that is laid out as it says? (run_libs.jai puts the helper itself, cut from a
// raw module, in raw_module_helper.jai beside this.)
#import "Basic";
Config :: struct { name: *u8 #align 8; count: s32; rate: float32; }
#run check_layout(type_info(Layout_Of(Config)), 16, 8, string.["name", "count", "rate"], int.[0, 8, 12]);
#load "raw_module_helper.jai";
main :: () { print("PASS layout_helper\n"); }
