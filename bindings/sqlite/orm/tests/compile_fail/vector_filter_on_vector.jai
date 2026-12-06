// test: compile_fail("vector_filter_on_vector.jai:4:6: error[metaprogram-report]: Bad.embedding: @vector_filter doesn't go with @vector, which stores the member in a table of its own")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key embedding: [4] float32; @vector(4,l2) @vector_filter }
#run check_model(Bad);
main :: () { }
