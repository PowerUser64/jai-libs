// test: compile_fail("update_with_only_keys.jai:5:20: error[call-mismatch]: in call to `update`: #modify rejected the arguments to `update`: update: Bad has only key columns")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key }
main :: () {
    db: Sqlite_Db; update(db, Bad.{});
}
