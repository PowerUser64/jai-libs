// test: compile_fail("vector_filter_with_argument.jai:4:6: error[metaprogram-report]: Bad.year: @vector_filter takes nothing: every vector table of the model gets a copy of the column")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key year: int; @vector_filter(embedding) embedding: [4] float32; @vector(4,l2) }
#run check_model(Bad);
main :: () { }
