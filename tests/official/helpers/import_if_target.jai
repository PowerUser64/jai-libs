// Built in a workspace by ws_import_if_branch.jai: Probe_Dir is imported only in a branch that is never compiled.
#import "Basic";

#if false {
    #import "Probe_Dir";
}
#if true {
    #import "Probe_Params";
}

main :: () {}
