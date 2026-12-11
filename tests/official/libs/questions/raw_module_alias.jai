// Question: the same with a constant that stands for the import, `Trial_Alias :: C;`. vst3 and lv2 offer their raw API that way.
#import "Basic";
#import "trial_lib";
take :: (handle: *Trial_Alias.Handle) -> s32 { return handle.value; }
main :: () {
    w: Wrapper;
    w.handle.value = 7;
    print("PASS raw_module_alias: %\n", take(*w.handle));
}
