// test: compile_fail("id_of_composite.jai:5:19: error[call-mismatch]: in call to `id_of`: #modify rejected the arguments to `id_of`: id_of: Pair has a composite key")
#load "../fail_support/models.jai";
Pair :: struct @primary_key(a,b) { a: s64; b: s64; }
main :: () {
    p: Pair; x := id_of(p);
}
