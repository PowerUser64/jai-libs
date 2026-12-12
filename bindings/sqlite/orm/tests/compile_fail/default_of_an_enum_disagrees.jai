// test: compile_fail("Bad.x: initializer is stored as 0 but @default says 5")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key x: Status; @default(5) }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
