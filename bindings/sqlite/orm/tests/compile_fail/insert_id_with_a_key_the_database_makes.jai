// test: compile_fail("insert_id_with_a_key_the_database_makes.jai:4:37: error[call-mismatch]: in call to `insert_id`: #modify rejected the arguments to `insert_id`: insert_id: K.id is made by the database, so this call has no key to return. Use insert, which reads the stored row back")
#load "../fail_support/models.jai";
K :: struct @table(k) { id: string; @primary_key @db_default(hex(randomblob(8))) name: string; }
main :: () { db: Sqlite_Db; a, e := insert_id(db, K.{name = "x"}); }
