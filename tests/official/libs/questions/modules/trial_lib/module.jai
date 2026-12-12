// A library laid out as the bindings are: its raw module is private as C, and offered to users under a prefixed name.
#scope_module
C :: #import,file "c/module.jai";
#scope_export
Trial_C :: #import,file "c/module.jai";  // imported again
Trial_Alias :: C;                        // the same constant under another name
Wrapper :: struct { handle: C.Handle; }
