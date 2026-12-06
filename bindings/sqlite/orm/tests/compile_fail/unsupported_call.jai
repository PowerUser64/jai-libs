// test: compile_fail("unsupported_call.jai:5:51: error[metaprogram-report]: `foo(it.age)` has no SQL form here")
#load "../fail_support/models.jai";
foo :: (x: int) -> int { return x; }
main :: () {
    db: Sqlite_Db; rows := select(db, User, #code foo(it.age) > 1);
}
