// A library that imports its raw module by file on Jacket and by name elsewhere, with `#if #exists(BUILD_OS)`, with the scope directives as the bindings have them.

#scope_module
#if #exists(BUILD_OS) C :: #import,file "c/module.jai";
else C :: #import "trial_raw_compiler/c";
#scope_export

Wrapper :: struct { handle: C.Handle; }
value_of :: (w: *Wrapper) -> s32 { return C.read(*w.handle); }
