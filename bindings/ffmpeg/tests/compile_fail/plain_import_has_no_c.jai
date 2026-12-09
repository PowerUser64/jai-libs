// test: compile_fail("plain_import_has_no_c.jai:4:19: error[unknown-identifier]: unknown identifier `C`")
#import "ffmpeg";

main :: () { x := C.avutil_version; }
