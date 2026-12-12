// Question: do arrays and strings inside the structs that `#run` returns reach the program, two levels deep? audio-plugin's list of
// parameters holds each one's value names, and its presets hold numbers.
#import "Basic";
Entry :: struct { name: string; names: [] string; values: [] float64; offset: s64; }
make :: () -> [] Entry {
    list: [..] Entry;
    for 1..3 {
        e: Entry;
        e.name = sprint("entry %", it);
        names: [..] string;
        for i: 1..it array_add(*names, sprint("value %.%", it, i));
        e.names = names;
        e.values = NewArray(it, float64);
        for * e.values it.* = it_index + 0.5;
        e.offset = it * 8;
        array_add(*list, e);
    }
    return list;
}
ENTRIES :: #run make();
entries: [] Entry;
main :: () {
    entries = ENTRIES;
    ok := entries.count == 3;
    if ok {
        last := entries[2];
        ok = last.name == "entry 3" && last.names.count == 3 && last.values.count == 3 && last.offset == 24;
        if ok ok = last.names[2] == "value 3.3" && last.values[2] == 2.5 && entries[0].names[0] == "value 1.1";
    }
    if ok print("PASS run_returns_nested\n");
    else print("FAIL run_returns_nested: % entries\n", entries.count);
}
