// One procedure per Jai type reads and binds its values, shared by every model, so the per-model code is just a list
// of calls. NULL into a non-Orm_Nullable member, or a value of the wrong storage class, is an error value: never a zero.

#scope_export

// Reads a result column into a value. `label` names it in errors. Strings and blobs borrow from SQLite, like `column`.
read_value :: (s: Sqlite_Stmt, index: int, out: *$V, label: string) -> Sqlite_Error {
    SHAPE :: #run shape_of(type_info(V));
    #if SHAPE == .NULLABLE {
        if column_type(s, index) == .NULL {
            out.has_value = false;
            return .{};
        }
        out.has_value = true;
        return read_value(s, index, *out.value, label);
    } else {
        stored := column_type(s, index);
        if stored == .NULL return null_error(label);
        #if SHAPE == .ID {
            #if type_of(out.value) == string {
                if stored != .TEXT return storage_error(label, stored, "text");
                out.value = column(s, index, string);
            } else {
                if stored != .INTEGER return storage_error(label, stored, "an integer");
                out.value = column(s, index, s64);
            }
        } else #if SHAPE == .BOOL {
            if stored != .INTEGER return storage_error(label, stored, "an integer");
            out.* = column(s, index, s64) != 0;
        } else #if SHAPE == .INT {
            if stored != .INTEGER return storage_error(label, stored, "an integer");
            raw := column(s, index, s64);
            #if V == u64 {
                out.* = cast,no_check(u64) raw;
            } else {
                out.* = cast,no_check(V) raw;
                if cast,no_check(s64) out.* != raw return range_error(label, raw, V);
            }
        } else #if SHAPE == .FLOAT {
            if stored != .FLOAT && stored != .INTEGER return storage_error(label, stored, "a number");
            out.* = cast(V) column(s, index, float64);
        } else #if SHAPE == .STRING {
            if stored != .TEXT && stored != .BLOB return storage_error(label, stored, "text");
            out.* = column(s, index, string);
        } else #if SHAPE == .BYTES {
            if stored != .BLOB && stored != .TEXT return storage_error(label, stored, "a blob");
            out.* = column(s, index, [] u8);
        } else #if SHAPE == .FIXED {
            if stored != .BLOB return storage_error(label, stored, "a blob");
            bytes := column(s, index, [] u8);
            if bytes.count != size_of(V) return length_error(label, bytes.count, size_of(V));
            memcpy(out, bytes.data, size_of(V));
        } else #if SHAPE == .ENUM {
            if stored != .INTEGER return storage_error(label, stored, "an integer");
            raw := column(s, index, s64);
            if !enum_has_value(type_info(V), raw) return enum_error(label, raw, V);
            out.* = cast,no_check(V) raw;
        } else #if SHAPE == .FLAGS {
            if stored != .INTEGER return storage_error(label, stored, "an integer");
            out.* = cast,no_check(V) column(s, index, s64);
        } else #if SHAPE == .APOLLO {
            if stored != .INTEGER return storage_error(label, stored, "an integer");
            out.* = APOLLO_TIME_FOR_JAN_1_1970 + milliseconds_to_apollo(column(s, index, s64));
        } else #if SHAPE == .VARIANT {
            Base :: #run base_type(type_info(V));
            return read_value(s, index, cast(*Base) out, label);
        } else #if SHAPE == .CODEC {
            probe: V = ---;
            raw: type_of(V.sql_encode(probe));
            err := read_value(s, index, *raw, label);
            if err.kind return err;
            out.* = V.sql_decode(raw);
        } else {
            #run compiler_report(tprint("sqlite/orm: cannot read a column into a %", V));
        }
        return .{};
    }
}

// Binds a value to a parameter: anything [read_value] reads, and NULL for an empty Orm_Nullable.
bind_value :: (s: Sqlite_Stmt, index: int, value: $V) -> Sqlite_Error {
    SHAPE :: #run shape_of(type_info(V));
    #if SHAPE == .NULLABLE {
        if !value.has_value return bind(s, index, SQL_NULL);
        return bind_value(s, index, value.value);
    } else #if SHAPE == .ID {
        return bind(s, index, value.value);
    } else #if SHAPE == .BOOL {
        return bind(s, index, value);
    } else #if SHAPE == .INT || SHAPE == .ENUM || SHAPE == .FLAGS {
        raw: s64 = cast,no_check(s64) value;
        return bind(s, index, raw);
    } else #if SHAPE == .FLOAT {
        return bind(s, index, cast(float64) value);
    } else #if SHAPE == .STRING {
        return bind(s, index, value);
    } else #if SHAPE == .BYTES {
        return bind(s, index, value);
    } else #if SHAPE == .FIXED {
        copy := value;
        view: [] u8;
        view.data = cast(*u8) *copy;
        view.count = size_of(V);
        return bind(s, index, view);
    } else #if SHAPE == .APOLLO {
        raw := to_milliseconds(value - APOLLO_TIME_FOR_JAN_1_1970);
        return bind(s, index, raw);
    } else #if SHAPE == .VARIANT {
        Base :: #run base_type(type_info(V));
        return bind_value(s, index, cast(Base) value);
    } else #if SHAPE == .CODEC {
        return bind_value(s, index, V.sql_encode(value));
    } else #if V == Sql_Null || V == Sqlite_Value {
        return bind(s, index, value);
    } else {
        #run compiler_report(tprint("sqlite/orm: cannot bind a %", V));
    }
}

#scope_module

Value_Shape :: enum u8 { BAD; NULLABLE; ID; BOOL; INT; FLOAT; STRING; BYTES; FIXED; ENUM; FLAGS; APOLLO; VARIANT; CODEC; }

shape_of :: (t: *Type_Info) -> Value_Shape {
    if t == type_info(Apollo_Time) return .APOLLO;
    if t.type == {
        case .BOOL;    return .BOOL;
        case .INTEGER; return .INT;
        case .FLOAT;   return .FLOAT;
        case .STRING;  return .STRING;
        case .VARIANT; return .VARIANT;
        case .ENUM;
            info := cast(*Type_Info_Enum) t;
            return ifx info.enum_type_flags & .FLAGS then Value_Shape.FLAGS else .ENUM;
        case .ARRAY;
            info := cast(*Type_Info_Array) t;
            if info.array_type == .FIXED {
                if info.element_type.type == .INTEGER || info.element_type.type == .FLOAT return .FIXED;
            } else if info.array_type == .VIEW && info.element_type == type_info(u8) {
                return .BYTES;
            }
        case .STRUCT;
            if is_poly(t, type_info(Orm_Nullable(int))) return .NULLABLE;
            if is_poly(t, type_info(Orm_Id(Orm_Nullable(int)))) return .ID;
            info := cast(*Type_Info_Struct) t;
            if find_constant(info, "sql_encode") && find_constant(info, "sql_decode") return .CODEC;
    }
    return .BAD;
}

base_type :: (t: *Type_Info) -> Type {
    variant := cast(*Type_Info_Variant) t;
    return type_of_info(variant.variant_of);
}

enum_has_value :: (t: *Type_Info, raw: s64) -> bool {
    for (cast(*Type_Info_Enum) t).values if it == raw return true;
    return false;
}

null_error :: (label: string) -> Sqlite_Error {
    return orm_error(.MISMATCH, tprint("%: the value is NULL, but the member is not Orm_Nullable", label));
}

storage_error :: (label: string, stored: Sqlite_Column_Type, wanted: string) -> Sqlite_Error {
    return orm_error(.MISMATCH, tprint("%: the value is %, but the member needs %", label, stored, wanted));
}

range_error :: (label: string, raw: s64, V: Type) -> Sqlite_Error {
    return orm_error(.MISMATCH, tprint("%: the value % does not fit in a %", label, raw, V));
}

length_error :: (label: string, count: int, wanted: int) -> Sqlite_Error {
    return orm_error(.MISMATCH, tprint("%: the blob has % bytes, but the member holds %", label, count, wanted));
}

enum_error :: (label: string, raw: s64, V: Type) -> Sqlite_Error {
    return orm_error(.MISMATCH, tprint("%: % is not a value of %", label, raw, V));
}

// An enum stored by name (@as_text).
read_enum_text :: (s: Sqlite_Stmt, index: int, out: *$V, label: string) -> Sqlite_Error {
    #if #run is_poly(type_info(V), type_info(Orm_Nullable(int))) {
        if column_type(s, index) == .NULL {
            out.has_value = false;
            return .{};
        }
        out.has_value = true;
        return read_enum_text(s, index, *out.value, label);
    } else {
        stored := column_type(s, index);
        if stored == .NULL return null_error(label);
        if stored != .TEXT return storage_error(label, stored, "text");
        text := column(s, index, string);
        info := type_info(V);
        for info.names {
            if it == text {
                out.* = cast,no_check(V) info.values[it_index];
                return .{};
            }
        }
        return orm_error(.MISMATCH, tprint("%: \"%\" is not a value of %", label, text, V));
    }
}

bind_enum_text :: (s: Sqlite_Stmt, index: int, value: $V) -> Sqlite_Error {
    #if #run is_poly(type_info(V), type_info(Orm_Nullable(int))) {
        if !value.has_value return bind(s, index, SQL_NULL);
        return bind_enum_text(s, index, value.value);
    } else {
        info := type_info(V);
        raw: s64 = cast,no_check(s64) value;
        for info.values if it == raw return bind(s, index, info.names[it_index]);
        return orm_error(.MISMATCH, tprint("% is not a value of %, so it has no name to store", raw, V));
    }
}

// An enum for a column of its numbers. One without a name couldn't be read again: see read_value.
bind_enum_number :: (s: Sqlite_Stmt, index: int, value: $V, label: string) -> Sqlite_Error {
    SHAPE :: #run shape_of(type_info(V));
    #if SHAPE == .NULLABLE {
        if value.has_value return bind_enum_number(s, index, value.value, label);
    } else #if SHAPE == .VARIANT {
        Base :: #run base_type(type_info(V));
        return bind_enum_number(s, index, cast(Base) value, label);
    } else #if SHAPE == .ENUM {
        raw: s64 = cast,no_check(s64) value;
        if !enum_has_value(type_info(V), raw) return orm_error(.MISMATCH, tprint("%: % is not a value of %, so the row couldn't be read again", label, raw, V));
    }
    return bind_value(s, index, value);
}

// An enum for a comparison with one inside JSON, where it's stored by name.
bind_json_enum :: (s: Sqlite_Stmt, index: int, value: $V, $enums: Json.Json_Enums) -> Sqlite_Error {
    #if #run is_poly(type_info(V), type_info(Orm_Nullable(int))) {
        if !value.has_value return bind(s, index, SQL_NULL);
        return bind_json_enum(s, index, value.value, enums);
    } else {
        info := type_info(V);
        raw: s64 = cast,no_check(s64) value;
        for info.values if it == raw return bind(s, index, Json.json_enum_name(info.names[it_index], enums,, temp));
        if is_huge_enum(value) return huge_enum_error("an enum", cast,no_check(u64) value);
        return bind(s, index, raw);    // One without a name is stored as its number.
    }
}

orm_error :: (code: Sqlite_Error_Kind, message: string) -> Sqlite_Error {
    e: Sqlite_Error;
    e.kind = code;
    e.code = cast(s32) code;
    e.message = message;
    return e;
}

// Adds the SQL to a message, for failures to prepare or run a generated statement.
with_sql :: (err: Sqlite_Error, sql: string) -> Sqlite_Error {
    if !err.kind || err.kind == .DONE return err;
    out := without_path_error(err);
    if out.message != err.message return out;
    out.message = tprint("% (in: %)", err.message, sql);
    return out;
}

// What the ORM's own SQL found, without the words around it: see error_where.
without_path_error :: (err: Sqlite_Error) -> Sqlite_Error {
    OWN :: "bad JSON path: 'orm: ";
    if !begins_with(err.message, OWN) return err;
    return orm_error(.MISMATCH, replace(slice(err.message, OWN.count, err.message.count - OWN.count - 1), "''", "'",, temp));
}

// A string or [] u8, seen as bytes: they share a layout. In place, so one procedure serves every member.
copy_view :: (p: *void) {
    view := cast(*string) p;
    if !view.count {
        view.* = "";
        return;
    }
    out: string;
    out.data = alloc(view.count);
    out.count = view.count;
    memcpy(out.data, view.data, view.count);
    view.* = out;
}

// A row for a result that found nothing: all zero, not even its defaults, so that freeing it has nothing to trip on.
no_row :: ($T: Type) -> T {
    out: T = ---;
    memset(*out, 0, size_of(T));
    return out;
}
