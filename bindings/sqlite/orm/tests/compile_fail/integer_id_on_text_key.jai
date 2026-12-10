// test: compile_fail("integer_id_on_text_key.jai:5:29: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: P.o: Orm_Id(U) needs an integer key, but U.id is TEXT. Write Orm_Id(U, string)")
#load "../fail_support/models.jai";
U :: struct @table(u) { id: string; @primary_key }
P :: struct @table(p) { id: s64; @primary_key o: Orm_Id(U); }
main :: () { db: Sqlite_Db; create_table(db, P); }
