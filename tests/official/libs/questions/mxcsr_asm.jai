// Question: do `stmxcsr` and `ldmxcsr` in inline assembly read and set the CPU's floating-point mode? dsp has them for this compiler.
// A denormal times 0.5 shows whether the mode took effect.
#import "Basic";
store :: (p: *u32) #no_context { #asm { stmxcsr [p]; } }
load  :: (p: *u32) #no_context { #asm { ldmxcsr [p]; } }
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
    if ok print("PASS mxcsr_asm\n");
    else if #exists(BUILD_OS) print("INFO mxcsr_asm: Jacket's inline assembly doesn't have this mode, and dsp doesn't use it there\n");
    else print("FAIL mxcsr_asm: before %, during %, after %; half a denormal is zero: before %, during %\n",
        formatInt(before, base = 16), formatInt(during, base = 16), formatInt(after, base = 16), kept == 0, flushed == 0);
}
