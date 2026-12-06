// test: compile_fail("vector_with_as_blob.jai:4:6: error[metaprogram-report]: Bad.embedding: @as_blob doesn't go with @vector, which stores the member in a table of its own")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key embedding: [4] float32; @vector(4,cos) @as_blob }
#run check_model(Bad);
main :: () { }
