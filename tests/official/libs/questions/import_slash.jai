// Question: does `#import "Trial_Outer/Inner"` find <import folder>/Trial_Outer/Inner/module.jai?
#import "Basic";
Inner :: #import "Trial_Outer/Inner";
main :: () { print("PASS import_slash: %\n", Inner.inner_value); }
