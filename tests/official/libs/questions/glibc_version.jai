// Which glibc does this machine run? The sherpa-onnx archive was built on one system and is linked on another.
#import "Basic";
libc :: #system_library "libc";
gnu_get_libc_version :: () -> *u8 #foreign libc;
main :: () { print("INFO glibc_version: %\n", to_string(gnu_get_libc_version())); }
