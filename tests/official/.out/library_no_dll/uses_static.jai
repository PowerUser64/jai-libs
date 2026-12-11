#import "Basic";
probe_static :: #library,no_dll "libprobe_static";
probe_add :: (a: s32, b: s32) -> s32 #foreign probe_static;
main :: () { print("%", probe_add(40, 2)); }
