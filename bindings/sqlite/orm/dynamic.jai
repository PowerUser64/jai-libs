// A filter built while running, for the case `#code` can't serve: search forms and the like, where which conditions
// apply isn't known until then. Everything else should use `#code`, which is checked more closely, costs nothing when
// running and needs no parentheses. Text is built in temporary storage and isn't cached. Values are always bound.

#scope_export

// One typed member per stored column of `T`, named like it. `Users.age > "x"` doesn't compile.
Orm_Columns :: struct(T: Type) {
    #insert #run columns_struct_body(T);
}

// A column of `T` holding a `V`, to compare with values or other columns: `Users.age > 30`.
Orm_Col :: struct(T: Type, V: Type) {
    name: string;
}

// A condition on rows of `T`. The zero value is no condition, which `select_dynamic` refuses unless you asked for it
// with [every_row].
Orm_Expr :: struct(T: Type) {
    sql: string;
    values: [] Sqlite_Value;
    order: string;
    limit := -1;
    offset := 0;
    every: bool;
}

// Which way [sorted] goes.
Orm_Sort_Direction :: enum u8 { ASC; DESC; }

// A condition every row meets, to build on.
every_row :: ($T: Type) -> Orm_Expr(T) {
    out: Orm_Expr(T);
    out.every = true;
    return out;
} @UseResult

operator == :: (a: Orm_Col($T, $V), b: V) -> Orm_Expr(T) #symmetric { return compare(a, "=", b); }
operator != :: (a: Orm_Col($T, $V), b: V) -> Orm_Expr(T) #symmetric { return compare(a, "<>", b); }
operator <  :: (a: Orm_Col($T, $V), b: V) -> Orm_Expr(T) { return compare(a, "<", b); }
operator <= :: (a: Orm_Col($T, $V), b: V) -> Orm_Expr(T) { return compare(a, "<=", b); }
operator >  :: (a: Orm_Col($T, $V), b: V) -> Orm_Expr(T) { return compare(a, ">", b); }
operator >= :: (a: Orm_Col($T, $V), b: V) -> Orm_Expr(T) { return compare(a, ">=", b); }

operator & :: (a: Orm_Expr($T), b: Orm_Expr(T)) -> Orm_Expr(T) { return combine(a, "AND", b); }
operator | :: (a: Orm_Expr($T), b: Orm_Expr(T)) -> Orm_Expr(T) { return combine(a, "OR", b); }
operator ! :: (a: Orm_Expr($T)) -> Orm_Expr(T) {
    out := a;
    out.sql = tprint("(NOT %)", a.sql);
    return out;
}

// All of them, or any of them. With none, the result is no condition, which `select_dynamic` refuses: an empty list of
// conditions shouldn't quietly match every row.
all_of :: (conditions: ..Orm_Expr($T)) -> Orm_Expr(T) {
    out: Orm_Expr(T);
    for conditions out = ifx it_index then out & it else it;
    return out;
} @UseResult

// True when any of `conditions` is. With none, no rows.
any_of :: (conditions: ..Orm_Expr($T)) -> Orm_Expr(T) {
    out: Orm_Expr(T);
    for conditions out = ifx it_index then out | it else it;
    return out;
} @UseResult

// True for a row where this column is NULL.
is_null :: (a: Orm_Col($T, $V)) -> Orm_Expr(T) {
    out: Orm_Expr(T);
    out.sql = tprint("(% IS NULL)", sql_name(a.name));
    return out;
}

// SQL `LIKE`: `%` matches any text and `_` any one character.
matches :: (a: Orm_Col($T, string), pattern: string) -> Orm_Expr(T) {
    return compare(a, "LIKE", pattern);
} @UseResult

// The same condition, with its rows in this order.
sorted :: (q: Orm_Expr($T), by: Orm_Col(T, $V), direction := Orm_Sort_Direction.ASC) -> Orm_Expr(T) {
    out := q;
    term := tprint("%1%2", sql_name(by.name), ifx direction == .DESC then " DESC" else "");
    out.order = ifx q.order then tprint("%, %", q.order, term) else term;
    return out;
} @UseResult

// The same condition, taking at most `limit` rows after skipping `offset`.
limited :: (q: Orm_Expr($T), limit: int, offset := 0) -> Orm_Expr(T) {
    out := q;
    out.limit = limit;
    out.offset = offset;
    return out;
} @UseResult

// The rows matching a condition, in `context.allocator`: free them with `free_rows`.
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
//     insert_id(db, User.{email = "a@x", age = 40});
//
//     Users: Orm_Columns(User);
//     min := 30;
//     name := "a@x";
//     q := Users.age > min;
//     if name q = q & (Users.email == name);    // Parentheses: `&` binds tighter than `==`.
//     rows, err := select_dynamic(db, User, q);
//     defer free_rows(rows);
//     assert(err.kind == .NONE && rows.count == 1);
// }
// ```
select_dynamic :: (db: $D, $T: Type, q: Orm_Expr(T)) -> [] T, Sqlite_Error
#modify { return orm_model_modify(T, D); } {
    empty: [] T;
    if !q.sql && !q.every {
        return empty, orm_error(.MISUSE, tprint("select_dynamic on % has no condition. Use every_row(%) if you mean all of them", T, T));
    }
    COLUMNS :: #run column_list_sql(T);
    TABLE :: #run sql_name(orm_table_name(T));
    sql := dynamic_sql(COLUMNS, TABLE, q.sql, q.order);
    s, err := prepare(orm_db(db), sql);
    if err.kind return empty, with_sql(err, sql);
    defer close(*s);
    for q.values {
        err = bind(s, it_index + 1, it);
        if err.kind return empty, err;
    }
    err = bind(s, q.values.count + 1, q.limit);
    if err.kind return empty, err;
    err = bind(s, q.values.count + 2, q.offset);
    if err.kind return empty, err;

    orm_s: Orm_Stmt;
    orm_s.stmt = s;
    s.handle = null;
    rows, last := collect_rows(*orm_s, T, .{});
    return rows, last;
} @UseResult

// The SQL a condition has become, for logs and tests, in temporary storage.
expr_sql :: (q: Orm_Expr($T)) -> string { return q.sql; } @UseResult

#scope_module

columns_struct_body :: (T: Type) -> string {
    b: String_Builder;
    for columns_for_checks(cast(*Type_Info_Struct) T) {
        name := it.short;
        if find_index_from_left(name, #char ".") >= 0 name = replace(name, ".", "_");
        print_to_builder(*b, "%1: Orm_Col(T, %2) = .{%3};\n", name, value_type_name(T, it), quoted(it.name));
    }
    return builder_to_string(*b);
}

value_type_name :: (T: Type, c: Model_Column) -> string {
    // The struct literal below gives the type without having to spell a user's type here.
    path := c.member;
    if c.nullable return tprint("type_of(T.%.value)", path);
    return tprint("type_of(T.%)", path);
}

compare :: (a: Orm_Col($T, $V), op: string, b: V) -> Orm_Expr(T) {
    out: Orm_Expr(T);
    out.sql = tprint("(% % ?)", sql_name(a.name), op);
    out.values = NewArray(1, Sqlite_Value,, temp);
    out.values[0] = to_sqlite_value(b);
    return out;
}

combine :: (a: Orm_Expr($T), op: string, b: Orm_Expr(T)) -> Orm_Expr(T) {
    out := a;
    out.sql = tprint("(% % %)", a.sql, op, b.sql);
    out.values = NewArray(a.values.count + b.values.count, Sqlite_Value,, temp);
    for a.values out.values[it_index] = it;
    for b.values out.values[a.values.count + it_index] = it;
    return out;
}

to_sqlite_value :: (value: $V) -> Sqlite_Value {
    SHAPE :: #run shape_of(type_info(V));
    out: Sqlite_Value;
    #if SHAPE == .STRING {
        out.type = .TEXT;
        out.text = copy_string(value,, temp);
    } else #if SHAPE == .BYTES {
        out.type = .BLOB;
        out.blob = array_copy(value,, temp);
    } else #if SHAPE == .FLOAT {
        out.type = .FLOAT;
        out.real = cast(float64) value;
    } else #if SHAPE == .BOOL {
        out.type = .INTEGER;
        out.integer = ifx value then 1 else 0;
    } else #if SHAPE == .ID {
        out.type = .INTEGER;
        out.integer = value.value;
    } else #if SHAPE == .INT || SHAPE == .ENUM || SHAPE == .FLAGS {
        out.type = .INTEGER;
        out.integer = cast,no_check(s64) value;
    } else #if SHAPE == .VARIANT {
        Base :: #run base_type(type_info(V));
        return to_sqlite_value(cast(Base) value);
    } else {
        #run compiler_report(tprint("sqlite/orm: a dynamic filter cannot use a %. Use #code, or raw SQL", V));
    }
    return out;
}

dynamic_sql :: (columns: string, table: string, condition: string, order: string) -> string {
    b: String_Builder;
    b.allocator = temp;
    print_to_builder(*b, "SELECT % FROM %", columns, table);
    if condition print_to_builder(*b, " WHERE %", condition);
    if order print_to_builder(*b, " ORDER BY %", order);
    append(*b, " LIMIT ? OFFSET ?");
    return builder_to_string(*b,, temp);
}
