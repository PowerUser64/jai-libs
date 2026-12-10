// test: compile_fail("text_id_with_integer_literal.jai:5:54: error[metaprogram-report]: `it.o` is an Orm_Id and `7` is an integer, so they cannot be compared")
#load "../fail_support/models.jai";
U :: struct @table(u) { id: string; @primary_key }
P :: struct @table(p) { id: s64; @primary_key o: Orm_Id(U, string); }
main :: () { db: Sqlite_Db; r := select(db, P, #code it.o == 7); }
