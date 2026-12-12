// test: compile_fail("is 18446744073709551615, which is 2^63 or more, and a constant without a type gets here as the s64 -1")
#load "../fail_support/stored.jai";
main :: () {
    db: Sqlite_Db; x: float32 = 0.1; wide: float64 = 0.1; i := 5;
    err := delete_by_id(db, Holder, 0xffff_ffff_ffff_ffff);
}
