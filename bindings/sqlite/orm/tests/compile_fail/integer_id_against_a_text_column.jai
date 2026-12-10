// test: compile_fail("integer_id_against_a_text_column.jai:5:83: error[metaprogram-report]: `x` is a Orm_Id(Target=P), which cannot be compared with `id` (string)")
#load "../fail_support/models.jai";
U :: struct @table(u) { id: string; @primary_key }
P :: struct @table(p) { id: s64; @primary_key }
main :: () { db: Sqlite_Db; x := Orm_Id(P).{1}; r := select(db, U, #code it.id == x); }
