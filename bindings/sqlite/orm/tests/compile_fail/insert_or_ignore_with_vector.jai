// test: compile_fail("insert_or_ignore_with_vector.jai:4:46: error[call-mismatch]: in call to `insert_or_ignore`: #modify rejected the arguments to `insert_or_ignore`: insert_or_ignore: V has a @vector member, and a row that was ignored must keep its own vector. Check first, or use upsert")
#load "../fail_support/models.jai";
V :: struct @table(v) { id: s64; @primary_key e: [3] float32; @vector(3,cos) }
main :: () { db: Sqlite_Db; x: [] V; n, e := insert_or_ignore(db, x); }
