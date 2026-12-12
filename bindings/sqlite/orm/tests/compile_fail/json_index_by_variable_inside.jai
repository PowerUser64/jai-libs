// test: compile_fail("`i` has to be a number or a text written here")
#load "../fail_support/models.jai";
Holder :: struct { id: s64; @primary_key data: Orm_Json; @json
                   raw: u64; @u64_bits }
main :: () {
    db: Sqlite_Db;
    i := 5;
    n, err := count(db, Holder, #code it.data.rows[i][0] == 5);
}
