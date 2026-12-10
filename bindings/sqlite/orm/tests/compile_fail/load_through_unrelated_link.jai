// test: compile_fail("load_through_unrelated_link.jai:5:46: error[metaprogram-report]: L has no member of type Orm_Id(S)")
#load "../fail_support/models.jai";
S :: struct @table(s) { id: s64; @primary_key }
L :: struct @table(l) { id: s64; @primary_key }
main :: () { db: Sqlite_Db; x: [] S; r, e := load_through(db, x, L, S); }
