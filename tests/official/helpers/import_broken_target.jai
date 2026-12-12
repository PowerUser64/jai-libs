// Built in a workspace by ws_import_failed_compile.jai: it imports and loads, then fails to type-check.
#import "Basic";
#import "Probe_Params";
#load "loaded.jai";

main :: () { x: int = "not an int"; }
