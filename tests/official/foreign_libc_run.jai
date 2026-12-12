// Question: can #run call a #foreign function from the C library? (Entry 12: "the official interpreter loads
// dynamic libraries"; BUILD_PLAN.md's lock code calls kill and getpid this way.)
#import "Basic";

ID :: "foreign_libc_run";

#if OS == .WINDOWS {
    crt :: #system_library "msvcrt";
} else {
    crt :: #system_library "libc";
}
strlen :: (s: *u8) -> u64 #foreign crt;

#run {
    n := strlen("hello".data);
    if n == 5 print("PASS %\n", ID);
    else print("FAIL %: strlen gave %\n", ID, n);
}

main :: () {}
