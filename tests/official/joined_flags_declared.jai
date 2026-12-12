// Question: does `flags := cast(u32) E.A | cast(u32) E.B | ...` compile, with members of an enum? Round 10 stopped at such a line in audio-plugin's host/module.jai:434.
#import "Basic";
C :: #import,file "helpers/joined_flags_c.jai";

ID :: "joined_flags_declared";


main :: () {
    words := cast(u32) get_command_line_arguments().count;   // 1, so that nothing is worked out when compiling
    flags := cast(u32) C.transport_flags.TRANSPORT_HAS_TEMPO | cast(u32) C.transport_flags.TRANSPORT_HAS_BEATS | cast(u32) C.transport_flags.TRANSPORT_HAS_SECONDS | cast(u32) C.transport_flags.TRANSPORT_HAS_TIME_SIGNATURE;
    flags *= words;
    if flags == 15 print("PASS %: %\n", ID, flags);
    else           print("FAIL %: %, and 15 is wanted\n", ID, flags);
}
