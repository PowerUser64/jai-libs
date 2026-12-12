// test: compile_fail("make_json: `TOP` is 9223372036854775808, which is 2^63 or more")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    value, problem := make_json(TOP);
}
