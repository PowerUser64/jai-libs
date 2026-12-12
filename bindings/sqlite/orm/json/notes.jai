// What a type stores, worked out while compiling from its type info and the `@json(...)` notes in it.

#scope_export

// Why a value of this type can't be stored, or "". `name` is what the message calls it.
json_problem :: (type: *Type_Info, name: string) -> string {
    visiting: [..] *Type_Info;
    return type_problem(type, name, *visiting);
}

// One step into a stored value, as a filter writes it: `.name`, `["key"]` or `[2]`.
Json_Path_Step :: struct {
    name: string;
    kind: enum u8 { NAME; KEY; INDEX; };
    index: int;
}

// The path SQLite's `->>` takes to a place in a stored value, such as `$.font_size` for `.font_size`, and the type of what is there.
// No type means that it can be anything: the place is inside an [Orm_Json]. `enums` says how an enum there is
// stored. Otherwise `problem` says why there is no such place.
json_sql_path :: (type: *Type_Info, steps: [] Json_Path_Step) -> sql: string, found: *Type_Info, enums: Json_Enums, problem: string {
    b: String_Builder;
    append(*b, "$");
    t := type;
    enums := Json_Enums.NAMES;
    i := 0;
    while i < steps.count {
        step := steps[i];
        if t t = without_variants(t);
        if !t || t == type_info(Orm_Json) {
            t = null;
            if step.kind == .INDEX print_to_builder(*b, "[%]", step.index);
            else {
                if !can_name_key(step.name) return "", null, .NAMES, tprint("\"%\" is a key that SQLite's paths can't name", step.name);
                append_sql_key(*b, step.name);
            }
            i += 1;
            continue;
        }
        if is_table(t) {
            if step.kind != .KEY return "", null, .NAMES, tprint("% is a table, so write its key in brackets: [\"%\"]", type_name(t), ifx step.kind == .NAME then step.name else "key");
            if !can_name_key(step.name) return "", null, .NAMES, tprint("\"%\" is a key that SQLite's paths can't name", step.name);
            append_sql_key(*b, step.name);
            _, t = table_types(t);
            i += 1;
            continue;
        }
        if t.type == .ARRAY {
            if step.kind != .INDEX return "", null, .NAMES, tprint("`%` is an array, so it has no field `%`", type_name(t), step.name);
            print_to_builder(*b, "[%]", step.index);
            t = (cast(*Type_Info_Array) t).element_type;
            i += 1;
            continue;
        }
        if t.type != .STRUCT || step.kind != .NAME {
            if step.kind == .INDEX return "", null, .NAMES, tprint("`%` is not an array, so it has no item %", type_name(t), step.index);
            if step.kind == .KEY   return "", null, .NAMES, tprint("`%` is not a table, so it has no key \"%\"", type_name(t), step.name);
            return "", null, .NAMES, tprint("`%` is not a struct, so it has no field `%`", type_name(t), step.name);
        }

        info := cast(*Type_Info_Struct) t;
        stored := stored_members(info);
        // A flattened member's path has more than one part.
        member: *Json_Member;
        parts := 0;
        for * stored.members {
            names := split(it.path, ".");
            if names.count > steps.count - i continue;
            same := true;
            for name, n: names if steps[i + n].kind != .NAME || steps[i + n].name != name same = false;
            if !same continue;
            member = it;
            parts = names.count;
        }
        if !member {
            for info.members {
                if it.name != step.name || (it.flags & .CONSTANT) continue;
                if flattens(it) return "", null, .NAMES, tprint("%.% is `flatten`, so it isn't a value of its own. Name one of its members", type_name(t), step.name);
                return "", null, .NAMES, tprint("%.% is left out by its @json note, so it isn't stored", type_name(t), step.name);
            }
            return "", null, .NAMES, tprint("% has no field `%`", type_name(t), step.name);
        }
        if !member.writes return "", null, .NAMES, tprint("%.% is left out by its @json note, so it isn't stored", type_name(t), member.path);
        if !stored.transparent {
            if !can_name_key(member.keys[0]) return "", null, .NAMES, tprint("%.% has a key that SQLite's paths can't name", type_name(t), member.path);
            append_sql_key(*b, member.keys[0]);
        }
        t = member.type;
        enums = member.enums;
        i += parts;
    }
    if t == type_info(Orm_Json) t = null;
    return builder_to_string(*b), t, enums, "";
}

// What an enum's value is called in JSON, with the member's style.
json_enum_name :: (name: string, enums: Json_Enums) -> string {
    return renamed_by_rule(name, RULE_OF_STYLE[cast(int) enums]);
}

// How an enum is stored: by name, as its number, or by name with the case that `@json(rename_all=...)` on the member gives it. The
// rules are in the order of RENAME_RULES.
Json_Enums :: enum u8 { NAMES; NUMBERS; CAMEL; SNAKE; KEBAB; PASCAL; SCREAMING_SNAKE; SCREAMING_KEBAB; LOWER; UPPER; }

#scope_module

// The rename_all rule of each Json_Enums.
RULE_OF_STYLE :: string.["", "", "camelCase", "snake_case", "kebab-case", "PascalCase", "SCREAMING_SNAKE_CASE", "SCREAMING-KEBAB-CASE", "lowercase", "UPPERCASE"];

enums_word :: (enums: Json_Enums) -> string { return tprint(".%", enums); }

Json_Kind :: enum u8 { NONE; BOOL; INT; FLOAT; STRING; ENUM; FIXED; VIEW; RESIZABLE; STRUCT; VARIANT; ANYTHING; TABLE; }

json_kind :: (t: *Type_Info) -> Json_Kind {
    if t.type == {
        case .BOOL;    return .BOOL;
        case .STRING;  return .STRING;
        case .ENUM;    return .ENUM;
        case .STRUCT;
            if t == type_info(Orm_Json) return .ANYTHING;
            return ifx is_table(t) then Json_Kind.TABLE else .STRUCT;
        case .VARIANT; return .VARIANT;
        case .INTEGER; return ifx t.runtime_size <= 8 then Json_Kind.INT else .NONE;
        case .FLOAT;   return ifx t.runtime_size == 4 || t.runtime_size == 8 then Json_Kind.FLOAT else .NONE;
        case .ARRAY;
            info := cast(*Type_Info_Array) t;
            if info.array_type == .FIXED return .FIXED;
            if info.array_type == .VIEW  return .VIEW;
            return .RESIZABLE;
    }
    return .NONE;
}

Json_Skip :: enum u8 { NEVER; EMPTY; ZERO; NULL; }

// A member of a struct that is a member of its JSON object too, with `flatten` worked out.
Json_Member :: struct {
    path: string;          // From the struct: "font_size", or "window.width" through `flatten`.
    keys: [..] string;     // The first is written. The rest are read as well.
    type: *Type_Info;
    offset: int;
    writes := true;
    reads := true;
    skip_if: Json_Skip;
    has_default: bool;     // May be missing, and then keeps its initializer.
    does_more: bool;       // Has a note about its key, or about leaving it out.
    enums: Json_Enums;     // How the enums in it are stored, if it's one, or an array of them.
}

Json_Members :: struct {
    info: *Type_Info_Struct;
    members: [..] Json_Member;
    deny_unknown: bool;
    transparent: bool;     // Stored as its one member, without an object around it.
    problem: string;
}

// What to read or write of a struct. The ORM has checked its types with `json_problem` already, so a problem here is only for
// whoever uses this module without.
checked_members :: (info: *Type_Info_Struct) -> Json_Members {
    out := stored_members(info);
    if out.problem compiler_report(out.problem);
    return out;
}

// Memoized, since the check and both directions ask.
stored_members :: (info: *Type_Info_Struct) -> Json_Members {
    for stored_members_known if it.info == info return it;
    push_allocator(context.default_allocator);    // Kept for the whole compile, so not in what the caller may release, such as `temp`.
    out: Json_Members;
    out.info = info;
    work_out_members(*out);
    out.problem = copy_string(out.problem);       // It was in temporary storage.
    array_add(*stored_members_known, out);
    return out;
}

stored_members_known: [..] Json_Members;

Json_Struct_Options :: struct {
    rename_all: string;
    has_default: bool;
    deny_unknown: bool;
    transparent: bool;
}

MEMBER_OPTIONS :: "rename=, alias=, default, skip, skip_serializing, skip_deserializing, skip_serializing_if=empty, skip_serializing_if=zero, skip_serializing_if=null, flatten, as_number, and rename_all= for the names of an enum";
STRUCT_OPTIONS :: "rename_all=, default, deny_unknown_fields and transparent";
RENAME_RULES   :: string.["camelCase", "snake_case", "kebab-case", "PascalCase", "SCREAMING_SNAKE_CASE", "SCREAMING-KEBAB-CASE", "lowercase", "UPPERCASE"];

work_out_members :: (out: *Json_Members) {
    options, problem := struct_options(out.info);
    if problem {
        out.problem = problem;
        return;
    }
    out.deny_unknown = options.deny_unknown;
    out.transparent = options.transparent;
    parents: [..] *Type_Info_Struct;
    add_members(out, out.info, "", 0, false, *parents);
    if out.problem return;

    if options.transparent {
        count := 0;
        for out.info.members if !(it.flags & .CONSTANT) count += 1;
        flattened := out.members.count && find_index_from_left(out.members[0].path, #char ".") >= 0;
        if options.rename_all || options.has_default || options.deny_unknown {
            out.problem = tprint("%: with @json(transparent) there is no object, so no other option goes with it", struct_name(out.info));
            return;
        }
        if count != 1 || out.members.count != 1 || flattened || !out.members[0].reads || !out.members[0].writes {
            out.problem = tprint("%: @json(transparent) needs a struct with exactly one member, stored both ways", struct_name(out.info));
            return;
        }
        if out.members[0].does_more {
            out.problem = tprint("%.%: % is @json(transparent), so this has no key and is never left out. Only as_number and rename_all= do something here", struct_name(out.info), out.members[0].path, struct_name(out.info));
            return;
        }
    }

    for i: 0..out.members.count - 1 {
        a := *out.members[i];
        for key: a.keys {
            for j: 0..i - 1 {
                b := *out.members[j];
                if !array_find(b.keys, key) continue;
                out.problem = tprint("%.%: the key \"%\" is also %'s", struct_name(out.info), a.path, key, b.path);
                return;
            }
        }
    }
    check_skipped_initializers(out);
}

add_members :: (out: *Json_Members, info: *Type_Info_Struct, prefix: string, offset: int, parent_default: bool, parents: *[..] *Type_Info_Struct) {
    options, problem := struct_options(info);
    if problem {
        out.problem = problem;
        return;
    }
    for m: info.members {
        if m.flags & .CONSTANT continue;
        place := tprint("%.%", struct_name(info), ifx m.name then m.name else "(a member without a name)");
        member: Json_Member;
        member.path = sprint("%1%2", prefix, m.name);
        member.type = m.type;
        member.offset = offset + m.offset_in_bytes;
        member.has_default = parent_default || options.has_default;
        flatten := false;
        skip := false;
        renamed := "";
        has_rename := false;
        as_number := false;
        enum_rule := "";
        aliases: [..] string;

        for note: m.notes {
            // The binding's own free_row and copy_row pass over @ignore at any depth, so storing one would leak or dangle.
            if note_name(note) == "ignore" {
                out.problem = tprint("%: @ignore is for a column of its own. Inside a @json struct, write @json(skip)", place);
                return;
            }
            if note_name(note) != "json" continue;
            list, bad := note_options(note);
            if bad {
                out.problem = tprint("%: @%: %", place, note, bad);
                return;
            }
            for list {
                needs_text := it.name == "rename" || it.name == "alias";
                if needs_text && !it.has_value && !it.quoted {
                    out.problem = tprint("%: @json(%=) needs a name, as in @json(%=fontSize)", place, it.name, it.name);
                    return;
                }
                takes_value := needs_text || it.name == "skip_serializing_if" || it.name == "rename_all";
                if it.has_value && !takes_value && is_member_option(it.name) {
                    out.problem = tprint("%: @json(%) takes no value", place, it.name);
                    return;
                }
                if it.name == {
                    case "rename";
                        if has_rename {
                            out.problem = tprint("%: @json(rename=) twice. For a second key to read, use alias=", place);
                            return;
                        }
                        renamed = it.value;
                        has_rename = true;
                    case "alias";              array_add(*aliases, it.value);
                    case "default";            member.has_default = true;
                    case "skip";               skip = true;
                    case "skip_serializing";   member.writes = false;
                    case "skip_deserializing"; member.reads = false;
                    case "flatten";            flatten = true;
                    case "as_number";          as_number = true;
                    case "rename_all";
                        if !array_find(RENAME_RULES, it.value) {
                            out.problem = tprint("%: @json(rename_all=%): the rules are %", place, it.value, join(..RENAME_RULES, ", "));
                            return;
                        }
                        if enum_rule {
                            out.problem = tprint("%: @json(rename_all=) twice", place);
                            return;
                        }
                        enum_rule = it.value;
                    case "skip_serializing_if";
                        if      it.value == "empty" member.skip_if = .EMPTY;
                        else if it.value == "zero"  member.skip_if = .ZERO;
                        else if it.value == "null"  member.skip_if = .NULL;
                        else {
                            out.problem = tprint("%: @json(skip_serializing_if=%) isn't supported. The choices are empty, zero and null", place, it.value);
                            return;
                        }
                    case;
                        out.problem = tprint("%: the option `%` of @json isn't supported. On a member, the options are %", place, it.name, MEMBER_OPTIONS);
                        return;
                }
            }
        }

        if skip || (!member.writes && !member.reads) continue;
        if !m.name {
            out.problem = tprint("%: @json stores members by name. Give it one", place);
            return;
        }
        if flatten {
            if m.type.type != .STRUCT {
                out.problem = tprint("%: @json(flatten) is for a struct, and this is %", place, describe_type(m.type));
                return;
            }
            if is_table(m.type) || m.type == type_info(Orm_Json) {
                out.problem = tprint("%: @json(flatten) is for a struct with members of its own, and the keys of % are only known when it runs", place, describe_type(m.type));
                return;
            }
            if has_rename || aliases.count || member.skip_if != .NEVER || as_number || enum_rule || !member.writes || !member.reads {
                out.problem = tprint("%: with @json(flatten) there is no value of its own, so only default goes with it", place);
                return;
            }
            inner := cast(*Type_Info_Struct) m.type;
            if array_find(parents.*, inner) || inner == out.info {
                out.problem = tprint("%: @json(flatten) of a struct inside itself", place);
                return;
            }
            inner_options, inner_problem := struct_options(inner);
            if inner_options.transparent {
                out.problem = tprint("%: % is @json(transparent), so it has no members to flatten", place, struct_name(inner));
                return;
            }
            array_add(parents, inner);
            add_members(out, inner, sprint("%.", member.path), member.offset, member.has_default, parents);
            pop(parents);
            if out.problem return;
            continue;
        }
        if (as_number || enum_rule) && !holds_enum(m.type) {
            out.problem = tprint("%: @json(%) on a member is for an enum, and this is %", place, ifx as_number then "as_number" else "rename_all", describe_type(m.type));
            return;
        }
        member.does_more = has_rename || aliases.count > 0 || member.has_default || member.skip_if != .NEVER;
        // With both, the number is what is stored.
        if as_number member.enums = .NUMBERS;
        else for RULE_OF_STYLE if enum_rule && it == enum_rule member.enums = cast(Json_Enums) it_index;
        if member.enums != .NUMBERS && holds_enum(m.type) {
            clash := same_enum_names(m.type, member.enums);
            if clash {
                out.problem = tprint("%: %", place, clash);
                return;
            }
        }
        base := without_variants(m.type);
        if member.skip_if == .EMPTY && base.type != .STRING && base.type != .ARRAY && !is_table(base) {
            out.problem = tprint("%: @json(skip_serializing_if=empty) is for a string, an array or a table, and this is %", place, describe_type(m.type));
            return;
        }
        if member.skip_if == .ZERO && base.type != .INTEGER && base.type != .FLOAT && base.type != .BOOL && base.type != .ENUM {
            out.problem = tprint("%: @json(skip_serializing_if=zero) is for a number, a bool or an enum, and this is %", place, describe_type(m.type));
            return;
        }
        if member.skip_if == .NULL && base != type_info(Orm_Json) {
            out.problem = tprint("%: @json(skip_serializing_if=null) is for an Orm_Json, and this is %", place, describe_type(m.type));
            return;
        }
        // A fixed array is never empty, unless it always is.
        if member.skip_if == .EMPTY && base.type == .ARRAY {
            array := cast(*Type_Info_Array) base;
            if array.array_type == .FIXED && array.array_count member.skip_if = .NEVER;
        }
        array_add(*member.keys, ifx has_rename then renamed else renamed_by_rule(m.name, options.rename_all));
        for aliases if !array_find(member.keys, it) array_add(*member.keys, it);
        array_add(*out.members, member);
    }
}

// A member left out because it's empty comes back empty. If its initializer isn't, a row from before the member was added
// would look the same, and one of the two would be read wrongly.
check_skipped_initializers :: (out: *Json_Members) {
    any := false;
    for out.members if it.skip_if != .NEVER && it.reads any = true;
    if !any || !out.info.initializer return;
    value := NewArray(out.info.runtime_size, u8);
    defer array_free(value);
    out.info.initializer(value.data);
    for out.members {
        if it.skip_if == .NEVER || !it.reads continue;
        if is_table(without_variants(it.type)) continue;    // There's no way to write one that isn't empty.
        // Of a string or an array, only the count says whether it's empty, and of an Orm_Json, the kind.
        size := it.type.runtime_size;
        if it.skip_if == .EMPTY size = size_of(int);
        if it.skip_if == .NULL  size = size_of(Orm_Json_Kind);
        for byte: 0..size - 1 {
            if !value[it.offset + byte] continue;
            what := ifx it.skip_if == .EMPTY then "empty" else ifx it.skip_if == .NULL then "null" else "zero";
            out.problem = tprint("%.%: @json(skip_serializing_if=%) needs an initializer that is % too, or a value left out would read as something else", struct_name(out.info), it.path, what, what);
            return;
        }
    }
}

struct_options :: (info: *Type_Info_Struct) -> Json_Struct_Options, problem: string {
    out: Json_Struct_Options;
    for note: info.notes {
        if note_name(note) != "json" continue;
        list, bad := note_options(note);
        if bad return out, tprint("%: @%: %", struct_name(info), note, bad);
        for list {
            if it.has_value && (it.name == "default" || it.name == "deny_unknown_fields" || it.name == "transparent") {
                return out, tprint("%: @json(%) takes no value", struct_name(info), it.name);
            }
            if it.name == {
                case "rename_all";
                    if !array_find(RENAME_RULES, it.value) {
                        return out, tprint("%: @json(rename_all=%): the rules are %", struct_name(info), it.value, join(..RENAME_RULES, ", "));
                    }
                    if out.rename_all return out, tprint("%: @json(rename_all=) twice", struct_name(info));
                    out.rename_all = it.value;
                case "default";             out.has_default = true;
                case "deny_unknown_fields"; out.deny_unknown = true;
                case "transparent";         out.transparent = true;
                case;
                    return out, tprint("%: the option `%` of @json isn't supported. On a struct, the options are %", struct_name(info), it.name, STRUCT_OPTIONS);
            }
        }
    }
    return out, "";
}

is_member_option :: (name: string) -> bool {
    return name == "default" || name == "skip" || name == "skip_serializing" || name == "skip_deserializing" || name == "flatten" || name == "as_number";
}

type_problem :: (type: *Type_Info, name: string, visiting: *[..] *Type_Info) -> string {
    if type.type == {
        case .BOOL;   return "";
        case .STRING; return "";
        case .ENUM;   return "";
        case .INTEGER; #through;
        case .FLOAT;
            if json_kind(type) != .NONE return "";
            return tprint("%: @json can't store %", name, describe_type(type));
        case .VARIANT;
            if type == type_info(Apollo_Time) return tprint("%: @json can't store an Apollo_Time. Keep it in a column of its own, or store an s64", name);
            return type_problem((cast(*Type_Info_Variant) type).variant_of, name, visiting);
        case .ARRAY;
            return type_problem((cast(*Type_Info_Array) type).element_type, tprint("%[]", name), visiting);
        case .STRUCT;
            info := cast(*Type_Info_Struct) type;
            if type == cast(*Type_Info) type_info(Apollo_Time) return tprint("%: @json can't store an Apollo_Time. Keep it in a column of its own, or store an s64", name);
            if type == type_info(Orm_Json) return "";
            if is_table(type) {
                key, value := table_types(type);
                if key != type_info(string) return tprint("%: @json stores a Table whose keys are strings, and these are %", name, type_name(key));
                return type_problem(value, tprint("%[\"\"]", name), visiting);
            }
            if array_find(visiting.*, type) return "";
            array_add(visiting, type);
            if info.textual_flags & .UNION return tprint("%: @json can't store a union, since nothing says which member is live", name);
            // These would compile as plain structs, but Jacket's module stores them in a form of their own.
            polymorphic := info.specified_parameters.count > 0;
            if info.name == "Json_Value" || (polymorphic && (info.name == "Json_Maybe" || info.name == "Variant")) {
                return tprint("%: @json can't store %", name, with_article(type_name(type)));
            }
            stored := stored_members(info);
            if stored.problem {
                if begins_with(stored.problem, name) return stored.problem;
                return tprint("%: %", name, stored.problem);
            }
            for stored.members {
                problem := type_problem(it.type, tprint("%.%", name, it.path), visiting);
                if problem return problem;
            }
            return memory_problem(info, name, stored);
    }
    return tprint("%: @json can't store %", name, describe_type(type));
}

// What the binding's free_row and copy_row would get wrong.
memory_problem :: (info: *Type_Info_Struct, name: string, stored: Json_Members) -> string {
    // Members sharing memory, with #overlay, are stored each on its own. That's fine for numbers, but a string would be
    // freed twice.
    for * a: info.members {
        if a.flags & .CONSTANT continue;
        for * b: info.members {
            if b == a break;
            if b.flags & .CONSTANT continue;
            overlap := a.offset_in_bytes < b.offset_in_bytes + b.type.runtime_size && b.offset_in_bytes < a.offset_in_bytes + a.type.runtime_size;
            if overlap && (owns_memory(a.type) || owns_memory(b.type)) {
                return tprint("%.%: it shares its memory with %, and one of them holds a string or an array", name, a.name, b.name);
            }
        }
    }
    if !owns_memory(info) return "";
    for info.members if (it.flags & .CONSTANT) && it.name == "sql_encode" {
        return tprint("%: % has sql_encode, so free_row leaves what it holds alone, and a string or array read from JSON would leak", name, struct_name(info));
    }
    return "";
}

owns_memory :: (type: *Type_Info) -> bool {
    if is_table(type) return true;
    if type.type == {
        case .STRING;  return true;
        case .VARIANT; return owns_memory((cast(*Type_Info_Variant) type).variant_of);
        case .ARRAY;
            info := cast(*Type_Info_Array) type;
            return info.array_type != .FIXED || owns_memory(info.element_type);
        case .STRUCT;
            for (cast(*Type_Info_Struct) type).members {
                if !(it.flags & .CONSTANT) && owns_memory(it.type) return true;
            }
    }
    return false;
}

// Two values of an enum that a rule gives the same name, so that reading one gives the other.
same_enum_names :: (type: *Type_Info, enums: Json_Enums) -> string {
    if enums == .NAMES return "";
    info := cast(*Type_Info_Enum) inside_lists(type);
    if info.enum_type_flags & .FLAGS return "";
    for name, i: info.names {
        stored := json_enum_name(name, enums);
        for j: 0..i - 1 {
            if info.values[i] == info.values[j] || json_enum_name(info.names[j], enums) != stored continue;
            return tprint("@json(rename_all=%1) gives %2.%3 and %2.%4 the same name, \"%5\", so one would be read as the other", RULE_OF_STYLE[cast(int) enums], ifx is_anonymous(info) then "" else type_name(info), info.names[j], name, stored);
        }
    }
    return "";
}

holds_enum :: (type: *Type_Info) -> bool {
    return inside_lists(type).type == .ENUM;
}

// The type of the items of an array or a table, of any depth, or the type itself.
inside_lists :: (type: *Type_Info) -> *Type_Info {
    t := without_variants(type);
    while t.type == .ARRAY || is_table(t) {
        inner: *Type_Info;
        if t.type == .ARRAY inner = (cast(*Type_Info_Array) t).element_type; else _, inner = table_types(t);
        t = without_variants(inner);
    }
    return t;
}

without_variants :: (type: *Type_Info) -> *Type_Info {
    t := type;
    while t.type == .VARIANT t = (cast(*Type_Info_Variant) t).variant_of;
    return t;
}

flattens :: (m: Type_Info_Struct_Member) -> bool {
    for note: m.notes {
        if note_name(note) != "json" continue;
        for note_options(note) if it.name == "flatten" return true;
    }
    return false;
}

// ---- Words ---------------------------------------------------------------------------------------------------------

// A cast from `*Type_Info` to `Type` is refused by the official compiler, and what `*info` points at is the same thing as a Type.
type_of_info :: (t: *Type_Info) -> Type {
    info := t;
    return (cast(*Type) *info).*;
}

type_name :: (t: *Type_Info) -> string {
    return tprint("%", type_of_info(t));
}

// Printed, such a type is nothing on Jacket, and "(anonymous enum)" on the official compiler (official compiler trial report, round 13, 2026-12-12, linux-x64).
is_anonymous :: (t: *Type_Info) -> bool {
    name := type_name(t);
    return !name || begins_with(name, "(anonymous");
}

struct_name :: (info: *Type_Info_Struct) -> string {
    return ifx info.name then info.name else "a struct without a name";
}

with_article :: (words: string) -> string {
    if !words return words;
    vowel := false;
    for string.["a", "e", "i", "o", "u", "A", "E", "I", "O", "U"] if begins_with(words, it) vowel = true;
    return tprint("% %", ifx vowel then "an" else "a", words);
}

describe_type :: (t: *Type_Info) -> string {
    name := type_name(t);
    if t.type == {
        case .POINTER;   return tprint("a pointer (%)", name);
        case .PROCEDURE; return tprint("a procedure (%)", name);
        case .ANY;       return "an Any";
        case .STRUCT;    return tprint("a struct (%)", name);
        case .ENUM;      return tprint("an enum (%)", name);
        case .ARRAY;     return tprint("an array (%)", name);
    }
    return with_article(name);
}

can_name_key :: (key: string) -> bool {
    for key if it == #char "\"" || it == #char "\\" || it < 0x20 return false;
    return true;
}

// A key in SQLite's path language, inside the '...' of an SQL string.
append_sql_key :: (b: *String_Builder, key: string) {
    append(b, ".");
    if is_plain_key(key) {
        append(b, key);
        return;
    }
    append(b, "\"");
    append(b, replace(key, "'", "''"));
    append(b, "\"");
}

is_plain_key :: (key: string) -> bool {
    for key {
        letter := (it >= #char "a" && it <= #char "z") || (it >= #char "A" && it <= #char "Z") || it == #char "_";
        digit := it >= #char "0" && it <= #char "9";
        if !letter && !(digit && it_index) return false;
    }
    return key.count > 0;
}

// Splits a name into words, at underscores, before a capital that follows a small letter or a digit, and before the last
// capital of several when a small letter comes next: `XMLHttp2Url` is xml, http2 and url.
name_words :: (name: string) -> [..] string {
    upper :: (c: u8) -> bool { return c >= #char "A" && c <= #char "Z"; }
    lower :: (c: u8) -> bool { return c >= #char "a" && c <= #char "z"; }
    words: [..] string;
    start := 0;
    for i: 0..name.count {
        ends := i == name.count || name[i] == #char "_";
        if !ends && i > start && upper(name[i]) {
            ends = !upper(name[i - 1]) || (i + 1 < name.count && lower(name[i + 1]));
        }
        if !ends continue;
        if i > start array_add(*words, slice(name, start, i - start));
        start = ifx i < name.count && name[i] == #char "_" then i + 1 else i;
    }
    return words;
}

renamed_by_rule :: (name: string, rule: string) -> string {
    if !rule return name;
    if rule == "lowercase" return to_lower_copy(name);
    if rule == "UPPERCASE" return to_upper_copy(name);
    separator := "";
    if rule == "snake_case" || rule == "SCREAMING_SNAKE_CASE" separator = "_";
    if rule == "kebab-case" || rule == "SCREAMING-KEBAB-CASE" separator = "-";
    b: String_Builder;
    for name_words(name) {
        if it_index append(*b, separator);
        word := to_lower_copy(it);
        if begins_with(rule, "SCREAMING") {
            word = to_upper_copy(it);
        } else if rule == "PascalCase" || (rule == "camelCase" && it_index) {
            append(*b, to_upper_copy(slice(word, 0, 1)));
            word = slice(word, 1, word.count - 1);
        }
        append(*b, word);
    }
    return builder_to_string(*b);
}

// ---- Notes ---------------------------------------------------------------------------------------------------------

Note_Option :: struct {
    name: string;
    value: string;
    has_value: bool;
    quoted: bool;
}

note_name :: (note: string) -> string {
    i := find_index_from_left(note, #char "(");
    return ifx i < 0 then note else slice(note, 0, i);
}

// The options in `json(rename=x,default)`. A value may be a quoted JSON string.
note_options :: (note: string) -> [..] Note_Option, problem: string {
    out: [..] Note_Option;
    open := find_index_from_left(note, #char "(");
    if open < 0 return out, "";
    if note[note.count - 1] != #char ")" return out, "the closing parenthesis is missing";
    text := slice(note, open + 1, note.count - open - 2);
    i := 0;
    while i < text.count {
        start := i;
        while i < text.count && text[i] != #char "," && text[i] != #char "=" i += 1;
        option: Note_Option;
        option.name = trim(slice(text, start, i - start));
        if i < text.count && text[i] == #char "=" {
            i += 1;
            while i < text.count && text[i] == #char " " i += 1;
            if i < text.count && text[i] == #char "\"" {
                quote := i;
                i += 1;
                while i < text.count && text[i] != #char "\"" i += ifx text[i] == #char "\\" then 2 else 1;
                if i >= text.count return out, "a quote isn't closed";
                i += 1;
                // It's a JSON string, so the reader reads it.
                problem := json_read(slice(text, quote, i - quote), *option.value);
                if problem return out, "a quoted value has to be a JSON string";
                option.value = copy_string(option.value);
                option.quoted = true;
                while i < text.count && text[i] == #char " " i += 1;
                if i < text.count && text[i] != #char "," return out, "a comma should follow the quoted value";
            } else {
                start = i;
                while i < text.count && text[i] != #char "," i += 1;
                option.value = trim(slice(text, start, i - start));
            }
            option.has_value = option.quoted || option.value.count > 0;
        }
        if option.name array_add(*out, option);
        else if option.has_value return out, "an option has no name";
        i += 1;
    }
    return out, "";
}
