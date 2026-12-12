// Question: may a return type name a constant of a struct with parameters, as in `-> Id(T, Key_Of(T).Key)`, where the constant comes from #run?
// `#run` itself isn't allowed in a return list (round 11). The ORM's insert_id returns an id whose type depends on the row's key.
#import "Basic";

ID :: "return_type_struct_constant";

Id :: struct(T: Type, Key: Type = s64) { value: Key; }
By_Number :: struct { key: s64; }
By_Text   :: struct { key: string; }

key_type :: (T: Type) -> Type {
    key := (cast(*Type_Info_Struct) T).members[0].type;
    return (cast(*Type) *key).*;
}

Key_Of :: struct(T: Type) { Key :: #run key_type(T); }

id_of :: (row: $T) -> Id(T, Key_Of(T).Key), bool {
    out: Id(T, Key_Of(T).Key);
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
