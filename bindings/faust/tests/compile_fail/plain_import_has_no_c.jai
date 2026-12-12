// test: compile_fail("unknown identifier `C`")
// The raw module is for who asks for it: see ../programs/raw_module_beside_it.jai.
#import "faust";
main :: () { x := C.FAUSTVERSION; }
