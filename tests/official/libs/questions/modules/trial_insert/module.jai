// For insert_load.jai.
load_line :: () -> string { return tprint("TRIAL_TYPE :: Thing;\n#load \"%loaded.jai\";\n", #filepath); }
half_of :: (value: s32) -> s32 { return value / 2; }
#scope_module
#import "Basic";
