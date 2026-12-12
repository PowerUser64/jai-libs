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
    as_text: bool;     // An enum stored by its name.
    as_json: bool;     // Stored as JSON, so only [is_null] can ask about it.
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
    problem: string;    // Why it can't run, such as an argument [sql_condition] couldn't bind. Each query reports it.
}

// Which way [sorted] goes.
Orm_Sort_Direction :: enum u8 { ASC; DESC; }

// A condition every row meets, to build on.
every_row :: ($T: Type) -> Orm_Expr(T) {
    out: Orm_Expr(T);
    out.every = true;
    return out;
} @UseResult

// A constant on the right is seen as one, since an untyped one of 2^63 or more is about to become a negative s64.
operator == :: (a: Orm_Col($T, $V), $$b: V) -> Orm_Expr(T) #symmetric { #if is_constant(b) { #run check_dynamic_constant(b, "=="); } return compare(a, "=", b); }
operator != :: (a: Orm_Col($T, $V), $$b: V) -> Orm_Expr(T) #symmetric { #if is_constant(b) { #run check_dynamic_constant(b, "!="); } return compare(a, "<>", b); }
operator <  :: (a: Orm_Col($T, $V), $$b: V) -> Orm_Expr(T) { #if is_constant(b) { #run check_dynamic_constant(b, "<"); } return compare(a, "<", b); }
operator <= :: (a: Orm_Col($T, $V), $$b: V) -> Orm_Expr(T) { #if is_constant(b) { #run check_dynamic_constant(b, "<="); } return compare(a, "<=", b); }
operator >  :: (a: Orm_Col($T, $V), $$b: V) -> Orm_Expr(T) { #if is_constant(b) { #run check_dynamic_constant(b, ">"); } return compare(a, ">", b); }
operator >= :: (a: Orm_Col($T, $V), $$b: V) -> Orm_Expr(T) { #if is_constant(b) { #run check_dynamic_constant(b, ">="); } return compare(a, ">=", b); }

operator & :: (a: Orm_Expr($T), b: Orm_Expr(T)) -> Orm_Expr(T) { return combine(a, "AND", b); }
operator | :: (a: Orm_Expr($T), b: Orm_Expr(T)) -> Orm_Expr(T) { return combine(a, "OR", b); }
not_of :: (a: Orm_Expr($T)) -> Orm_Expr(T) {
    out := a;
    if !a.sql {
        // Not every row is no row. No condition stays no condition, which `select_dynamic` refuses.
        if a.every out.sql = "(0)";
        return out;
    }
    out.sql = tprint("(NOT %)", a.sql);
    return out;
}

// True when all of `conditions` are. With none, the result is no condition. It adds nothing to others, and alone `select_dynamic`
// refuses it: an empty list of conditions shouldn't quietly match every row.
all_of :: (conditions: ..Orm_Expr($T)) -> Orm_Expr(T) {
    out: Orm_Expr(T);
    for conditions out = ifx it_index then out & it else it;
    return out;
} @UseResult

// True when any of `conditions` is. With none, no row matches, alone or joined to others, as with an empty list in [is_in].
any_of :: (conditions: ..Orm_Expr($T)) -> Orm_Expr(T) {
    out: Orm_Expr(T);
    if !conditions.count out.sql = "(0)";
    for conditions out = ifx it_index then out | it else it;
    return out;
} @UseResult

// True for a row where this column is NULL.
is_null :: (a: Orm_Col($T, $V)) -> Orm_Expr(T) {
    out: Orm_Expr(T);
    out.sql = tprint("(% IS NULL)", sql_name(a.name));
    return out;
}

// True for a row whose column holds one of these. An empty list matches no row. It's one bound value however long the
// list is.
is_in :: (a: Orm_Col($T, $V), list: [] V) -> Orm_Expr(T) {
    out: Orm_Expr(T);
    if a.as_json out.problem = json_column_compared(a.name);
    out.sql = tprint("(% IN (SELECT value FROM json_each(?)))", sql_name(a.name));
    b: String_Builder;
    b.allocator = temp;
    append(*b, "[");
    for list {
        if it_index append(*b, ",");
        append_dynamic_value(*b, a, it);
    }
    append(*b, "]");
    out.values = NewArray(1, Sqlite_Value,, temp);
    out.values[0].type = .TEXT;
    out.values[0].text = builder_to_string(*b,, temp);
    return out;
} @UseResult

// A condition in raw SQL, for what columns can't say, such as `EXISTS` on another table or a full-text match. Each `?` is
// bound to one of `args`, which can be numbers, text, blobs, bools, `Orm_Id`, `Orm_Nullable`, `Apollo_Time` and distinct
// types of those. The wrong number of them, or any other type, is an error from `select_dynamic`. So is `?1` or `:name`,
// which can't survive being joined to other conditions. The text is yours, so never build it from outside input.
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// Doc :: struct @table(docs) { id: s64; @primary_key title: string; }
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_table(db, Doc);
//     insert_id(db, Doc.{title = "a"});
//     Docs: Orm_Columns(Doc);
//     tag := 7;
//     q := every_row(Doc) & sql_condition(Doc, "id IN (SELECT 1 WHERE ? = 7)", tag);
//     rows, err := select_dynamic(db, Doc, q & (Docs.title == "a"));
//     defer free_rows(rows);
//     assert(err.kind == .NONE && rows.count == 1);
// }
// ```
sql_condition :: ($T: Type, text: string, args: ..Any, $call := #caller_code) -> Orm_Expr(T) #expand {
    #insert #run Json.constants_check_code(call, "sql_condition", 2);
    return condition_of_sql(T, text, ..args);
} @UseResult

#scope_module

condition_of_sql :: ($T: Type, text: string, args: ..Any) -> Orm_Expr(T) {
    out: Orm_Expr(T);
    out.sql = tprint("(%)", text);
    named := named_parameter_in(text);
    if named {
        out.problem = tprint("sql_condition: write a plain `?`, not `%`. Numbered or named parameters would bind the wrong values once this is joined to another condition", named);
        return out;
    }
    out.values = NewArray(args.count, Sqlite_Value,, temp);
    for args {
        value, ok := any_to_sqlite_value(it);
        if !ok {
            out.problem = tprint("sql_condition: argument % is a %, which can't be bound", it_index + 1, type_name_of(it.type));
            break;
        }
        out.values[it_index] = value;
    }
    return out;
}

#scope_export

// True for a row whose text has `part` somewhere in it, as typed: `%` and `_` in it are just characters, unlike in [matches].
// Upper and lower case are the same for ASCII letters, as in `LIKE`. Every text contains "".
//
// ```jai
// #import "Basic";
// #import "sqlite";
// #import "sqlite/orm";
//
// Doc :: struct @table(docs) { id: s64; @primary_key title: string; }
//
// main :: () {
//     db := open_database(":memory:");
//     defer close(*db);
//     create_table(db, Doc);
//     insert_id(db, Doc.{title = "100% sure"});
//     insert_id(db, Doc.{title = "1000 ways"});
//     Docs: Orm_Columns(Doc);
//     typed := "100%";
//     n, err := count_dynamic(db, Doc, contains_text(Docs.title, typed));
//     assert(err.kind == .NONE && n == 1);
//     n, err = count(db, Doc, #code contains_text(it.title, typed));    // The same in a #code filter.
//     assert(err.kind == .NONE && n == 1);
// }
// ```
contains_text :: (a: Orm_Col($T, string), part: string) -> Orm_Expr(T) {
    out := compare(a, "LIKE", part);
    out.sql = contains_text_sql(sql_name(a.name), "?");
    return out;
} @UseResult

// SQL `LIKE`: `%` matches any text and `_` any one character. For text that a user typed, see [contains_text].
matches :: (a: Orm_Col($T, string), pattern: string) -> Orm_Expr(T) {
    return compare(a, "LIKE", pattern);
} @UseResult

// The same condition, with its rows in this order.
sorted :: (q: Orm_Expr($T), by: Orm_Col(T, $V), direction := Orm_Sort_Direction.ASC) -> Orm_Expr(T) {
    out := q;
    if !out.problem {
        if by.as_json out.problem = tprint("\"%\" is a @json column, and its text has another order than its value. Set `order` yourself, as in `q.order = \"% ->> '$'\"`", by.name, by.name);
        else out.problem = no_order_problem(by);
    }
    term := tprint("%1%2", sql_name(by.name), ifx direction == .DESC then " DESC" else "");
    out.order = ifx q.order then tprint("%, %", q.order, term) else term;
    return out;
} @UseResult

// The same condition, taking at most `limit` rows after skipping `offset`.
limited :: (q: Orm_Expr($T), limit: int, offset := 0, $call := #caller_code) -> Orm_Expr(T) #expand {
    #insert #run Json.constant_check_code(type_info(int), call, "limited", "limit", 1);
    #insert #run Json.constant_check_code(type_info(int), call, "limited", "offset", 2);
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
#modify { ok, message := orm_model_modify(T, D); return ok, message; } {
    empty: [] T;
    if q.problem return empty, orm_error(.MISUSE, q.problem);
    if !q.sql && !q.every {
        return empty, orm_error(.MISUSE, tprint("select_dynamic on % has no condition. Use every_row(%) if you mean all of them", T, T));
    }
    COLUMNS :: #run column_list_sql(T);
    TABLE :: #run sql_name(orm_table_name(T));
    sql := dynamic_sql(COLUMNS, TABLE, q.sql, q.order);
    s, err := prepare(orm_db(db), sql);
    if err.kind return empty, with_sql(err, sql);
    defer close(*s);
    if parameter_count(s) != q.values.count + 2 {
        return empty, orm_error(.RANGE, tprint("this condition takes % parameter(s), and has % (in: %)", parameter_count(s) - 2, q.values.count, sql));
    }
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

// How many rows match a condition, ignoring its order and limit: the total for a page of results from [select_dynamic].
count_dynamic :: (db: $D, $T: Type, q: Orm_Expr(T)) -> int, Sqlite_Error
#modify { ok, message := orm_model_modify(T, D); return ok, message; } {
    if q.problem return 0, orm_error(.MISUSE, q.problem);
    if !q.sql && !q.every {
        return 0, orm_error(.MISUSE, tprint("count_dynamic on % has no condition. Use every_row(%) if you mean all of them", T, T));
    }
    sql := tprint("SELECT count(*) FROM %", #run sql_name(orm_table_name(T)));
    if q.sql sql = tprint("% WHERE %", sql, q.sql);
    s, err := prepare(orm_db(db), sql);
    if err.kind return 0, with_sql(err, sql);
    defer close(*s);
    if parameter_count(s) != q.values.count {
        return 0, orm_error(.RANGE, tprint("this condition takes % parameter(s), and has % (in: %)", parameter_count(s), q.values.count, sql));
    }
    for q.values {
        err = bind(s, it_index + 1, it);
        if err.kind return 0, err;
    }
    has_row:, err = step(s);
    if err.kind return 0, with_sql(err, sql);
    return column(s, 0, int), .{};
} @UseResult

// The SQL a condition has become, for logs and tests, in temporary storage.
expr_sql :: (q: Orm_Expr($T)) -> string { return q.sql; } @UseResult

#scope_module

columns_struct_body :: (T: Type) -> string {
    b: String_Builder;
    // A condition can look at any column of the table, whatever an Orm_Partial reads.
    table := T;
    if is_partial(T) table = partial_parent(T);
    for columns_for_checks(cast(*Type_Info_Struct) table) {
        name := it.short;
        if find_index_from_left(name, #char ".") >= 0 name = replace(name, ".", "_");
        print_to_builder(*b, "%1: Orm_Col(T, %2) = .{%3, %4, %5};\n", name, value_type_name(T, it), quoted(it.name), it.as_text, it.as_json);
    }
    return builder_to_string(*b);
}

value_type_name :: (T: Type, c: Model_Column) -> string {
    // The struct literal below gives the type without having to spell a user's type here.
    path := c.member;
    owner := ifx is_partial(T) then "T.T" else "T";
    if c.nullable return tprint("type_of(%.%.value)", owner, path);
    return tprint("type_of(%.%)", owner, path);
}

// Only an s64 can have got such a constant. It isn't below zero yet, though its bits are.
check_dynamic_constant :: ($value: $V, operator_name: string) {
    #if V == s64 {
        bits := cast,no_check(s64) value;
        // On the official compiler 2^63 is below zero here: see check_constant in filter.jai. There a negative constant has to come in a variable.
        #if #exists(BUILD_OS) { #if value < 0 return; }
        as_written := cast,no_check(u64) bits;
        if bits < 0 compiler_report(tprint("sqlite/orm: a column % a constant of 2^63 or more, %. No s64 is that large, and here it would be %. The comparison is in the program's code that this was made for", operator_name, as_written, bits));
    }
}

json_column_compared :: (name: string) -> string {
    return tprint("\"%\" is a @json column, and its text isn't its value. Use sql_condition with ->>, as in sql_condition(T, \"% ->> '$' = ?\", value)", name, name);
}

compare :: (a: Orm_Col($T, $V), op: string, b: V) -> Orm_Expr(T) {
    out: Orm_Expr(T);
    if a.as_json out.problem = json_column_compared(a.name);
    else if op[0] == #char ">" || (op[0] == #char "<" && op != "<>") out.problem = no_order_problem(a);
    if is_not_a_number(b) out.problem = nan_error(tprint("what % is compared with", a.name)).message;
    out.sql = tprint("(% % ?)", sql_name(a.name), op);
    out.values = NewArray(1, Sqlite_Value,, temp);
    out.values[0] = to_sqlite_value(b);
    #if #run is_enum_type(type_info(V)) {
        if a.as_text {
            out.values[0] = .{};
            out.values[0].type = .TEXT;
            out.values[0].text = tprint("%", b);
        }
    }
    return out;
}

// Why SQLite's order isn't the values' own, or "".
no_order_problem :: (a: Orm_Col($T, $V)) -> string {
    #if #run is_integer_of_bits(type_info(V)) return tprint("\"%\" is a u64 stored as its bits, which are a negative number in SQLite from 2^63 on, so its order would be wrong. Use sql_condition, or for an order set `order` yourself, as in `q.order = \"% < 0, %\"`", a.name, a.name, a.name);
    #if #run is_enum_type(type_info(V)) {
        if a.as_text return tprint("\"%\" is an enum stored by its name, so SQLite would order it by the alphabet. Store it as a number, or use sql_condition", a.name);
        #if #run has_top_bit(type_info(V)) return tprint("\"%\" has a value of 2^63 or more, which SQLite has as a negative number, so its order would be wrong. Use sql_condition", a.name);
    }
    return "";
}

// [is_u64] takes anything, and this only an integer: an enum has its own problem.
is_integer_of_bits :: (t: *Type_Info) -> bool {
    if is_poly(t, type_info(Orm_Id(Orm_Nullable(int)))) return is_id_of_bits(t);
    base := t;
    while base.type == .VARIANT base = (cast(*Type_Info_Variant) base).variant_of;
    return base.type == .INTEGER && is_u64(base);
}

combine :: (a: Orm_Expr($T), op: string, b: Orm_Expr(T)) -> Orm_Expr(T) {
    out := a;
    if !out.problem out.problem = b.problem;
    if !a.sql || !b.sql {
        // `every_row`, or a zero value, is what a search form starts from. Each adds nothing to a condition, except
        // that anything OR every row is every row.
        if (a.every && !a.sql || b.every && !b.sql) && op == "OR" {
            out.sql = "";
            out.values = .[];
            out.every = true;
            return out;
        }
        if !a.sql {
            out.sql = b.sql;
            out.values = b.values;
        }
        out.every = a.every || b.every;
        return out;
    }
    out.sql = tprint("(% % %)", a.sql, op, b.sql);
    out.values = NewArray(a.values.count + b.values.count, Sqlite_Value,, temp);
    for a.values out.values[it_index] = it;
    for b.values out.values[a.values.count + it_index] = it;
    return out;
}

// The first parameter in SQL that isn't a plain `?`, outside strings and comments, or nothing.
named_parameter_in :: (sql: string) -> string {
    is_name :: (c: u8) -> bool {
        return (c >= #char "0" && c <= #char "9") || (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || c == #char "_";
    }
    i := 0;
    while i < sql.count {
        c := sql[i];
        if c == #char "'" || c == #char "\"" || c == #char "`" {
            i += 1;
            while i < sql.count && sql[i] != c i += 1;
            i += 1;
        } else if c == #char "[" {
            while i < sql.count && sql[i] != #char "]" i += 1;
            i += 1;
        } else if c == #char "-" && i + 1 < sql.count && sql[i + 1] == #char "-" {
            while i < sql.count && sql[i] != #char "\n" i += 1;
        } else if c == #char "/" && i + 1 < sql.count && sql[i + 1] == #char "*" {
            i += 2;
            while i + 1 < sql.count && !(sql[i] == #char "*" && sql[i + 1] == #char "/") i += 1;
            i += 2;
        } else if c == #char "?" || c == #char ":" || c == #char "@" || c == #char "$" {
            j := i + 1;
            while j < sql.count && is_name(sql[j]) j += 1;
            if j > i + 1 return slice(sql, i, j - i);
            i += 1;
        } else {
            i += 1;
        }
    }
    return "";
}

any_to_sqlite_value :: (a: Any) -> Sqlite_Value, ok: bool {
    out: Sqlite_Value;
    t := a.type;
    p := a.value_pointer;
    while t != type_info(Apollo_Time) && t.type == .VARIANT t = (cast(*Type_Info_Variant) t).variant_of;
    if t == type_info(Apollo_Time) {
        out.type = .INTEGER;
        out.integer = to_milliseconds((cast(*Apollo_Time) p).* - APOLLO_TIME_FOR_JAN_1_1970);
        return out, true;
    }
    inner: Any;
    inner.value_pointer = p;
    if t.type == {
        case .INTEGER;
            info := cast(*Type_Info_Integer) t;
            out.type = .INTEGER;
            if t.runtime_size == {
                case 1; out.integer = ifx info.signed then cast(s64) (cast(*s8) p).* else cast(s64) (cast(*u8) p).*;
                case 2; out.integer = ifx info.signed then cast(s64) (cast(*s16) p).* else cast(s64) (cast(*u16) p).*;
                case 4; out.integer = ifx info.signed then cast(s64) (cast(*s32) p).* else cast(s64) (cast(*u32) p).*;
                case;   out.integer = (cast(*s64) p).*;
            }
        case .ENUM;
            inner.type = (cast(*Type_Info_Enum) t).internal_type;
            result, ok := any_to_sqlite_value(inner);
            return result, ok;
        case .BOOL;
            out.type = .INTEGER;
            out.integer = ifx (cast(*bool) p).* then 1 else 0;
        case .FLOAT;
            out.type = .FLOAT;
            out.real = ifx t.runtime_size == 4 then cast(float64) (cast(*float32) p).* else (cast(*float64) p).*;
        case .STRING;
            out.type = .TEXT;
            out.text = copy_string((cast(*string) p).*,, temp);
        case .ARRAY;
            info := cast(*Type_Info_Array) t;
            if info.element_type != type_info(u8) return out, false;
            bytes: [] u8;
            if info.array_type == .FIXED {
                bytes.data = cast(*u8) p;
                bytes.count = info.array_count;
            } else {
                bytes = (cast(*[] u8) p).*;
            }
            out.type = .BLOB;
            out.blob = array_copy(bytes,, temp);
        case .STRUCT;
            if is_poly(t, type_info(Orm_Id(Orm_Nullable(int)))) {
                inner.type = id_key_type(t);
                result, ok := any_to_sqlite_value(inner);
                return result, ok;
            }
            if is_poly(t, type_info(Orm_Nullable(int))) {
                info := cast(*Type_Info_Struct) t;
                has_value := (cast(*bool) ((cast(*u8) p) + info.members[1].offset_in_bytes)).*;
                if !has_value return out, true;
                inner.type = info.members[0].type;
                result, ok := any_to_sqlite_value(inner);
                return result, ok;
            }
            return out, false;
        case;
            return out, false;
    }
    return out, true;
}

type_name_of :: (t: *Type_Info) -> string {
    if t.type == {
        case .STRUCT; return (cast(*Type_Info_Struct) t).name;
        case .ARRAY;  return "array of something other than u8";
        case .POINTER; return "pointer";
        case .ANY;    return "Any";
    }
    return "value of an unsupported type";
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
        out.integer = ifx value then cast(s64) 1 else 0;
    } else #if SHAPE == .ID {
        return to_sqlite_value(value.value);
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

append_dynamic_value :: (b: *String_Builder, a: Orm_Col($T, $V), value: V) {
    #if #run is_enum_type(type_info(V)) {
        if a.as_text {
            append_json_string(b, tprint("%", value));
            return;
        }
    }
    append_json_value(b, value, by_bits = true);    // It has the column's own type.
}

is_enum_type :: (t: *Type_Info) -> bool {
    while t.type == .VARIANT t = (cast(*Type_Info_Variant) t).variant_of;
    return t.type == .ENUM;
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
