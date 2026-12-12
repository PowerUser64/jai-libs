// test: compile_fail("Bad.x: @default takes the initializer, and this one is empty")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key x: Orm_Nullable(int); @default
 }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
