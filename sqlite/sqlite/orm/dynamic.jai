// A filter built while running, for the case `#code` can't serve: search forms and the like, where which conditions
// apply isn't known until then. Everything else should use `#code`, which is checked more closely, costs nothing when
// running and needs no parentheses. Text is built in temporary storage and isn't cached. Values are always bound.
//
//     Users: Columns(User);
//     q := Users.age > min;
//     if name q = q & (Users.name == name);       // Parentheses: `&` binds tighter than `==`.
//     rows, err := select_dynamic(db, User, q);

#scope_export

// One typed member per stored column of `T`, named like it. `Users.age > "x"` doesn't compile.
Columns :: struct(T: Type) {
    #insert #run columns_struct_body(T);
}

Col :: struct(T: Type, V: Type) {
    name: string;
}

// A condition on rows of `T`. The zero value is no condition, which `select_dynamic` refuses unless you asked for it
// with [every_row].
Expr :: struct(T: Type) {
    sql: string;
    values: [] Sqlite_Value;
    order: string;
    limit := -1;
    offset := 0;
    every: bool;
}

Sort_Direction :: enum u8 { ASC; DESC; }

every_row :: ($T: Type) -> Expr(T) {
    out: Expr(T);
    out.every = true;
    return out;
}

operator == :: (a: Col($T, $V), b: V) -> Expr(T) #symmetric { return compare(a, "=", b); }
operator != :: (a: Col($T, $V), b: V) -> Expr(T) #symmetric { return compare(a, "<>", b); }
operator <  :: (a: Col($T, $V), b: V) -> Expr(T) { return compare(a, "<", b); }
operator <= :: (a: Col($T, $V), b: V) -> Expr(T) { return compare(a, "<=", b); }
operator >  :: (a: Col($T, $V), b: V) -> Expr(T) { return compare(a, ">", b); }
operator >= :: (a: Col($T, $V), b: V) -> Expr(T) { return compare(a, ">=", b); }

operator & :: (a: Expr($T), b: Expr(T)) -> Expr(T) { return combine(a, "AND", b); }
operator | :: (a: Expr($T), b: Expr(T)) -> Expr(T) { return combine(a, "OR", b); }
operator ! :: (a: Expr($T)) -> Expr(T) {
    out := a;
    out.sql = tprint("(NOT %)", a.sql);
    return out;
}

// All of them, or any of them. With none, the result is no condition, which `select_dynamic` refuses: an empty list of
// conditions shouldn't quietly match every row.
all_of :: (conditions: ..Expr($T)) -> Expr(T) {
    out: Expr(T);
    for conditions out = ifx it_index then out & it else it;
    return out;
}

any_of :: (conditions: ..Expr($T)) -> Expr(T) {
    out: Expr(T);
    for conditions out = ifx it_index then out | it else it;
    return out;
}

is_null :: (a: Col($T, $V)) -> Expr(T) {
    out: Expr(T);
    out.sql = tprint("(% IS NULL)", sql_name(a.name));
    return out;
}

matches :: (a: Col($T, string), pattern: string) -> Expr(T) {
    return compare(a, "LIKE", pattern);
}

sorted :: (q: Expr($T), by: Col(T, $V), direction := Sort_Direction.ASC) -> Expr(T) {
    out := q;
    term := tprint("%1%2", sql_name(by.name), ifx direction == .DESC then " DESC" else "");
    out.order = ifx q.order then tprint("%, %", q.order, term) else term;
    return out;
}

limited :: (q: Expr($T), limit: int, offset := 0) -> Expr(T) {
    out := q;
    out.limit = limit;
    out.offset = offset;
    return out;
}

// The rows matching a condition, in `context.allocator`: free them with [free_rows].
select_dynamic :: (db: $D, $T: Type, q: Expr(T)) -> [] T, Sqlite_Error
#modify { return orm_model_modify(T, D); } {
    empty: [] T;
    if !q.sql && !q.every {
        return empty, orm_error(.MISUSE, tprint("select_dynamic on % has no condition. Use every_row(%) if you mean all of them", T, T));
    }
    COLUMNS :: #run column_list_sql(T);
    TABLE :: #run sql_name(orm_table_name(T));
    sql := dynamic_sql(COLUMNS, TABLE, q.sql, q.order);
    s, err := prepare(orm_db(db), sql);
    if err.code return empty, with_sql(err, sql);
    defer finalize(*s);
    for q.values {
        err = bind(s, it_index + 1, it);
        if err.code return empty, err;
    }
    err = bind(s, q.values.count + 1, q.limit);
    if err.code return empty, err;
    err = bind(s, q.values.count + 2, q.offset);
    if err.code return empty, err;

    orm_s: Orm_Stmt;
    orm_s.stmt = s;
    s.handle = null;
    rows, last := collect_rows(*orm_s, T, .{});
    return rows, last;
}

// The SQL a condition has become, for logs and tests, in temporary storage.
expr_sql :: (q: Expr($T)) -> string { return q.sql; }

#scope_module

columns_struct_body :: (T: Type) -> string {
    b: String_Builder;
    for columns_for_checks(cast(*Type_Info_Struct) T) {
        name := it.short;
        if find_index_from_left(name, #char ".") >= 0 name = replace(name, ".", "_");
        print_to_builder(*b, "%1: Col(T, %2) = .{%3};\n", name, value_type_name(T, it), quoted(it.name));
    }
    return builder_to_string(*b);
}

value_type_name :: (T: Type, c: Model_Column) -> string {
    // The struct literal below gives the type without having to spell a user's type here.
    path := c.member;
    if c.nullable return tprint("type_of(T.%.value)", path);
    return tprint("type_of(T.%)", path);
}

compare :: (a: Col($T, $V), op: string, b: V) -> Expr(T) {
    out: Expr(T);
    out.sql = tprint("(% % ?)", sql_name(a.name), op);
    out.values = NewArray(1, Sqlite_Value,, temp);
    out.values[0] = to_sqlite_value(b);
    return out;
}

combine :: (a: Expr($T), op: string, b: Expr(T)) -> Expr(T) {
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
