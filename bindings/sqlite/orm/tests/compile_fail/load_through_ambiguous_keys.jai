// test: compile_fail("load_through_ambiguous_keys.jai:5:46: error[metaprogram-report]: L has more than one Orm_Id(S): a and b. Say which with #code it.a")
#load "../fail_support/models.jai";
S :: struct @table(s) { id: s64; @primary_key }
L :: struct @table(l) @primary_key(a,b) { a: Orm_Id(S); b: Orm_Id(S); }
main :: () { db: Sqlite_Db; x: [] S; r, e := load_through(db, x, L, S); }
