// test: compile_fail("u64_without_note.jai:5:20: error[call-mismatch]: in call to `create_table`: #modify rejected the arguments to `create_table`: Bad.v: SQLite integers are signed, so a u64 is stored as its bit pattern, and one of 2^63 or more is a negative number there. Use s64, or add @u64_bits")
#load "../fail_support/models.jai";
Bad :: struct { id: s64; @primary_key v: u64; }
main :: () {
    db: Sqlite_Db; create_table(db, Bad);
}
