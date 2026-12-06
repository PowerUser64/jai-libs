// test: compile_fail("vector_slice.jai:4:6: error[metaprogram-report]: Bad.embedding: @vector needs a [N] float32, and this is a [] float32")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key embedding: [] float32; @vector(4,cos) }
#run check_model(Bad);
main :: () { }
