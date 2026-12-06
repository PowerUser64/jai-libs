// test: compile_fail("vector_in_flatten_needs_its_path.jai:6:28: error[metaprogram-report]: Doc.embedding is not a @vector member. Did you mean #code it.meta.embedding? A member inside a @flatten struct is named by its path")
#load "../fail_support/models.jai";
Meta :: struct { embedding: [4] float32; @vector(4,l2) }
Doc :: struct { id: s64; @primary_key meta: Meta; @flatten }
main :: () {
    db: Sqlite_Db; hits := nearest_models(db, Doc, .embedding, float32.[1, 0, 0, 0]);
}
