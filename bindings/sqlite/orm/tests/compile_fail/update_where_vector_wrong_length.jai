// test: compile_fail("update_where_vector_wrong_length.jai:5:68: error[metaprogram-report]: `float32.[1, 2, 3]` holds 3 floats, and Doc.embedding holds 4")
#load "../fail_support/models.jai";
Doc :: struct { id: s64; @primary_key embedding: [4] float32; @vector(4,cos) }
main :: () {
    db: Sqlite_Db; n := update_where(db, Doc, #code it.embedding = float32.[1, 2, 3], #code it.id == 1);
}
