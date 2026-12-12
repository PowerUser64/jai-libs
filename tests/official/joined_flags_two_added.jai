// Question: does `if x flags |= cast(u32) E.A | cast(u32) E.B;` compile? git2's module.jai has that (1690, 4459).
#import "Basic";
C :: #import,file "helpers/joined_flags_c.jai";

ID :: "joined_flags_two_added";


main :: () {
    words := cast(u32) get_command_line_arguments().count;   // 1, so that nothing is worked out when compiling
    flags: u32;
    if words == 1 flags |= cast(u32) C.transport_flags.HAS_TEMPO | cast(u32) C.transport_flags.HAS_BEATS;
    if flags == 3 print("PASS %: %\n", ID, flags);
    else           print("FAIL %: %, and 3 is wanted\n", ID, flags);
}
