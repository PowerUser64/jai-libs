// Question: may a note hold a quoted text with spaces and commas in it, and does type_info give it back unchanged, quotes and all?
// The ORM's @json(rename="a, b") is read that way. Without quotes, "=" and "," are known to work (note_text).
#import "Basic";

ID :: "note_quoted_text";

Thing :: struct {
    a: int; @json(rename="a, b",default)
    b: int; @json(rename="x\u00e9y" , alias=z)
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    WANTED :: string.["json(rename=\"a, b\",default)", "json(rename=\"x\\u00e9y\" , alias=z)"];
    info := type_info(Thing);
    for info.members {
        if it.notes.count == 1 && it.notes[0] == WANTED[it_index] continue;
        print("FAIL %: member %: % note(s), first is [%]\n", ID, it.name, it.notes.count, ifx it.notes.count then it.notes[0] else "");
        return;
    }
    print("PASS %\n", ID);
}
