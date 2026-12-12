// A library that imports its raw module with `#import,dir "c"`, relative to its own file, with the scope directives as the bindings have them.

#scope_module
C :: #import,dir "c";
#scope_export

Wrapper :: struct { handle: C.Handle; }
value_of :: (w: *Wrapper) -> s32 { return C.read(*w.handle); }
