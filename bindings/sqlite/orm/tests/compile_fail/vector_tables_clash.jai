// test: compile_fail("vector_tables_clash.jai:5:6: error[metaprogram-report]: Worse.b.embedding: b_embedding and b.embedding would both be stored in Worse_b_embedding. Rename one")
#load "../fail_support/models.jai";
B :: struct { embedding: [4] float32; @vector(4,cos) }
Worse :: struct { id: s64; @primary_key b_embedding: [4] float32; @vector(4,l2) b: B; @flatten }
#run check_model(Worse);
main :: () { }
