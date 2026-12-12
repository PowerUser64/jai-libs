// A library that imports its raw module by name if the import path holds it, and by file otherwise, with the scope directives as the bindings have them.
#scope_file
#import "Basic";
#import "Compiler";
#import "File_Utilities";
raw_is_on_the_import_path :: (name: string) -> bool {
    for get_build_options().import_path if file_exists(tprint("%/%/module.jai", it, name)) return true;
    return false;
}
#scope_export

#scope_module
#if #run raw_is_on_the_import_path("trial_raw_find/c") C :: #import "trial_raw_find/c";
else C :: #import,file "c/module.jai";
#scope_export

Wrapper :: struct { handle: C.Handle; }
value_of :: (w: *Wrapper) -> s32 { return C.read(*w.handle); }
