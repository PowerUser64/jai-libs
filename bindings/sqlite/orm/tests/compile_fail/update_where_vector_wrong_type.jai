// test: compile_fail("update_where_vector_wrong_type.jai:5:84: error[metaprogram-report]: `v` is a [4] float64, and Doc.embedding is a [4] float32")
#load "../fail_support/models.jai";
Doc :: struct { id: s64; @primary_key embedding: [4] float32; @vector(4,cos) }
main :: () {
    db: Sqlite_Db; v: [4] float64; n := update_where(db, Doc, #code it.embedding = v, #code it.id == 1);
}
