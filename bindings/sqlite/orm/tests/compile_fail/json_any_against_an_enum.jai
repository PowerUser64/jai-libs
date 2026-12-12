// test: compile_fail("`state` is a Status, and a value in an Orm_Json is compared with a number, a text or a bool")
#load "../fail_support/models.jai";
Holder :: struct { id: s64; @primary_key data: Orm_Json; @json
                   raw: u64; @u64_bits }
main :: () {
    db: Sqlite_Db;
    state := Status.BANNED;
    n, err := count(db, Holder, #code it.data.state == state);
}
