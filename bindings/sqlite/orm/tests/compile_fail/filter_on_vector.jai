// test: compile_fail("filter_on_vector.jai:5:66: error[metaprogram-report]: Doc.embedding is a @vector member, kept in a vec1 table of its own, so a filter can't compare it. Search it with nearest_models")
#load "../fail_support/models.jai";
Doc :: struct { id: s64; @primary_key embedding: [4] float32; @vector(4,cos) }
main :: () {
    db: Sqlite_Db; v: [4] float32; rows := select(db, Doc, #code it.embedding == v);
}
