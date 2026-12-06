// test: compile_fail("nearest_not_a_vector.jai:5:28: error[metaprogram-report]: Doc.title is not a @vector member")
#load "../fail_support/models.jai";
Doc :: struct { id: s64; @primary_key title: string; embedding: [4] float32; @vector(4,cos) }
main :: () {
    db: Sqlite_Db; hits := nearest_models(db, Doc, .title, float32.[1, 0, 0, 0]);
}
