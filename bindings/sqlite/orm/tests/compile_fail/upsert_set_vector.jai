// test: compile_fail("upsert_set_vector.jai:5:87: error[metaprogram-report]: Doc.embedding is a @vector member, and only update_where and update_all can set one. upsert writes the vector of the row given")
#load "../fail_support/models.jai";
Doc :: struct { id: s64; @primary_key embedding: [4] float32; @vector(4,cos) }
main :: () {
    db: Sqlite_Db; v: [4] float32; row := upsert(db, Doc.{}, #code it.id, set = #code it.embedding = v);
}
