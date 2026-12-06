// test: compile_fail("vector_bad_metric.jai:4:6: error[metaprogram-report]: Bad.embedding: @vector(4,dot): the metric is cos or l2, not dot")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key embedding: [4] float32; @vector(4,dot) }
#run check_model(Bad);
main :: () { }
