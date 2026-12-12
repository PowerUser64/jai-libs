// Question: may #modify set a type parameter that the caller leaves out, so that the return type depends on it?
// `#run` itself isn't allowed in a return list (round 11). See return_type_struct_constant for the other way.
#import "Basic";

ID :: "return_type_modify";

Id :: struct(T: Type, Key: Type = s64) { value: Key; }
By_Number :: struct { key: s64; }
By_Text   :: struct { key: string; }

key_type :: (T: Type) -> Type {
    key := (cast(*Type_Info_Struct) T).members[0].type;
    return (cast(*Type) *key).*;
}

id_of :: (row: $T, $Key: Type = s64) -> Id(T, Key), bool
#modify { Key = key_type(T); return true; } {
    out: Id(T, Key);
    out.value = row.key;
    return out, true;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    number := id_of(By_Number.{5});
    text   := id_of(By_Text.{"five"});
    if number.value == 5 && text.value == "five" && type_of(number) == Id(By_Number) && type_of(text) == Id(By_Text, string) print("PASS %\n", ID);
    else print("FAIL %: % and %\n", ID, number, text);
}
