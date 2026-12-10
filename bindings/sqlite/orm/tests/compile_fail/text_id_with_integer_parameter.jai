// test: compile_fail("text_id_with_integer_parameter.jai:5:70: error[metaprogram-report]: `n` is a s64, which cannot be compared with `o` (Orm_Id(Target=U, Key=string))")
#load "../fail_support/models.jai";
U :: struct @table(u) { id: string; @primary_key }
P :: struct @table(p) { id: s64; @primary_key o: Orm_Id(U, string); }
main :: () { db: Sqlite_Db; n := 7; r := select(db, P, #code it.o == n); }
