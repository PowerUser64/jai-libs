// Question: can a polymorphic struct's members be text made from another struct's procedure types, and can a nested procedure use the outer
// procedure's constant arguments? bindings/vst3 and audio-plugin/vst3 make VST3's method tables so.
#import "Basic";
Table :: struct {
    add: (this: *void, n: s32) -> s32 #c_call;
    name: (this: *void) -> *u8 #c_call;
}
Methods :: struct (T: Type, This: Type) {
    #insert #run declaration(T);
}
declaration :: (T: Type) -> string {
    b: String_Builder;
    for (cast(*Type_Info_Struct) T).members {
        p := cast(*Type_Info_Procedure) it.type;
        print_to_builder(*b, "%: (this: *This", it.name);
        if p.argument_types.count > 1 append(*b, ", n: s32");
        append(*b, ifx p.return_types[0].type == .POINTER then ") -> *u8 #c_call;\n" else ") -> s32 #c_call;\n");
    }
    return builder_to_string(*b);
}
table_of :: (methods: Methods($T, $This)) -> T {
    #assert size_of(T) == size_of(type_of(methods));
    result: T = ---;
    memcpy(*result, *methods, size_of(T));
    return result;
}
Face :: struct { table: *Table; }
Object :: struct { before: s64; face: Face; total: s32; }
owner_of :: (inner: *$I, $Outer: Type, $field: string) -> *Outer #no_context {
    return cast(*Outer) ((cast(*u8) inner) - #run start_of(type_info(Outer), field));
}
start_of :: (info: *Type_Info_Struct, field: string) -> int {
    for info.members if it.name == field return it.offset_in_bytes;
    return -1;
}
fill :: (m: *Methods($T, $This), $field: string) {
    m.add = (this: *This, n: s32) -> s32 #c_call { o := owner_of(this, Object, field); o.total += n; return o.total; };
    m.name = (this: *This) -> *u8 #c_call { return "face".data; };
}
main :: () {
    m: Methods(Table, Face);
    fill(*m, "face");
    table := table_of(m);
    o: Object;
    o.face.table = *table;
    this: *void = *o.face;
    first := o.face.table.add(this, 40);
    second := o.face.table.add(this, 2);
    if first == 40 && second == 42 && o.total == 42 && to_string(o.face.table.name(this)) == "face" print("PASS methods_from_text\n");
    else print("FAIL methods_from_text: %, %\n", first, second);
}
