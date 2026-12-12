// Question: does our own #foreign getenv work inside #run? build.jai checks an offline switch this way at compile
// time (BUILD_PLAN.md: "drop Extensions/Environment for a #foreign getenv"). Prints only a length.
#import "Basic";

ID :: "env_getenv_run";

#if OS == .WINDOWS {
    crt :: #system_library "msvcrt";
} else {
    crt :: #system_library "libc";
}
our_getenv :: (name: *u8) -> *u8 #foreign crt "getenv";

#run {
    value := our_getenv("PATH".data);
    if value && to_string(value).count > 0 print("PASS %\n", ID);
    else print("FAIL %: getenv(PATH) gave nothing inside #run\n", ID);
}

main :: () {}
