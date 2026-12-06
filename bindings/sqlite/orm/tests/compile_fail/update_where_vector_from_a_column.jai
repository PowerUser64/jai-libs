// test: compile_fail("update_where_vector_from_a_column.jai:5:68: error[metaprogram-report]: Doc.embedding can only be set to a value from your code, a [4] float32")
#load "../fail_support/models.jai";
Doc :: struct { id: s64; @primary_key embedding: [4] float32; @vector(4,cos) other: [4] float32; @vector(4,cos) }
main :: () {
    db: Sqlite_Db; n := update_where(db, Doc, #code it.embedding = it.other, #code it.id == 1);
}
