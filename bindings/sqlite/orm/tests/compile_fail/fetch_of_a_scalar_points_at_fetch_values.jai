// test: compile_fail("fetch_of_a_scalar_points_at_fetch_values.jai:3:37: error[call-mismatch]: in call to `fetch`: #modify rejected the arguments to `fetch`: s64 is not a struct. For one value, use fetch_value, and for one from each row, fetch_values")
#load "../fail_support/models.jai";
main :: () { db: Sqlite_Db; r, e := fetch(db, s64, "select 1"); }
