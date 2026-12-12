// Question: can a #c_call procedure use atomics without pushing a context? audio-plugin's calls from an audio thread do.
#import "Basic";
#import "Atomics";
value: u64;
flag: u32;
count: s32;
call :: (v: u64) -> u64 #c_call {
    atomic_store(*value, v);
    atomic_store(*flag, 1);
    was := atomic_exchange(*flag, 0);
    done, found := compare_and_swap(*count, 0, 7);
    if !done || was != 1 return 0;
    return atomic_load(*value) + cast(u64) found;
}
main :: () {
    if call(42) == 42 && count == 7 && flag == 0 print("PASS atomics_without_context\n");
    else print("FAIL atomics_without_context: count %, flag %\n", count, flag);
}
