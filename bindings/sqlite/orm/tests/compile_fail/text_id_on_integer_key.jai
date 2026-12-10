// test: compile_fail("text_id_on_integer_key.jai:5:29: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: P.o: Orm_Id(U, string) needs a text key, but U.id is INTEGER")
#load "../fail_support/models.jai";
U :: struct @table(u) { id: s64; @primary_key }
P :: struct @table(p) { id: s64; @primary_key o: Orm_Id(U, string); }
main :: () { db: Sqlite_Db; create_table(db, P); }
