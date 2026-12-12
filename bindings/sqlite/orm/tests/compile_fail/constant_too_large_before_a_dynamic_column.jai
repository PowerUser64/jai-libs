// test: compile_fail("a column != a constant of 2^63 or more")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    C: Orm_Columns(Holder); q := 0xffff_ffff_ffff_ffff != C.n;
}
