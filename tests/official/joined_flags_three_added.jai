// Question: does `if x flags |= cast(u32) E.A | cast(u32) E.B | cast(u32) E.C;` compile? git2's module.jai has that (4460).
#import "Basic";
C :: #import,file "helpers/joined_flags_c.jai";

ID :: "joined_flags_three_added";


main :: () {
    words := cast(u32) get_command_line_arguments().count;   // 1, so that nothing is worked out when compiling
    flags: u32;
    if words == 1 flags |= cast(u32) C.transport_flags.HAS_TEMPO | cast(u32) C.transport_flags.HAS_BEATS | cast(u32) C.transport_flags.HAS_SECONDS;
    if flags == 7 print("PASS %: %\n", ID, flags);
    else           print("FAIL %: %, and 7 is wanted\n", ID, flags);
}
