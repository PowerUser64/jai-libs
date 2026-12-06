// test: compile_fail("vector_not_float32.jai:4:6: error[metaprogram-report]: Bad.embedding: @vector needs a [N] float32, and this is a [4] float64")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key embedding: [4] float64; @vector(4,cos) }
#run check_model(Bad);
main :: () { }
