// Question: does Type_Info_Enum have `internal_type` with `signed`, and `names` and `values` in the same order?
#import "Basic";

ID :: "type_info_enum_internal";

Small :: enum s16 { MINUS :: -3; ZERO :: 0; }
Huge  :: enum u64 { ONE :: 1; TWO; }

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    small := type_info(Small);
    huge := type_info(Huge);
    good := small.internal_type.signed && !huge.internal_type.signed && small.names.count == 2 && small.names[0] == "MINUS" && small.values[0] == -3;
    good = good && huge.names[1] == "TWO" && huge.values[1] == 2;
    if good print("PASS %\n", ID); else print("FAIL %: % % % %\n", ID, small.internal_type.signed, huge.internal_type.signed, small.names, small.values);
}
