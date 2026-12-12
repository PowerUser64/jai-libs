// Claimed difference 5.1 (from a list of Jacket/official differences another project reported; we don't know if
// it's accurate). Claim: the official compiler rejects #align on a procedure-typed struct field.
// This is the form the list says the official compiler wants. A compile failure is itself the answer.
#import "Basic";

ID :: "diff_align_proc_field_official_form";

answer :: () -> s32 #c_call { return 42; }

Table :: struct {
    pad: u8;
    get: () -> s32 #c_call;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    t: Table;
    t.get = answer;
    v := t.get();
    if v == 42 print("PASS %: called through the field: %, field offset %\n", ID, v, offset_of_get());
    else print("FAIL %: got %\n", ID, v);
}

offset_of_get :: () -> s64 {
    for type_info(Table).members if it.name == "get" return it.offset_in_bytes;
    return -1;
}
