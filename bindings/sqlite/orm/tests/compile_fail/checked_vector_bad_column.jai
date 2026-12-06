// test: skip_on(.WINDOWS, reason = "no compile-time SQLite on Windows yet") skip_on(mode = .CHECK, reason = "a macro-level check is skipped when cross-compiling") compile_fail("checked_vector_bad_column.jai:9:25: error[metaprogram-report]: no such column: vectr")
// SQL on a model's vector table is checked like any other, which needs vec1 in the compile-time SQLite: without it,
// this would compile, with a warning that the check was skipped.
#load "../fail_support/models.jai";
Doc :: struct @table(docs) { id: s64; @primary_key title: string; embedding: [4] float32; @vector(4,cos) }
SCHEMA :: Type.[Doc];
Row :: struct { id: s64; dist: float64; }
main :: () {
    db: Sqlite_Db; r := fetch_checked(db, SCHEMA, Row, "select rowid as id, distance as dist from docs_embedding(?, 5) where vectr is not null", float32.[1, 0, 0, 0]);
}
