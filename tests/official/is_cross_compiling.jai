// Question: does the constant IS_CROSS_COMPILING exist, and what is it in a normal build? (Entry 25, weak evidence.)
// Used by bindings/sqlite/orm/compile_check.jai:82.
#import "Basic";

ID :: "is_cross_compiling";

main :: () { print("INFO %: %\n", ID, IS_CROSS_COMPILING); }
