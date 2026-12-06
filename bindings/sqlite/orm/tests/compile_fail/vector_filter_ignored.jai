// test: compile_fail("vector_filter_ignored.jai:4:6: error[metaprogram-report]: Bad.year: @vector_filter copies a stored column, and this one is @ignore")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key year: int; @vector_filter @ignore embedding: [4] float32; @vector(4,l2) }
#run check_model(Bad);
main :: () { }
