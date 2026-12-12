// Question: does a struct's own note keep its options, and do a few notes after one member stay apart?
#import "Basic";

ID :: "note_on_struct_options";

Thing :: struct @json(rename_all=SCREAMING-KEBAB-CASE,default) @table(things) {
    a: int; @json(skip_serializing_if=zero) @json(alias=b)
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    info := type_info(Thing);
    notes := info.members[0].notes;
    good := info.notes.count == 2 && info.notes[0] == "json(rename_all=SCREAMING-KEBAB-CASE,default)" && info.notes[1] == "table(things)";
    good = good && notes.count == 2 && notes[0] == "json(skip_serializing_if=zero)" && notes[1] == "json(alias=b)";
    if good print("PASS %\n", ID); else print("FAIL %: struct notes %, member notes %\n", ID, info.notes, notes);
}
