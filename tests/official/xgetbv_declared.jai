// Question: the same with registers declared in the block, `hi: gpr === d;`, and copied with `mov`.
#import "Basic";
X64 :: #import "Machine_X64";

ID :: "xgetbv_declared";

main :: () {
    info := X64.get_cpu_info();
    if !X64.check_feature(info.feature_leaves, .OSXSAVE) { print("INFO %: this machine has no XGETBV\n", ID); return; }
    high, low, index: u32;
    #asm XSAVE {
        hi: gpr === d;
        lo: gpr === a;
        mov.d which: gpr === c, index;
        xgetbv hi, lo, which;
        mov.d high, hi;
        mov.d low, lo;
    }
    // Bit 0, the x87 state, is always on, and SSE's is on in every 64-bit system.
    if (low & 3) == 3 print("PASS %: % %\n", ID, high, low); else print("FAIL %: % %\n", ID, high, low);
}
