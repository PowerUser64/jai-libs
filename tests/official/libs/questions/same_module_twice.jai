// Question: are `#import,file "c/module.jai"` inside a module and `#import "trial_lib/c"` outside it one module, so that a
// handle from one passes to the other? The bindings promise that.
#import "Basic";
#import "trial_lib";
Raw :: #import "trial_lib/c";
take :: (handle: *Raw.Handle) -> s32 { return handle.value; }
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS same_module_twice: %\n", take(*w.handle));
}
