// test: compile_fail("vector_filter_on_key.jai:4:6: error[metaprogram-report]: Bad.id: the key is already each vector table's rowid, so it needs no @vector_filter")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key @vector_filter embedding: [4] float32; @vector(4,l2) }
#run check_model(Bad);
main :: () { }
