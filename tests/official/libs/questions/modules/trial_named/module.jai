// The same, with the raw module imported by its name on the import path.
#scope_module
C :: #import "trial_named/c";
#scope_export
Wrapper :: struct { handle: C.Handle; }
