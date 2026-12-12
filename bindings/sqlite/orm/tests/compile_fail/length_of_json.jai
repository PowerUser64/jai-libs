// test: compile_fail("For an array's count, use sql(\"json_array_length(%(it.list))\")")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    n, err := count(db, Holder, #code length(it.list) > 3);
}
