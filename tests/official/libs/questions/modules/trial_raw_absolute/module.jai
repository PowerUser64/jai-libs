// A library that imports its raw module with `#import,dir` and an absolute path made from #filepath, with the scope directives as the bindings have them.
#scope_file
#import "Basic";
#scope_export

#scope_module
#insert #run tprint("C :: #import,dir \"%c\";", #filepath);
#scope_export

Wrapper :: struct { handle: C.Handle; }
value_of :: (w: *Wrapper) -> s32 { return C.read(*w.handle); }
