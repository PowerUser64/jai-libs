// Built in a workspace by ws_import_messages.jai: one #import of a module from helpers/modules and one #load.
#import "Basic";
#import "Probe_Params";
#load "loaded.jai";

main :: () { print("%\n", probe_loaded_value()); }
