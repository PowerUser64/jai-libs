// Question: what may a note hold, if it has no space? A comma between quotes, brackets in brackets, an escape for a space, and single quotes.
// A note seems to end at the first space, also inside quotes and brackets: note_quoted_text, and @default('a default') in the ORM's tests (round 11).
#import "Basic";

ID :: "note_without_spaces";

Thing :: struct {
    a: int; @json(rename="a,b",default)
    b: int; @json(rename="my\u0020key")
    c: int; @check(length(name)>0)
    d: int; @default('it''s')
    e: int; @default('a\u0020default') @second
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    WANTED :: string.["json(rename=\"a,b\",default)", "json(rename=\"my\\u0020key\")", "check(length(name)>0)", "default('it''s')", "default('a\\u0020default')"];
    info := type_info(Thing);
    for info.members {
        if it.notes.count >= 1 && it.notes[0] == WANTED[it_index] continue;
        print("FAIL %: member %: % note(s), first is [%]\n", ID, it.name, it.notes.count, ifx it.notes.count then it.notes[0] else "");
        return;
    }
    print("% %: the last member has % notes\n", ifx info.members[4].notes.count == 2 then "PASS" else "FAIL", ID, info.members[4].notes.count);
}
