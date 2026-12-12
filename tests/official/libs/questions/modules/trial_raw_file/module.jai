// A library that imports its raw module by file, as every binding does today, with the scope directives as the bindings have them.

#scope_module
C :: #import,file "c/module.jai";
#scope_export

Wrapper :: struct { handle: C.Handle; }
value_of :: (w: *Wrapper) -> s32 { return C.read(*w.handle); }
