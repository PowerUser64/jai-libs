// test: compile_fail("vector_filter_reserved_name.jai:4:6: error[metaprogram-report]: Bad.distance: as a column of the vector table, \"distance\" is a name vec1 uses itself. Name it with @column")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key distance: float64; @vector_filter embedding: [4] float32; @vector(4,l2) }
#run check_model(Bad);
main :: () { }
