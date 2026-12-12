// Question: may a parameter of a #foreign procedure be called `Type`, with another type, or `it`? llvm-faust has seven of the first (DIBuilderCreateReferenceType), git2 two of the second (git_note_iterator_free).
#import "Basic";
libc :: #system_library "libc";
Size :: u64;
trial_memcpy :: (to: *void, from: *void, Type: Size) -> *void #c_call #foreign libc "memcpy";
trial_strlen :: (it: *u8) -> u64 #c_call #foreign libc "strlen";
main :: () {
    text: [4] u8;
    trial_memcpy(text.data, "abc".data, 3);
    print("% foreign_parameter_names: % (3 wanted)\n", ifx trial_strlen(text.data) == 3 then "PASS" else "FAIL", trial_strlen(text.data));
}
