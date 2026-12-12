// Our JSON against Jacket's Extensions/Json, which the ORM used before: the same text out, and everything that module writes
// or reads back in as the same value. Databases from then depend on it.
//
// Only Jacket has that module, so leave this file out when running the tests with another compiler. Everything else about JSON
// is in json.jai. Both use random.jai.
#import "Basic";
#import "String";
#import "Math";
#import "Hash_Table";
#import "Extensions/Variant";
#import "Extensions/Testing";
Old :: #import "Extensions/Json";

TYPES  :: 60;     // Random structs, made while compiling.
VALUES :: 60;     // Random values of each, and as many damaged texts for each of those as:
DAMAGE :: 12;

Shade  :: enum u8 { LIGHT; DARK :: 5; DIM :: 5; AUTO; }
Huge  :: enum u64 { ONE :: 1; TOP :: 0x8000_0000_0000_0000; }
Small :: enum s16 { MINUS :: -3; ZERO :: 0; }
Rights  :: enum_flags u8 { READ; WRITE; ADMIN; }
Flags_64  :: enum_flags u64 { LOW; HIGH :: 0x8000_0000_0000_0000; }
Maybe :: struct(T: Type) { value: T; has_value: bool; }

// Types with a form of their own there, which would go out as plain structs here if nothing stopped them.
Old_Types :: Type.[Old.Json_Value, Old.Json_Maybe(int), Table(string, int), Variant(struct { a: int; b: string; })];

its_own_types_are_refused :: (t: *Test) {
    PROBLEMS :: #run -> int {
        count := 0;
        for Old_Types if begins_with(Ours.json_problem(xx it, "User.prefs"), "User.prefs: @json can't store a ") count += 1;
        return count;
    };
    expect_equal(PROBLEMS, Old_Types.count);
} @test

#insert #run random_types();

random_types :: () -> string {
    r := Random.{12};
    b: String_Builder;
    flat: [..] int;    // Structs not flattened into another yet. Twice would clash.
    for index: 0..TYPES - 1 {
        struct_default := one_in(*r, 8);
        rule := "";
        if one_in(*r, 2) rule = string.["camelCase", "snake_case", "kebab-case", "PascalCase", "SCREAMING_SNAKE_CASE", "SCREAMING-KEBAB-CASE", "lowercase", "UPPERCASE"][below(*r, 8)];
        notes: String_Builder;
        if rule print_to_builder(*notes, "rename_all=%", rule);
        if struct_default print_to_builder(*notes, "%1default", ifx rule then "," else "");
        if one_in(*r, 6)  print_to_builder(*notes, "%1deny_unknown_fields", ifx rule || struct_default then "," else "");
        text := builder_to_string(*notes);
        print_to_builder(*b, "T% :: struct % {\n", index, ifx text then tprint("@json(%)", text) else "");

        names: [..] string;
        members := ifx one_in(*r, 15) then 70 + below(*r, 10) else below(*r, 9);
        if index == TYPES - 1 members = 130;
        for member: 0..members - 1 {
            name := random_name(*r, tprint("%x%", index, member));
            type, scalar := random_member_type(*r, index, members);
            options: [..] string;
            initializer := "";
            if one_in(*r, 5) array_add(*options, tprint("rename=r%_%", index, member));
            else if one_in(*r, 8) array_add(*options, tprint("rename=\"%_% \\u00e9 'x',=\"", index, member));
            if one_in(*r, 5) array_add(*options, tprint("alias=a%_%", index, member));
            if one_in(*r, 9) array_add(*options, tprint("alias=b%_%", index, member));
            if one_in(*r, 5) array_add(*options, "default");
            if one_in(*r, 12) array_add(*options, string.["skip", "skip_serializing", "skip_deserializing"][below(*r, 3)]);
            else if scalar && one_in(*r, 4) array_add(*options, "skip_serializing_if=zero");
            else if (type == "string" || begins_with(type, "[]") || begins_with(type, "[..]")) && one_in(*r, 3) array_add(*options, "skip_serializing_if=empty");
            else if type == "int" initializer = tprint(" = %", below(*r, 100));
            else if type == "string" && one_in(*r, 2) initializer = " = \"a default\"";
            if contains(type, "Shade") && !contains(type, "Maybe") && one_in(*r, 3) array_add(*options, "as_number");
            else if contains(type, "Shade") && !contains(type, "Maybe") && one_in(*r, 2) {
                array_add(*options, tprint("rename_all=%", string.["camelCase", "snake_case", "kebab-case", "PascalCase", "SCREAMING_SNAKE_CASE", "SCREAMING-KEBAB-CASE", "lowercase", "UPPERCASE"][below(*r, 8)]));
            }
            if begins_with(type, "FLAT") {
                array_reset(*options);
                if !flat.count type = "int";
                else {
                    type = tprint("T%", flat[0]);
                    array_ordered_remove_by_index(*flat, 0);
                    array_add(*options, "flatten");
                    if one_in(*r, 4) array_add(*options, "default");
                }
            }
            print_to_builder(*b, "    %1: %2%3;", name, type, initializer);
            if options.count print_to_builder(*b, " @json(%)", join(..options, ifx one_in(*r, 4) then " , " else ","));
            append(*b, "\n");
        }
        append(*b, "}\n");
        if members < 20 array_add(*flat, index);
    }
    return builder_to_string(*b);
}

// Capitals, digits and underscores anywhere, for the rules of rename_all. `unique` sets it apart.
random_name :: (r: *Random, unique: string) -> string {
    CHARACTERS :: "abcdefgABCDEFG__129";
    b: String_Builder;
    append(*b, ifx one_in(r, 4) then "_" else ifx one_in(r, 2) then "q" else "Q");
    for 0..below(r, 9) append(*b, CHARACTERS[below(r, CHARACTERS.count)]);
    append(*b, ifx one_in(r, 2) then "Z" else "z");
    append(*b, unique);
    for 0..below(r, 3) append(*b, CHARACTERS[below(r, CHARACTERS.count)]);
    return builder_to_string(*b);
}

random_member_type :: (r: *Random, index: int, members: int) -> string, scalar: bool {
    SCALAR_TYPES :: string.["bool", "s8", "s16", "s32", "s64", "u8", "u16", "u32", "u64", "int", "float32", "float64", "Shade", "Huge", "Small", "Rights", "Flags_64"];
    if one_in(r, 5) return "string", false;
    if members > 20 || one_in(r, 2) return SCALAR_TYPES[below(r, SCALAR_TYPES.count)], true;
    if index && one_in(r, 4) return tprint("T%", below(r, index)), false;
    if one_in(r, 5) return "FLAT", false;
    inner := random_member_type(r, index, 100);
    if below(r, 5) == {
        case 0; return tprint("[..] %", inner), false;
        case 1; return tprint("[%] %", below(r, 4), inner), false;
        case 2; return tprint("Maybe(%)", inner), false;
    }
    if one_in(r, 4) return tprint("[] [] %", inner), false;
    return tprint("[] %", inner), false;
}

// Reads `text` both ways. False if they disagree.
agree :: (t: *Test, $T: Type, text: string, counts: *[4] int) -> bool {
    theirs, error := Old.from_json(T, text,, temp);
    ours: T;
    problem := Ours.json_read(text, *ours);
    if error.kind == .NONE {
        counts.*[0] += 1;
        if problem {
            fail(t, tprint("%: ours can't read %\n%", T, text, problem));
            return false;
        }
        if same(type_info(T), *theirs, *ours) return true;
        // What was left out because it was empty comes back empty here, and as an initializer from outside the struct there.
        fail(t, tprint("%: different values from %\n%\n%", T, text, theirs, ours));
        return false;
    }
    if problem {
        counts.*[1] += 1;
        return true;
    }
    counts.*[2] += 1;
    // The documented differences, and nothing else.
    if contains(error.message, "expected a number, found null") return true;                              // NaN.
    if contains(error.message, "expected a string, found a number") return true;                          // An enum's number.
    if contains(error.message, "is not a value of") return true;                                          // The same, with as_number.
    if contains(error.message, "is out of range for") && contains(error.message, "Huge") return true;     // The same, as written.
    if error.kind == .MISSING_FIELD return true;                                                          // skip_serializing_if.
    fail(t, tprint("%: ours read what theirs refused: %\n%", T, text, error.message));
    return false;
}

// Writes and reads `VALUES` random values of T, and damaged texts of them.
compare_type :: (t: *Test, $T: Type, r: *Random, written: *int, counts: *[4] int) -> bool {
    for 1..VALUES {
        mark := get_temporary_storage_mark();
        defer set_temporary_storage_mark(mark);
        value: T;
        fill(r, type_info(T), *value);
        theirs := Old.to_json(value,, temp);
        ours, problem := Ours.json_text(*value);
        written.* += 1;
        if problem || ours != theirs {
            fail(t, tprint("%: %\nours   %\ntheirs %", T, problem, ours, theirs));
            return false;
        }
        if !agree(t, T, theirs, counts) return false;
        for 1..DAMAGE if !agree(t, T, damaged(r, theirs), counts) return false;
    }
    return true;
}

the_same_text_and_values_as_jackets_module :: (t: *Test) {
    r := Random.{99};
    written := 0;
    counts: [4] int;
    #insert #run -> string {
        b: String_Builder;
        for 0..TYPES - 1 print_to_builder(*b, "if !compare_type(t, T%, *r, *written, *counts) return;\n", it);
        return builder_to_string(*b);
    };
    log(t, tprint("% texts written; % read by both, % refused by both, % by ours alone", written, counts[0], counts[1], counts[2]));
    expect(counts[0] > written, "too few damaged texts were still good");
    expect(counts[1] > written, "too few damaged texts were bad");
} @test

FLOATS :: 30_000;

floats_are_written_and_read_as_jackets_module_does :: (t: *Test) {
    r := Random.{7};
    for 1..FLOATS {
        mark := get_temporary_storage_mark();
        defer set_temporary_storage_mark(mark);
        double := random_float(*r);
        bits := next(*r);
        single := (cast(*float32) *bits).*;
        if (cast(*u32) *single).* & 0x7f800000 == 0x7f800000 single = 0.1;
        if !compare_float(t, double) || !compare_float(t, single) return;

        // Texts of up to 40 digits, near what a float can tell apart.
        b: String_Builder;
        b.allocator = temp;
        if one_in(*r, 2) append(*b, "-");
        append(*b, #char "1" + cast(u8) below(*r, 9));
        point := below(*r, 40);
        for 0..below(*r, 40) {
            append(*b, #char "0" + cast(u8) below(*r, 10));
            if it == point append(*b, ".5");
        }
        if one_in(*r, 2) print_to_builder(*b, "e%", below(*r, 700) - 350);
        text := builder_to_string(*b,, temp);
        if !compare_float_text(t, float64, text) || !compare_float_text(t, float32, text) return;
    }
} @test

compare_float :: (t: *Test, value: $F) -> bool {
    theirs := Old.to_json(value,, temp);
    ours, problem := Ours.json_text(*value);
    if problem || ours != theirs {
        fail(t, tprint("% % against %", problem, ours, theirs));
        return false;
    }
    back: F;
    problem = Ours.json_read(ours, *back);
    if !problem && memcmp(*back, *value, size_of(F)) == 0 return true;
    fail(t, tprint("% reads back as % %", ours, back, problem));
    return false;
}

compare_float_text :: (t: *Test, $F: Type, text: string) -> bool {
    theirs, error := Old.from_json(F, text,, temp);
    ours: F;
    problem := Ours.json_read(text, *ours);
    if error.kind == .NONE && !problem && memcmp(*theirs, *ours, size_of(F)) == 0 return true;
    if error.kind == .OUT_OF_RANGE && contains(problem, "doesn't fit") return true;
    fail(t, tprint("%: % % against % %", text, ours, problem, theirs, error.message));
    return false;
}
