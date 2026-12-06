// test: compile_fail("vector_text_key.jai:4:6: error[metaprogram-report]: Bad.embedding: @vector needs the model to have an integer @primary_key, which its vector table uses as its rowid")
#load "../fail_support/models.jai";
Bad :: struct { code: string; @primary_key embedding: [4] float32; @vector(4,l2) }
#run check_model(Bad);
main :: () { }
