// A library that imports its raw module by name, with the scope directives as the bindings have them.

#scope_module
C :: #import "trial_raw_name/c";
#scope_export

Wrapper :: struct { handle: C.Handle; }
value_of :: (w: *Wrapper) -> s32 { return C.read(*w.handle); }
