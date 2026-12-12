// test: compile_fail("`it.mode` and `it.prefs.mode` are the same enum, but stored differently, as a number and as its name, so they would never be equal")
#load "../fail_support/models.jai";
Mode :: enum u8 { A; B; }
Bits :: enum_flags u64 { LOW; TOP :: 0x8000_0000_0000_0000; }
Prefs :: struct { big: u64; big2: u64; small: s64; mode: Mode; kebab: Mode; @json(rename_all=kebab-case)
                  bits: Bits; bytes: [] u8; }
Holder :: struct { id: s64; @primary_key prefs: Prefs; @json
                   mode: Mode; named: Mode; @as_text
                   count: u8; @json
                   plain: int; raw: u64; @u64_bits
                   other: Prefs; @json }
main :: () {
    db: Sqlite_Db;
    
    n, err := count(db, Holder, #code it.mode == it.prefs.mode);
}
