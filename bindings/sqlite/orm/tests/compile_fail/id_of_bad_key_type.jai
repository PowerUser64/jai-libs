// test: compile_fail("id_of_bad_key_type.jai:5:29: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: P.o: Orm_Id(Target=U, Key=float64) has no SQL form")
#load "../fail_support/models.jai";
U :: struct @table(u) { id: s64; @primary_key }
P :: struct @table(p) { id: s64; @primary_key o: Orm_Id(U, float64); }
main :: () { db: Sqlite_Db; create_table(db, P); }
