// test: compile_fail("vector_filter_on_blob.jai:4:6: error[metaprogram-report]: Bad.data: @vector_filter takes a number, bool, string, enum or Orm_Id column, which vec1 can compare during a search, and this is a [] u8")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key data: [] u8; @vector_filter embedding: [4] float32; @vector(4,l2) }
#run check_model(Bad);
main :: () { }
