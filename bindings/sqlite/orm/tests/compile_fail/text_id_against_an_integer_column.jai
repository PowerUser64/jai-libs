// test: compile_fail("text_id_against_an_integer_column.jai:5:93: error[metaprogram-report]: `x` is a Orm_Id(Target=U, Key=string), which cannot be compared with `id` (s64)")
#load "../fail_support/models.jai";
U :: struct @table(u) { id: string; @primary_key }
P :: struct @table(p) { id: s64; @primary_key }
main :: () { db: Sqlite_Db; x := Orm_Id(U, string).{"a"}; r := select(db, P, #code it.id == x); }
