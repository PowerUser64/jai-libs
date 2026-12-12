// test: compile_fail("Bad.x: use @default or @db_default, not both")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key x: int; @default @db_default(5)
 }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
