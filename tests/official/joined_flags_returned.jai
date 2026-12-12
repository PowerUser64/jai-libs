// Question: does `return cast(u32) F.A | cast(u32) F.B | ...` compile, where F is the enum by another name? Round 10 stopped at such a line in audio-plugin's vst3/module.jai:1051.
#import "Basic";
C :: #import,file "helpers/joined_flags_c.jai";

ID :: "joined_flags_returned";

requirements := (this: *void) -> u32 #c_call {
    F :: C.transport_flags;
    return cast(u32) F.HAS_TEMPO | cast(u32) F.HAS_BEATS | cast(u32) F.HAS_SECONDS;
};

main :: () {
    words := cast(u32) get_command_line_arguments().count;   // 1, so that nothing is worked out when compiling
    flags := requirements(null) * words;
    if flags == 7 print("PASS %: %\n", ID, flags);
    else           print("FAIL %: %, and 7 is wanted\n", ID, flags);
}
