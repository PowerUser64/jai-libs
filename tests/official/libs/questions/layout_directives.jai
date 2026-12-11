// Question: do `#align` on a struct's fields, offset_of with the field's name as a string, and align_of work as the generated
// raw modules use them? Their layout checks, taken from a C compiler, are written this way.
#import "Basic";
Config :: struct {
    model: *u8 #align 8;
    count: s32;
    rate: float32;
    name: *u8;
}
#assert(size_of(Config) == 24);
#assert(align_of(Config) == 8);
#assert(offset_of(Config, "rate") == 12);
#assert(offset_of(Config, "name") == 16);
main :: () { print("PASS layout_directives\n"); }
