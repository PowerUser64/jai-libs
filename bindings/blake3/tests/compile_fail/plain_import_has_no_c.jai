// test: compile_fail("plain_import_has_no_c.jai:4:19: error[unknown-identifier]: unknown identifier `C`")
#import "blake3";

main :: () { x := C.VERSION_STRING; }
