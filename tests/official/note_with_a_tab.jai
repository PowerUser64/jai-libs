// Question: may a note hold a tab between its quotes, where it can't hold a space?
#import "Basic";

ID :: "note_with_a_tab";

Thing :: struct {
    a: int; @default('a	default')
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    notes := type_info(Thing).members[0].notes;
    if notes.count == 1 && notes[0] == "default('a\tdefault')" print("PASS %\n", ID);
    else print("FAIL %: % note(s), first is [%]\n", ID, notes.count, ifx notes.count then notes[0] else "");
}
