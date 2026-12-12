// Question: which comes first in `cast(u64)a << 9`, the cast or the shift? On Jacket the shift does, in a's own type, and bits are lost. uniform's
// upstream has two of these (compile.jai:492-493), so its character classes may be right on this compiler and wrong on Jacket.
#import "Basic";

ID :: "cast_before_shift";

main :: () {
    a: u8 = 0x81;
    loose := cast(u64)a << 9;
    tight := (cast(u64) a) << 9;
    if tight != 0x10200 print("FAIL %: with parentheses it's %\n", ID, tight);
    else if loose == tight print("INFO %: the cast comes first\n", ID);
    else print("INFO %: the shift comes first, giving %\n", ID, loose);
}
