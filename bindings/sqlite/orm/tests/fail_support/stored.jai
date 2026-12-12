// A model for the tests of what is stored in another form than it has, and of what that stops.
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

TOP :: 0x8000_0000_0000_0000;
Size :: enum u8 { SMALL :: 3; LARGE :: 1; }
Top  :: enum u64 { ONE :: 1; TOP :: 0x8000_0000_0000_0000; }
Bits :: enum_flags u64 { A; TOP :: 0x8000_0000_0000_0000; }
Small :: enum_flags u8 { A; B; }
Org :: struct @table(orgs) { id: s64; @primary_key }
Holder :: struct @table(holders) {
    id: s64; @primary_key
    n: s64;
    small: u8;
    org: Orm_Id(Org);
    flags: Small;
    maybe_n: Orm_Nullable(s64);
    u: u64; @u64_bits
    f: float32;
    d: float64;
    maybe_f: Orm_Nullable(float32);
    text: string;
    sizes: [3] s32; @as_blob
    size: Size; @as_text
    top: Top;
    bits: Bits;
    v: struct {
        n: s64; f: float32; d: float64; big: u64; size: Size;
        number: Top; @json(as_number)
        bits: Bits;
    }; @json
    js: string; @json
    jn: s64; @json
    list: [] int; @json
    data: Orm_Json; @json
}
