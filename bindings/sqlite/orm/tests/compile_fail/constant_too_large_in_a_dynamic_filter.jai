// test: compile_fail("a column < a constant of 2^63 or more, 9223372036854775808")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    C: Orm_Columns(Holder); q := C.n < TOP;
}
