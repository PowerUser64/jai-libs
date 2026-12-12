// test: compile_fail("Bad.x: initializer is stored as 'ACTIVE' but @default says 'BANNED'")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key x: Status; @as_text @default('BANNED') }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
