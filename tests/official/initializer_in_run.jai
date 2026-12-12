// Question: does Type_Info_Struct.initializer work in #run, on memory from an array, so that a member's default can be looked at?
#import "Basic";

ID :: "initializer_in_run";

Thing :: struct { a: int = 5; b: string = "xyz"; c: int; }

default_of_a :: (info: *Type_Info_Struct) -> int {
    if !info.initializer return -1;
    bytes := NewArray(info.runtime_size, u8);
    defer array_free(bytes);
    info.initializer(bytes.data);
    return (cast(*int) (bytes.data + info.members[0].offset_in_bytes)).* * 100 + (cast(*string) (bytes.data + info.members[1].offset_in_bytes)).count;
}

ANSWER :: #run default_of_a(type_info(Thing));

main :: () {
    if ANSWER == 503 print("PASS %\n", ID); else print("FAIL %: %\n", ID, ANSWER);
}
