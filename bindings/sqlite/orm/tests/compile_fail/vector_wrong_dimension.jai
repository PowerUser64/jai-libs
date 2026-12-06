// test: compile_fail("vector_wrong_dimension.jai:4:6: error[metaprogram-report]: Bad.embedding: @vector(4,cos) says 4 floats, and the member holds 3")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key embedding: [3] float32; @vector(4,cos) }
#run check_model(Bad);
main :: () { }
