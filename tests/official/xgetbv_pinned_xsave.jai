// Question: does `#asm XSAVE { high === d; low === a; index === c; xgetbv high, low, index; }` work, with variables of the procedure? faust/target.jai has it.
#import "Basic";
X64 :: #import "Machine_X64";

ID :: "xgetbv_pinned_xsave";

main :: () {
    info := X64.get_cpu_info();
    if !X64.check_feature(info.feature_leaves, .OSXSAVE) { print("INFO %: this machine has no XGETBV\n", ID); return; }
    high, low, index: u32;
    #asm XSAVE { high === d; low === a; index === c; xgetbv high, low, index; }
    // Bit 0, the x87 state, is always on, and SSE's is on in every 64-bit system.
    if (low & 3) == 3 print("PASS %: % %\n", ID, high, low); else print("FAIL %: % %\n", ID, high, low);
}
