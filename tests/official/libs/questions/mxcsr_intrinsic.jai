// Question: the same as mxcsr_asm.jai with the compiler backend's own names for the two instructions, as on Jacket?
#import "Basic";
store :: (p: *u32) #intrinsic "llvm.x86.sse.stmxcsr";
load  :: (p: *u32) #intrinsic "llvm.x86.sse.ldmxcsr";
main :: () {
    before: u32;
    store(*before);
    flushing := before | 0x8040;
    tiny_bits: u32 = 0x0000_1000;
    tiny := (cast(*float) *tiny_bits).*;
    kept := tiny * 0.5;
    load(*flushing);
    during: u32;
    store(*during);
    flushed := tiny * 0.5;
    load(*before);
    after: u32;
    store(*after);
    ok := (before & 0x1F80) == 0x1F80 && (during & 0x8040) == 0x8040 && (after & 0x8040) == 0 && kept != 0 && flushed == 0;
    if ok print("PASS mxcsr_intrinsic\n");
    else print("FAIL mxcsr_intrinsic: before %, during %, after %; half a denormal is zero: before %, during %\n",
        formatInt(before, base = 16), formatInt(during, base = 16), formatInt(after, base = 16), kept == 0, flushed == 0);
}
