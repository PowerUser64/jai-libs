// test: compile_fail("insert_id_with_a_db_default_key_without_rowid.jai:4:37: error[call-mismatch]: in call to `insert_id`: #modify rejected the arguments to `insert_id`: insert_id: K.id is made by the database")
#load "../fail_support/models.jai";
K :: struct @table(k) @without_rowid { id: s64; @primary_key @db_default(7) name: string; }
main :: () { db: Sqlite_Db; a, e := insert_id(db, K.{name = "x"}); }
