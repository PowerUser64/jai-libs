// test: compile_fail("vector_filter_without_vector.jai:4:6: error[metaprogram-report]: Bad.year: @vector_filter copies the column into the model's vector tables, and Bad has no @vector member")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key year: int; @vector_filter }
#run check_model(Bad);
main :: () { }
