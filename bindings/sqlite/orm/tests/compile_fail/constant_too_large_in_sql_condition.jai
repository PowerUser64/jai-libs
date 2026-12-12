// test: compile_fail("sql_condition: `TOP` is 9223372036854775808")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    q := sql_condition(Holder, "n = ? or n = ?", i, TOP);
}
