// Question: can a program tell from type info that a type is a `Table(string, T)`, and what T is? The ORM looks at polymorph_source_struct and at
// the parameters, which are in constant_storage.
#import "Basic";
#import "Hash_Table";

ID :: "table_type_info";

Other :: struct (K: Type, V: Type) { key: K; value: V; }

is_table :: (type: *Type_Info) -> bool {
    if type.type != .STRUCT return false;
    source := type_info(Table(string, int)).polymorph_source_struct;
    return source && (cast(*Type_Info_Struct) type).polymorph_source_struct == source;
}

parameter :: (type: *Type_Info, index: int) -> *Type_Info {
    info := cast(*Type_Info_Struct) type;
    return (cast(**Type_Info) *info.constant_storage[info.specified_parameters[index].offset_into_constant_storage]).*;
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    COMPILING :: #run is_table(type_info(Table(string, float))) && !is_table(type_info(Other(string, float)));
    running := is_table(type_info(Table(string, float))) && !is_table(type_info(Other(string, float)));
    if !COMPILING || !running { print("FAIL %: told apart while compiling: %, while running: %\n", ID, COMPILING, running); return; }
    INSIDE :: #run parameter(type_info(Table(string, float)), 0) == type_info(string) && parameter(type_info(Table(string, float)), 1) == type_info(float);
    inside := parameter(type_info(Table(string, float)), 0) == type_info(string) && parameter(type_info(Table(string, float)), 1) == type_info(float);
    if INSIDE && inside print("PASS %\n", ID); else print("FAIL %: its parameters while compiling: %, while running: %\n", ID, INSIDE, inside);
}
