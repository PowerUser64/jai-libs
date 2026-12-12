// What the ORM keeps of a model's JSON isn't in the allocator of whoever asked first, which is `temp` here, released and used again.
#import "Basic";
#import "sqlite";
#import "sqlite/orm";

First :: struct @table(first) { id: s64; @primary_key v: struct { n: int; }; @json }
Kept  :: struct @table(kept)  { id: s64; @primary_key v: struct @json(rename_all=kebab-case) { font_size: int; line_height: int; }; @json }

RELEASED :: #run -> bool {
    check_model(First);    // So that the list itself is there already.
    mark := get_temporary_storage_mark();
    { push_allocator(temp); check_model(Kept); }
    set_temporary_storage_mark(mark);
    for 1..5000 tprint("%", "################################################################");
    return true;
};

#if RELEASED {
    main :: () {
        db := open_sqlite(":memory:");
        defer close(*db);
        create_table(db, Kept);
        insert_id(db, Kept.{v = .{7, 9}});
        print("%\n", query_value(db, string, "select v from kept",, temp));
        print("%\n", count(db, Kept, #code it.v.line_height == 9));
    }
}
