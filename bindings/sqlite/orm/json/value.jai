// A value that can hold any JSON, for the parts of a document whose shape a program doesn't know.

#scope_export

// Any JSON. The zero value is `null`. Look inside it with [json_find] and [json_as], or at its members.
//
// It keeps what the text had: the order of an object's members, members of the same name, and numbers as they were
// written, so `1.50` stays `1.50` and an integer of any length keeps its digits.
Orm_Json :: struct {
    kind: Orm_Json_Kind;
    boolean: bool;
    text: string;             // A STRING's text, or a NUMBER's digits as JSON has them.
    items: [..] Orm_Json;     // An ARRAY's items, or an OBJECT's members, each with its `key`.
    key: string;              // As a member of an object: its name.
}

// What an [Orm_Json] holds.
Orm_Json_Kind :: enum u8 { NULL; BOOL; NUMBER; STRING; ARRAY; OBJECT; }

// Any value that a `@json` member can have, as an [Orm_Json]. `problem` says why it can't be, and is "" if it can: infinity has
// no form in JSON. It comes from `context.allocator`: free it with `free_row`, or write `,, temp` at the call.
make_json :: (value: $T, $call := #caller_code) -> Orm_Json, problem: string #expand {
    #insert #run constant_check_code(type_info(T), call, "make_json", "value", 0, from = "");
    made, why := made_json(value);
    return made, why;
}

#scope_module

made_json :: (value: $T) -> Orm_Json, problem: string {
    copy := value;
    text, problem := json_text(*copy);
    out: Orm_Json;
    if problem return out, problem;
    out, problem = parse_json(text);
    return out, problem;
}

#scope_export

// For the ORM's macros too. An untyped constant of 2^63 or more is a negative s64 by the time it gets here. Before that it isn't below zero, so that's where to look:
// in the caller's scope.
constant_check_code :: (type: *Type_Info, call: Code, procedure: string, parameter: string, position: int, from := "Json.") -> string {
    if type != type_info(s64) return "";
    argument := argument_of(call, parameter, position);
    if !argument || argument.kind == .UNARY_OPERATOR && (cast(*Code_Unary_Operator) argument).operator_type == #char "~" return "";    // `~5` is -6.
    b: String_Builder;
    Print.print_expression(*b, argument);
    text := builder_to_string(*b);
    location := make_location(argument);
    print_to_builder(*b, "#if is_constant(#insert,scope(call) %1) { #run %5check_json_constant(cast,no_check(s64) (#insert,scope(call) %1), (#insert,scope(call) %1) < 0, %4, %2, %3, ", quoted_jai(tprint("%;", text)), quoted_jai(text), quoted_jai(procedure), argument.kind == .CAST || begins_with(trim_left(text, "( "), "-"), from);
    print_to_builder(*b, "%, %, %); }\n", quoted_jai(location.fully_pathed_filename), location.line_number, location.character_number);
    return builder_to_string(*b);
}

// The same for every unnamed argument from a place on, as `..Any` takes them.
constants_check_code :: (call: Code, procedure: string, from: int) -> string {
    root := compiler_get_nodes(call);
    if !root || root.kind != .PROCEDURE_CALL return "";
    b: String_Builder;
    for (cast(*Code_Procedure_Call) root).arguments_unsorted {
        if it.name || it_index < from || it.expression.node_flags & .EXPRESSION_IS_SPREAD continue;
        text: String_Builder;
        Print.print_expression(*text, it.expression);
        code := constant_check_code(type_info(s64), call, procedure, "", it_index);
        // A constant's type is asked by a name of its own, as in filter.jai.
        if code print_to_builder(*b, "#if is_constant(#insert,scope(call) %1) { GIVEN_CONSTANT_%2 :: (#insert,scope(call) %1);\n#if type_of(GIVEN_CONSTANT_%2) == s64 { %3 } }\n", quoted_jai(tprint("%;", builder_to_string(*text))), it_index, code);
    }
    return builder_to_string(*b);
}

// What a call gives for a parameter, by its name or its place. Null if it can't be seen.
argument_of :: (call: Code, parameter: string, position: int) -> *Code_Node {
    root := compiler_get_nodes(call);
    if !root || root.kind != .PROCEDURE_CALL return null;
    argument: *Code_Node;
    for (cast(*Code_Procedure_Call) root).arguments_unsorted {
        if ifx it.name then it.name.name == parameter else it_index == position argument = it.expression;
    }
    return argument;
}

check_json_constant :: (value: s64, below_zero: bool, says_its_sign: bool, text: string, procedure: string, file: string, line: int, character: int) {
    if value >= 0 return;
    // On the official compiler 2^63 is below zero here, so there only a minus or a cast says that it's a negative number. See filter.jai, check_constant.
    #if #exists(BUILD_OS) { if below_zero return; } else { if says_its_sign return; }
    number := cast,no_check(u64) value;
    compiler_report(file, line, character, tprint("%: `%` is %, which is 2^63 or more, and a constant without a type gets here as the s64 %. Write cast(u64) %, or % if that is what is meant", procedure, text, number, value, text, value));
}

#scope_export

// JSON text as an [Orm_Json]. `problem` says what is wrong with it and where, and is "" if nothing is. It comes from
// `context.allocator`: free it with `free_row`, or write `,, temp` at the call.
parse_json :: (text: string) -> Orm_Json, problem: string {
    out, read: Orm_Json;
    problem := json_read(text, *read);
    if problem return out, problem;
    own_json(*out, *read);
    return out, "";
}

// The JSON text of a value, in temporary storage. "" if it has none, which only a value put together by hand can be: a number
// that isn't one, or more than 256 levels.
json_to_string :: (value: Orm_Json) -> string {
    copy := value;
    text, problem := json_text(*copy);
    return ifx problem then "" else text;
}

// What is at `path` inside a value, or null if nothing is. A path is as in an error: `theme`, `windows[2].title`, and quotes around
// a name with anything but letters, digits and underscores: `"my key".size`. An empty path is the value itself. Of members with the same
// name it finds the first, as SQLite does.
//
// The result points into the value, so it can be read and changed there, until something is added to or taken from the array or
// object it's in.
json_find :: (value: *Orm_Json, path: string) -> *Orm_Json {
    at := value;
    position := 0;
    while position < path.count {
        step, ok := next_step(path, *position);
        if !ok return null;
        at = step_into(at, step);
        if !at return null;
    }
    return at;
}

// A value as a type of your own: a string, a number, a struct, anything a `@json` member can be, by the same rules.
// `problem` says why it can't be, and is "" if it can. Strings and arrays come from `context.allocator`.
json_as :: (value: Orm_Json, $T: Type) -> T, problem: string {
    copy := value;
    out: T;
    text, problem := json_text(*copy);
    if problem return out, problem;
    read: T;
    problem = json_read(text, *read);
    if problem return out, problem;
    Holder :: struct { value: T; }
    holder := cast(*Holder) *read;
    owned := copy_row(holder.*);
    return owned.value, "";
}

// Puts a value at `path`, which is as for [json_find], and frees what was there. It makes the member, and the objects on the way to
// it, if they aren't there. An index one past the end of an array adds to it. `new` is any value that a `@json` member can have, or
// an [Orm_Json], which is copied. Returns what is in the way, or "".
//
// It allocates and frees as the value does: in temporary storage for a value that is borrowed, such as the row of an `each`.
json_put :: (value: *Orm_Json, path: string, new: $T, $call := #caller_code) -> problem: string #expand {
    #insert #run constant_check_code(type_info(T), call, "json_put", "new", 2, from = "");
    why := put_json(value, path, new);
    return why;
}

#scope_module

put_json :: (value: *Orm_Json, path: string, new: $T) -> problem: string {
    if !path return "json_put: the path is empty. Assign the value itself";
    copy := new;
    text, problem := json_text(*copy);
    if problem return problem;
    read: Orm_Json;
    problem = json_read(text, *read);
    if problem return problem;
    return put_at(value, path, *read);
}

#scope_export

// Takes out what is at `path`, and frees it. Of an object, every member of that name. Returns whether there was any.
json_drop :: (value: *Orm_Json, path: string) -> bool {
    parent := value;
    position := 0;
    step: Json_Step;
    while position < path.count {
        if step.used {
            parent = step_into(parent, step);
            if !parent return false;
        }
        ok: bool;
        step, ok = next_step(path, *position);
        if !ok return false;
    }
    if !step.used || !step_into(parent, step) return false;
    push_allocator(allocator_of(parent));
    kept := 0;
    for i: 0..parent.items.count - 1 {
        item := *parent.items[i];
        if ifx step.is_index then i == step.index else item.key == step.name {
            free_row(item);
            continue;
        }
        if kept != i parent.items[kept] = item.*;
        kept += 1;
    }
    parent.items.count = kept;
    return true;
}

#scope_module

// ---- Paths ---------------------------------------------------------------------------------------------------------

Json_Step :: struct {
    used: bool;
    is_index: bool;
    index: int;
    name: string;
}

// The next part of a path from `position`, which it moves past. False if there is none there.
next_step :: (path: string, position: *int) -> Json_Step, bool {
    step: Json_Step;
    i := position.*;
    if path[i] == #char "[" {
        i += 1;
        start := i;
        while i < path.count && is_digit_byte(path[i]) && i - start < 18 {
            step.index = step.index * 10 + (path[i] - #char "0");
            i += 1;
        }
        if i == start || i == path.count || path[i] != #char "]" return step, false;
        step.used = true;
        step.is_index = true;
        position.* = i + 1;
        return step, true;
    }
    if i {
        if path[i] != #char "." return step, false;
        i += 1;
    }
    if i < path.count && path[i] == #char "\"" {
        start := i;
        i += 1;
        while i < path.count && path[i] != #char "\"" i += ifx path[i] == #char "\\" then 2 else 1;
        if i >= path.count return step, false;
        i += 1;
        problem := json_read(slice(path, start, i - start), *step.name);    // It's a JSON string.
        if problem return step, false;
    } else {
        start := i;
        while i < path.count && path[i] != #char "." && path[i] != #char "[" i += 1;
        if i == start return step, false;
        step.name = slice(path, start, i - start);
    }
    step.used = true;
    position.* = i;
    return step, true;
}

step_into :: (value: *Orm_Json, step: Json_Step) -> *Orm_Json {
    if step.is_index {
        if value.kind != .ARRAY || step.index >= value.items.count return null;
        return *value.items[step.index];
    }
    if value.kind != .OBJECT return null;
    for * value.items if it.key == step.name return it;
    return null;
}

// ---- Memory --------------------------------------------------------------------------------------------------------

// Where an array's or object's items are, and so what is in them. One that never had any goes by the context.
allocator_of :: (value: *Orm_Json) -> Allocator {
    if value.items.allocator.proc return value.items.allocator;
    return context.allocator;
}

own_json :: (out: *Orm_Json, borrowed: *Orm_Json) {
    out.* = copy_row(borrowed.*);
}

put_at :: (value: *Orm_Json, path: string, new: *Orm_Json) -> problem: string {
    // First see if it can be done, so that nothing has changed if not.
    at := value;
    position := 0;
    while position < path.count {
        before := position;
        step, ok := next_step(path, *position);
        if !ok return tprint("json_put: `%` isn't a path", path);
        if !at continue;                              // Not there yet. What is made will be an object.
        if step.is_index {
            if at.kind != .ARRAY return tprint("json_put: there is no array at `%`", slice(path, 0, before));
            if step.index > at.items.count return tprint("json_put: the array at `%` has only % items", slice(path, 0, before), at.items.count);
        } else if at.kind != .OBJECT && at.kind != .NULL {
            return tprint("json_put: `%` isn't an object", slice(path, 0, before));
        }
        at = step_into(at, step);
    }
    // An index can't make an array that isn't there.
    at = value;
    position = 0;
    while position < path.count {
        before := position;
        step := next_step(path, *position);
        if !at && step.is_index return tprint("json_put: there is no array at `%`", slice(path, 0, before));
        if at at = step_into(at, step);
    }

    at = value;
    position = 0;
    owner := allocator_of(value);
    while position < path.count {
        step := next_step(path, *position);
        push_allocator(owner);
        inside := step_into(at, step);
        if !inside {
            if at.kind == .NULL at.kind = .OBJECT;
            inside = array_add(*at.items);
            inside.* = .{};
            if !step.is_index inside.key = copy_string(step.name);
        }
        at = inside;
    }

    push_allocator(owner);
    key := at.key;
    at.key = "";
    free_row(at);
    own_json(at, new);
    at.key = key;
    return "";
}

// ---- Reading and writing -------------------------------------------------------------------------------------------

write_any :: (w: *Json_Writer, value: *Orm_Json) {
    if value.kind == {
        case .NULL; append_text(w, "null");
        case .BOOL; if value.boolean append_text(w, "true"); else append_text(w, "false");
        case .STRING; write_string(w, value.text);
        case .NUMBER;
            if is_number(value.text) append_text(w, value.text);
            else write_failed(w, tprint("`%` isn't a number", shortened(value.text)));
        case .ARRAY; #through;
        case .OBJECT;
            if !open_written(w) return;
            append_text(w, ifx value.kind == .ARRAY then "[" else "{");
            for * value.items {
                if it_index append_text(w, ",");
                if value.kind == .OBJECT {
                    write_string(w, it.key);
                    append_text(w, ":");
                }
                write_any(w, it);
                if w.problem return;
            }
            append_text(w, ifx value.kind == .ARRAY then "]" else "}");
            w.depth -= 1;
        case; write_failed(w, "an Orm_Json of no kind there is");
    }
}

// Whether `text` is a number as JSON writes one, all of it.
is_number :: (text: string) -> bool {
    digits :: (text: string, i: *int) -> bool {
        start := i.*;
        while i.* < text.count && is_digit_byte(text[i.*]) i.* += 1;
        return i.* > start;
    }
    i := 0;
    if i < text.count && text[i] == #char "-" i += 1;
    start := i;
    if !digits(text, *i) || (text[start] == #char "0" && i - start > 1) return false;
    if i < text.count && text[i] == #char "." {
        i += 1;
        if !digits(text, *i) return false;
    }
    if i < text.count && (text[i] == #char "e" || text[i] == #char "E") {
        i += 1;
        if i < text.count && (text[i] == #char "-" || text[i] == #char "+") i += 1;
        if !digits(text, *i) return false;
    }
    return i == text.count;
}

read_any :: (r: *Json_Reader, out: *Orm_Json) -> bool {
    skip_space(r);
    if r.at.* == {
        case #char "n"; out.kind = .NULL; return read_word(r, "null");
        case #char "t"; out.kind = .BOOL; out.boolean = true;  return read_word(r, "true");
        case #char "f"; out.kind = .BOOL; out.boolean = false; return read_word(r, "false");
        case #char "\"";
            out.kind = .STRING;
            text, ok := read_string(r);
            out.text = text;
            return ok;
        case #char "[";
            out.kind = .ARRAY;
            out.items.allocator = temp;
            if !open(r, #char "[", "") return false;
            while next_item(r, out.items.count) {
                item := array_add(*out.items);
                item.* = .{};
                if !read_any(r, item) return false;
            }
            return !r.problem;
        case #char "{";
            out.kind = .OBJECT;
            out.items.allocator = temp;
            if !open(r, #char "{", "") return false;
            while next_member(r, out.items.count) {
                item := array_add(*out.items);
                item.* = .{};
                item.key = r.key;
                if !read_any(r, item) return false;
            }
            return !r.problem;
    }
    number, ok := read_number(r, "a value");
    out.kind = .NUMBER;
    out.text = number.text;
    return ok;
}
