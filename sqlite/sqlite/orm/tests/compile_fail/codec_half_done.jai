// test: compile_fail("codec_half_done.jai:6:20: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad.h: Half needs sql_encode, sql_decode and SQL_TYPE")
#load "../fail_support/models.jai";
Half :: struct { c: s64; sql_encode :: (h: Half) -> s64 { return h.c; } }
Bad :: struct { id: s64; @primary_key h: Half; }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
