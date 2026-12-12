// Question: does `(cast(u32) E.A) | (cast(u32) E.B)` compile? It would be the smaller change, if the joined form is refused because the cast takes in what follows.
#import "Basic";
C :: #import,file "helpers/joined_flags_c.jai";

ID :: "joined_flags_in_parentheses";


main :: () {
    words := cast(u32) get_command_line_arguments().count;   // 1, so that nothing is worked out when compiling
    flags := ((cast(u32) C.transport_flags.HAS_TEMPO) | (cast(u32) C.transport_flags.HAS_BEATS)) * words;
    if flags == 3 print("PASS %: %\n", ID, flags);
    else           print("FAIL %: %, and 3 is wanted\n", ID, flags);
}
