// test: compile_fail("update_where_vector_compound.jai:5:69: error[metaprogram-report]: Doc.embedding is a vector: set it with =")
#load "../fail_support/models.jai";
Doc :: struct { id: s64; @primary_key embedding: [4] float32; @vector(4,cos) }
main :: () {
    db: Sqlite_Db; v: [4] float32; n := update_where(db, Doc, #code it.embedding += v, #code it.id == 1);
}
