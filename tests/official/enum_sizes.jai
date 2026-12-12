// Question: how large are an `enum` and an `enum_flags` without a type, alone and as a member of a struct, and with u32? A difference would give a struct shared with C other offsets, with no message.
#import "Basic";

ID :: "enum_sizes";

Plain       :: enum           { A; B; }
Flags       :: enum_flags     { A; B; }
Plain_U32   :: enum u32       { A; B; }
Flags_U32   :: enum_flags u32 { A; B; }

// A u8 before it and one after it: the size and both offsets show the member's size and alignment.
With :: struct (T: Type) { before: u8; value: T; after: u8; }

offset :: (info: *Type_Info_Struct, name: string) -> s64 {
    for info.members if it.name == name return it.offset_in_bytes;
    return -1;
}

tell :: (name: string, $T: Type) {
    info := cast(*Type_Info_Struct) type_info(With(T));
    print("INFO %: %: % bytes, in a struct at %, the next member at %, the struct % bytes\n", ID, name, size_of(T), offset(info, "value"), offset(info, "after"), size_of(With(T)));
}

main :: () {
    tell("enum", Plain);
    tell("enum_flags", Flags);
    tell("enum u32", Plain_U32);
    tell("enum_flags u32", Flags_U32);
    print("INFO %: enum %, enum_flags %, enum u32 %, enum_flags u32 %; in a struct %, %, %, %\n", ID, size_of(Plain), size_of(Flags), size_of(Plain_U32), size_of(Flags_U32),
        size_of(With(Plain)), size_of(With(Flags)), size_of(With(Plain_U32)), size_of(With(Flags_U32)));
}
