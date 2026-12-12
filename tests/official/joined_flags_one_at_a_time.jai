// Question: does `flags := cast(u32) E.A; flags |= cast(u32) E.B;` compile? audio-plugin has it now in place of the joined form: a control.
#import "Basic";
C :: #import,file "helpers/joined_flags_c.jai";

ID :: "joined_flags_one_at_a_time";


main :: () {
    words := cast(u32) get_command_line_arguments().count;   // 1, so that nothing is worked out when compiling
    flags := cast(u32) C.transport_flags.HAS_TEMPO;
    if words == 1 flags |= cast(u32) C.transport_flags.HAS_BEATS;
    if flags == 3 print("PASS %: %\n", ID, flags);
    else           print("FAIL %: %, and 3 is wanted\n", ID, flags);
}
