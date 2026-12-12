// test: compile_fail("Bad.x: initializer is -14182941000 in milliseconds since 1970, as `insert` stores it, but @default says 0. For 1970, write `= APOLLO_TIME_FOR_JAN_1_1970`")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key x: Apollo_Time; @default(0) }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
