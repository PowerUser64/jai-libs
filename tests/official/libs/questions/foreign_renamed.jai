// Question: does `#c_call #foreign lib "c_name"` declare a C function under another name? The raw modules do throughout.
#import "Basic";
libc :: #system_library "libc";
length_of :: (text: *u8) -> u64 #c_call #foreign libc "strlen";
main :: () { print("PASS foreign_renamed: %\n", length_of("seven77")); }
