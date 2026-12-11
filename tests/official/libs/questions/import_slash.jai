// Question: does `#import "Trial_Outer/Inner"` find <import folder>/Trial_Outer/Inner/module.jai? Every binding's raw C API is
// reached that way: `#import "sherpa-onnx/c"`.
#import "Basic";
Inner :: #import "Trial_Outer/Inner";
main :: () { print("PASS import_slash: %\n", Inner.inner_value); }
