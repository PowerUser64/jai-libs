// test: compile_fail("vector_no_metric.jai:4:6: error[metaprogram-report]: Bad.embedding: write @vector(4,cos) or @vector(4,l2), with the length and the metric, and optionally flat or none after them")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key embedding: [4] float32; @vector(4) }
#run check_model(Bad);
main :: () { }
