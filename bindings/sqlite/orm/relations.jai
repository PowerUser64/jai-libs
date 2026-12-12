// Relationships are explicit batch loads. Nothing loads by itself: an `Orm_Id(T)` holds a number, and reading a member never
// runs SQL. Each of these runs one statement however many rows it is given, by binding the ids as one JSON array, which
// also keeps it well clear of SQLite's limit on bound variables.

#scope_export

// Children of many parents, in one array, with a slice per parent.
Loaded_Many :: struct(T: Type) {
    rows: [] T;
    groups: [] [] T;    // groups[i] holds the children of parents[i]. A parent with none has an empty slice.
    allocator: Allocator;
}

// The parents of many children.
Loaded_One :: struct(T: Type) {
    rows: [] T;         // Each parent once.
    of: [] *T;          // of[i] is the parent of children[i], or null if its key is NULL or points at nothing.
    allocator: Allocator;
}

// Rows reached through a join model, as from [load_through].
Loaded_Through :: struct(T: Type) {
    rows: [] T;          // Each row once, however many parents share it.
    groups: [] [] *T;    // groups[i] holds the rows for parents[i], in the join model's order. A parent with none has an empty slice.
    allocator: Allocator;
    pointers: [] *T;
}

// Loads the children of each parent. The foreign key is the `Orm_Id(P)` member of `Child`, found by type when there is only
// one; say which with `#code it.author` when there are more. `where` and `order_by` narrow and order within each
// parent. Parents that appear twice get the same slice. Free it all with [free_loaded].
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// User :: struct @table(users) {
//     id:    s64;    @primary_key
//     email: string; @unique
//     age:   int = 18;
// }
//
// Org :: struct @table(orgs) { id: s64; @primary_key name: string; }
// Post :: struct @table(posts) {
//     id:     s64;      @primary_key
//     title:  string;
//     author: Orm_Id(User);
// }
// SCHEMA :: Type.[Org, User, Post];
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_tables(db, SCHEMA);
//     ada := insert_id(db, User.{email = "ada@x", age = 36});
//     insert_id(db, Post.{title = "first", author = ada});
//
//     users, err := select(db, User, #code it.age > 30);
//     defer free_rows(users);
//     posts, err2 := load_many(db, users, Post);
//     defer free_loaded(*posts);
//     assert(err2.kind == .NONE && posts.groups[0][0].title == "first");
// }
// ```
load_many :: (db: $D, parents: [] $P, $Child: Type, $foreign_key: Code = NO_CODE, $where: Code = ALL_ROWS, $order_by: Code = NO_ORDER, $call := #caller_code) -> Loaded_Many(Child), Sqlite_Error
#modify {
    ok, message := orm_model_modify(Child, D);
    if !ok return false, message;
    ok, message = orm_model_modify(P);
    return ok, message;
}
#expand {
    conn := orm_conn(db);
    T :: Child;
    #insert #run load_many_code(P, Child, foreign_key, where, order_by, call);
    loaded, last := finish_load_many(*s, parents, Child, err, FOREIGN_KEY_PATH);
    return loaded, last;
} @UseResult

// Loads the parent of each child, with each parent read once however many children point at it. The foreign key is the
// `Orm_Id(Parent)` member of the child, found by type when there is only one. A NULL key gives a null in `of`.
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// User :: struct @table(users) {
//     id:    s64;    @primary_key
//     email: string; @unique
//     age:   int = 18;
// }
//
// Org :: struct @table(orgs) { id: s64; @primary_key name: string; }
// Post :: struct @table(posts) {
//     id:     s64;      @primary_key
//     title:  string;
//     author: Orm_Id(User);
// }
// SCHEMA :: Type.[Org, User, Post];
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_tables(db, SCHEMA);
//     ada := insert_id(db, User.{email = "ada@x", age = 36});
//     insert_id(db, Post.{title = "first", author = ada});
//
//     posts, err := select(db, Post);
//     defer free_rows(posts);
//     authors, err2 := load_one(db, posts, User);
//     defer free_loaded(*authors);
//     assert(err2.kind == .NONE && authors.of[0].email == "ada@x");
// }
// ```
load_one :: (db: $D, children: [] $C, $Parent: Type, $foreign_key: Code = NO_CODE, $call := #caller_code) -> Loaded_One(Parent), Sqlite_Error
#modify {
    ok, message := orm_model_modify(Parent, D);
    if !ok return false, message;
    ok, message = orm_model_modify(C);
    return ok, message;
}
#expand {
    conn := orm_conn(db);
    #insert #run load_one_code(C, Parent, foreign_key, call);
    loaded, last := finish_load_one(*s, children, Parent, err, FOREIGN_KEY_PATH);
    return loaded, last;
} @UseResult

// Loads a many-to-many: for each parent, the rows of `Child` that a row of `Link` joins it to. `Link` is an ordinary model
// with an `Orm_Id` of each, found by type: name them with `#code it.member` when they're ambiguous, as when both point at
// one model. `order_by` orders the links, and so each parent's rows. It runs two statements, however many rows there
// are. Free it all with [free_loaded].
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// Book :: struct @table(books) { id: s64; @primary_key title: string; }
// Tag :: struct @table(tags) { id: s64; @primary_key name: string; }
// Book_Tag :: struct @table(book_tags) @primary_key(book,tag) { book: Orm_Id(Book); tag: Orm_Id(Tag); }
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_tables(db, Type.[Book, Tag, Book_Tag]);
//     dune := insert_id(db, Book.{title = "Dune"});
//     old := insert_id(db, Tag.{name = "old"});
//     insert_many(db, Book_Tag.[.{dune, old}]);
//
//     books, err := select(db, Book);
//     defer free_rows(books);
//     tags, err2 := load_through(db, books, Book_Tag, Tag);
//     defer free_loaded(*tags);
//     assert(err2.kind == .NONE && tags.groups[0][0].name == "old");
// }
// ```
load_through :: (db: $D, parents: [] $P, $Link: Type, $Child: Type, $parent_key: Code = NO_CODE, $child_key: Code = NO_CODE, $order_by: Code = NO_ORDER, $call := #caller_code) -> Loaded_Through(Child), Sqlite_Error
#modify {
    ok, message := orm_model_modify(Child, D);
    if !ok return false, message;
    ok, message = orm_model_modify(Link);
    if !ok return false, message;
    ok, message = orm_model_modify(P);
    return ok, message;
} {
    out: Loaded_Through(Child);
    out.allocator = context.allocator;
    links, err := load_many(db, parents, Link, foreign_key = parent_key, order_by = order_by, call = call);
    defer free_loaded(*links);
    if err.kind return out, err;
    children:, err = load_one(db, links.rows, Child, foreign_key = child_key, call = call);
    defer free_loaded(*children);
    if err.kind return out, err;

    out.groups = NewArray(parents.count, [] *Child);
    // A parent that appears twice shares its links, so there can be more of these than links.
    total := 0;
    for links.groups total += it.count;
    out.pointers = NewArray(total, *Child);
    used := 0;
    for group, i: links.groups {
        first := used;
        for * link: group {
            index := (cast(*u8) link - cast(*u8) links.rows.data) / size_of(Link);
            parent := children.of[index];
            if !parent continue;
            out.pointers[used] = parent;
            used += 1;
        }
        out.groups[i].data = out.pointers.data + first;
        out.groups[i].count = used - first;
    }
    // The rows now belong to the result, and the pointers stay right since the array itself doesn't move.
    out.rows = children.rows;
    children.rows = .[];
    return out, .{};
} @UseResult

// Frees what [load_through] returned under the allocator it was made with, and zeroes it. Safe twice, and on a zero or
// failed value.
free_loaded :: (loaded: *Loaded_Through($T)) {
    if !loaded.allocator.proc return;
    push_allocator(loaded.allocator);
    free_rows(loaded.rows);
    array_free(loaded.groups);
    array_free(loaded.pointers);
    loaded.* = .{};
}

// Frees what [load_many] returned under the allocator it was made with, and zeroes it. Safe twice, and on a zero or
// failed value.
free_loaded :: (loaded: *Loaded_Many($T)) {
    if !loaded.allocator.proc return;
    push_allocator(loaded.allocator);
    free_rows(loaded.rows);
    array_free(loaded.groups);
    loaded.* = .{};
}

// Frees what [load_one] returned under the allocator it was made with, and zeroes it. Safe twice, and on a zero or failed
// value.
free_loaded :: (loaded: *Loaded_One($T)) {
    if !loaded.allocator.proc return;
    push_allocator(loaded.allocator);
    free_rows(loaded.rows);
    array_free(loaded.of);
    loaded.* = .{};
}

// How many statements `code` runs on this connection, so a test can prove there are no hidden queries. Statements run
// by triggers aren't counted.
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// User :: struct @table(users) {
//     id:    s64;    @primary_key
//     email: string; @unique
//     age:   int = 18;
// }
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_table(db, User);
//     users: [] User;
//     n := count_statements(db, #code { users = select(db, User); });
//     defer free_rows(users);
//     assert(n == 1);
// }
// ```
count_statements :: (db: $D, code: Code) -> int
#modify { ok, message := orm_db_modify(D); return ok, message; }
#expand {
    orm_counter: int;
    orm_handle := orm_db(db).handle;
    C.trace_v2(orm_handle, C.TRACE_STMT, count_statement_callback, *orm_counter);
    #insert code;
    C.trace_v2(orm_handle, 0, null, null);
    return orm_counter;
}

#scope_module

count_statement_callback :: (mask: u32, data: *void, statement: *void, text: *void) -> s32 #c_call {
    // A statement in a trigger reports its text as a comment starting with `--`.
    sql := cast(*u8) text;
    if sql && sql[0] == #char "-" && sql[1] == #char "-" return 0;
    (cast(*int) data).* += 1;
    return 0;
}

// The foreign key column of `Child` that points at `Parent`: the one named, or the only one.
foreign_key_of :: (w: *Filter_Walk, Child: Type, Parent: Type, foreign_key: Code) -> *Model_Column {
    root := code_root(foreign_key);
    if !is_no_order(root) {
        operand := walk_column(w, root);
        if w.problem return null;
        if !operand.column || operand.column.target != cast(*Type_Info_Struct) Parent {
            fail(w, root, tprint("`%` is not an Orm_Id(%)", display_text(root), Parent));
            return null;
        }
        return operand.column;
    }
    found: *Model_Column;
    for * w.columns {
        if it.target != cast(*Type_Info_Struct) Parent continue;
        if found {
            fail(w, null, tprint("% has more than one Orm_Id(%): % and %. Say which with #code it.%", Child, Parent, found.member, it.member, found.member));
            return null;
        }
        found = it;
    }
    if !found fail(w, null, tprint("% has no member of type Orm_Id(%)", Child, Parent));
    return found;
}

fk_path :: (column: *Model_Column) -> string {
    return ifx column.nullable then tprint("%.value.value", column.member) else tprint("%.value", column.member);
}

load_many_code :: (P: Type, Child: Type, foreign_key: Code, where: Code, order_by: Code, call: Code) -> string {
    w := new_walk(Child);
    key := single_key(cast(*Type_Info_Struct) P);
    column := foreign_key_of(*w, Child, P, foreign_key);
    if !key.name fail(*w, null, tprint("load_many: % has no one-column key", P));
    if key.class != .INT && key.class != .ID && key.class != .TEXT fail(*w, null, tprint("load_many: %.% is not an integer or text key", P, key.member));
    condition := walk_filter(*w, where, "", "");
    order := walk_order(*w, order_by, false);
    if w.problem {
        report_walk(*w, call);
        return "";
    }
    b: String_Builder;
    print_to_builder(*b, "SELECT % FROM % WHERE % IN (SELECT value FROM json_each(?))", column_list_sql(Child), sql_name(orm_table_name(Child)), sql_name(column.name));
    if condition print_to_builder(*b, " AND %", condition);
    print_to_builder(*b, " ORDER BY %", sql_name(column.name));
    if order print_to_builder(*b, ", %", order);

    out: String_Builder;
    print_to_builder(*out, "FOREIGN_KEY_PATH :: %;\n", quoted(fk_path(column)));
    append(*out, statement_code(*w, builder_to_string(*b), first_parameter = 2));
    print_to_builder(*out, "if !err.kind err = bind_parent_ids(s, parents, %);\n", quoted(key.member));
    return builder_to_string(*out);
}

load_one_code :: (C: Type, Parent: Type, foreign_key: Code, call: Code) -> string {
    w := new_walk(C);
    column := foreign_key_of(*w, C, Parent, foreign_key);
    key := single_key(cast(*Type_Info_Struct) Parent);
    if !w.problem && !key.name fail(*w, null, tprint("load_one: % has no one-column key", Parent));
    if w.problem {
        report_walk(*w, call);
        return "";
    }
    sql := tprint("SELECT % FROM % WHERE % IN (SELECT value FROM json_each(?))", column_list_sql(Parent), sql_name(orm_table_name(Parent)), sql_name(key.name));
    out: String_Builder;
    print_to_builder(*out, "FOREIGN_KEY_PATH :: %;\n", quoted(fk_path(column)));
    print_to_builder(*out, "IS_NULLABLE :: %;\n", column.nullable);
    print_to_builder(*out, "SQL :: %;\n", quoted(sql));
    append(*out, "s, err := orm_prepare(conn, SQL);\n");
    print_to_builder(*out, "if !err.kind err = bind_child_ids(s, children, %, %);\n", quoted(column.member), column.nullable);
    return builder_to_string(*out);
}

// The ids as one JSON array, on parameter 1.
bind_parent_ids :: (s: Sqlite_Stmt, parents: [] $P, $key: string) -> Sqlite_Error {
    b: String_Builder;
    b.allocator = temp;
    append(*b, "[");
    for * parents {
        if it_index append(*b, ",");
        id := #insert #run tprint("it.%;", key);
        append_json_value(*b, id, by_bits = true);
    }
    append(*b, "]");
    return bind(s, 1, builder_to_string(*b,, temp));
}

bind_child_ids :: (s: Sqlite_Stmt, children: [] $C, $member: string, $nullable: bool) -> Sqlite_Error {
    b: String_Builder;
    b.allocator = temp;
    append(*b, "[");
    written := 0;
    for * children {
        #if nullable {
            has_id := #insert #run tprint("it.%.has_value;", member);
            if !has_id continue;
            id := #insert #run tprint("it.%.value.value;", member);
        } else {
            id := #insert #run tprint("it.%.value;", member);
        }
        if written append(*b, ",");
        written += 1;
        append_json_value(*b, id);
    }
    append(*b, "]");
    return bind(s, 1, builder_to_string(*b,, temp));
}

// A small map from id to a range, sized by what's going in. Keeps the module free of a hash table import, and it is
// about eleven lines.
Id_Slot :: struct(K: Type) { used: bool; id: K; start: s32; count: s32; }

slot_hash :: (id: s64) -> u64 {
    return (cast,no_check(u64) id) * 11400714819323198485;
}

slot_hash :: (id: string) -> u64 {
    h: u64 = 14695981039346656037;
    for i: 0..id.count - 1 {
        h ^= id[i];
        h = cast,no_check(u64) (h * 1099511628211);
    }
    return h * 11400714819323198485;
}

slot_for :: (slots: [] Id_Slot($K), id: K) -> *Id_Slot(K) {
    i := (cast(int) (slot_hash(id) >> 32)) & (slots.count - 1);
    while slots[i].used && slots[i].id != id i = (i + 1) & (slots.count - 1);
    return *slots[i];
}

new_slots :: (entries: int, $K: Type) -> [] Id_Slot(K) {
    size := 16;
    while size < entries * 2 size *= 2;
    return NewArray(size, Id_Slot(K),, temp);
}

finish_load_many :: (s: *Orm_Stmt, parents: [] $P, $Child: Type, first_error: Sqlite_Error, $path: string) -> Loaded_Many(Child), Sqlite_Error {
    defer orm_release(s);
    out: Loaded_Many(Child);
    out.allocator = context.allocator;
    if first_error.kind return out, first_error;
    out.groups = NewArray(parents.count, [] Child);
    if !parents.count return out, .{};

    rows: [..] Child;
    while true {
        has_row, err := step(s.stmt);
        if err.kind {
            out.rows = rows;
            free_loaded(*out);
            return out, with_sql(err, sql_text(s.stmt));
        }
        if !has_row break;
        item: Child;
        err = read_model(s.stmt, *item);
        if err.kind {
            out.rows = rows;
            free_loaded(*out);
            return out, err;
        }
        copy_members(s.stmt, *item);
        array_add(*rows, item);
    }
    out.rows = rows;

    // Rows are sorted by foreign key, so each parent's children are one run.
    Key :: #run orm_key_type(P);
    slots := new_slots(parents.count, Key);
    for * rows {
        id: Key = #insert #run tprint("it.%;", path);
        slot := slot_for(slots, id);
        if !slot.used {
            slot.used = true;
            slot.id = id;
            slot.start = cast(s32) it_index;
        }
        slot.count += 1;
    }
    #insert #run parent_id_code(P, "P");
    for * parents {
        slot := slot_for(slots, parent_id(it));
        if !slot.used continue;
        group: [] Child;
        group.data = rows.data + slot.start;
        group.count = slot.count;
        out.groups[it_index] = group;
    }
    return out, .{};
}

parent_key_path :: (P: Type) -> string {
    key := single_key(cast(*Type_Info_Struct) P);
    return ifx key.class == .ID then tprint("%.value", key.member) else key.member;
}

parent_id_code :: (P: Type, name: string) -> string {
    if orm_key_type(P) == string return tprint("parent_id :: (p: *%1) -> string { return cast(string) p.%2; }\n", name, parent_key_path(P));
    return tprint("parent_id :: (p: *%1) -> s64 { return cast,no_check(s64) p.%2; }\n", name, parent_key_path(P));
}

finish_load_one :: (s: *Orm_Stmt, children: [] $C, $Parent: Type, first_error: Sqlite_Error, $path: string) -> Loaded_One(Parent), Sqlite_Error {
    defer orm_release(s);
    out: Loaded_One(Parent);
    out.allocator = context.allocator;
    if first_error.kind return out, first_error;
    out.of = NewArray(children.count, *Parent);
    if !children.count return out, .{};

    rows: [..] Parent;
    while true {
        has_row, err := step(s.stmt);
        if err.kind {
            out.rows = rows;
            free_loaded(*out);
            return out, with_sql(err, sql_text(s.stmt));
        }
        if !has_row break;
        item: Parent;
        err = read_model(s.stmt, *item);
        if err.kind {
            out.rows = rows;
            free_loaded(*out);
            return out, err;
        }
        copy_members(s.stmt, *item);
        array_add(*rows, item);
    }
    out.rows = rows;

    #insert #run parent_id_code(Parent, "Parent");
    Key :: #run orm_key_type(Parent);
    slots := new_slots(rows.count, Key);
    for * rows {
        slot := slot_for(slots, parent_id(it));
        slot.used = true;
        slot.id = parent_id(it);
        slot.start = cast(s32) it_index;
    }
    for * children {
        #if #run ends_with(path, ".value.value") {
            has_id := #insert #run tprint("it.%.has_value;", slice(path, 0, path.count - ".value.value".count));
            if !has_id continue;
        }
        id: Key = #insert #run tprint("it.%;", path);
        slot := slot_for(slots, id);
        if slot.used out.of[it_index] = rows.data + slot.start;
    }
    return out, .{};
}
