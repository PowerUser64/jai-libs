// test: compile_fail("find_integer_id_on_text_key.jai:5:40: error[call-no-overload-matches-arguments]: no overload of `find` matches these arguments")
#load "../fail_support/models.jai";
U :: struct @table(u) { id: string; @primary_key }
W :: struct @table(w) { id: s64; @primary_key }
main :: () { db: Sqlite_Db; a, f, e := find(db, U, Orm_Id(U).{1}); }
