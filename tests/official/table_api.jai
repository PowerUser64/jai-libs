// Question: does Hash_Table have what the ORM uses for a `Table(string, T)` in JSON, and work through a pointer to a table? That is table_set,
// table_add, table_find_pointer, count, both kinds of `for`, and deinit, with the memory coming from the allocator it was first filled with.
#import "Basic";
#import "Hash_Table";

ID :: "table_api";

total_of :: (table: *$T) -> int, string {
    Value :: type_of(table_find_pointer(table, "").*);
    total: Value;
    letters := 0;
    for value, key: table {
        total += value;
        letters += key.count;
    }
    for * value, key: table value.* += 1;
    return total, tprint("% letters, % entries", letters, table.count);
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    table: Table(string, int);
    {
        push_allocator(temp);
        table_set(*table, "one", 1);
        table_set(*table, "three", 2);
        table_set(*table, "three", 3);
    }
    total, rest := total_of(*table);
    print("INFO %: % in %\n", ID, total, rest);
    ok := total == 4 && rest == "8 letters, 2 entries" && table.count == 2;
    found := table_find_pointer(*table, "three");
    ok &&= found != null && found.* == 4 && !table_find_pointer(*table, "two");
    keeps := table.allocator.proc == temp.proc;
    table_add(*table, "one", 7);
    twice := table.count == 3;
    deinit(*table);
    if ok && keeps && twice print("PASS %\n", ID);
    else print("FAIL %: values %, keeps its allocator %, has room for a key twice %\n", ID, ok, keeps, twice);
}
