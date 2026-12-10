// test: compile_fail("integer_id_with_text_literal.jai:5:54: error[metaprogram-report]: `it.o` is an Orm_Id and `"x"` is text, so they cannot be compared")
#load "../fail_support/models.jai";
U :: struct @table(u) { id: s64; @primary_key }
P :: struct @table(p) { id: s64; @primary_key o: Orm_Id(U); }
main :: () { db: Sqlite_Db; r := select(db, P, #code it.o == "x"); }
