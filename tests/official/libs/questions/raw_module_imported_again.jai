// Question: a library imports its raw module twice in one file, privately as C and publicly under a prefixed name. Are they one
// module, so that a handle made with one passes to the other? sherpa-onnx, ebur128 and blake3 offer their raw API that way.
// (Round 6: importing it from outside, as "library/c", gives a second module with other types.)
#import "Basic";
#import "trial_lib";
take :: (handle: *Trial_C.Handle) -> s32 { return handle.value; }
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_module_imported_again: %\n", take(*w.handle));
}
