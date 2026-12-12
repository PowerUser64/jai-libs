// Question: a library and its user both import the raw module by its name, "trial_named/c". Are they one module then? That would
// let users keep writing `#import "library/c"`, but only where the library is on the import path under its own name.
#import "Basic";
#import "trial_named";
Raw :: #import "trial_named/c";
take :: (handle: *Raw.Handle) -> s32 { return handle.value; }
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_module_by_name: %\n", take(*w.handle));
}
