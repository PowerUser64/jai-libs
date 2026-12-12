// Writes tests/layout_values.jai: what the real headers of the macOS SDK say about every declaration in c/module.jai.
// Maintainers and CI, on a Mac only:
//   jaic tools/layout.jai -interp
// c/module.jai is written by hand, so this is what checks it. CI runs this on both macOS runners and fails if the file
// it writes differs from the committed one, or if the binding differs from it. The list of what to ask comes from
// c/module.jai, and it stops at a line that it can't ask about; every answer comes from clang:
// - structs and unions: size, alignment, and each field's offset and type;
// - type aliases, callback types and procedures: the whole type, down to each argument's;
// - constants: the value; global variables: the size.
//
// It's compiled as C++, whose templates can take a procedure's type apart. A declaration that the SDK doesn't have is
// reported, and the others are asked about all the same.
//
// To try the tool itself where there's no SDK, give it a header of your own that declares the same things, and a file to
// write: `jaic tools/layout.jai -interp -- own.h out.jai`. That says nothing about Apple's.
#import "Basic";
#import "String";
#import "File";
#import "File_Utilities";
#import "Process";

SDK_HEADERS :: #string C
#include <AudioToolbox/AudioToolbox.h>
#include <AudioUnit/AudioUnit.h>
#include <CoreAudio/CoreAudioTypes.h>
#include <CoreFoundation/CoreFoundation.h>
C

// A type as text: u8 to s64, float32, float64, char, void, *T, [n]T, (T, T) -> T for a pointer to a procedure, and a
// struct's name. A pointer to a type that the headers only name, such as a CFStringRef, is *void; a struct that
// c/module.jai doesn't have is "struct"; a procedure with C's varargs is "(...)".
DESCRIBE :: #string CPP
#include <stdio.h>
#include <stddef.h>
#include <string>
#include <type_traits>
template <class T, class = void> struct Complete : std::false_type {};
template <class T> struct Complete<T, decltype(void(sizeof(T)))> : std::true_type {};
template <class T> struct Name { static std::string get() { return "struct"; } };
template <class T> struct Describe {
    static std::string get() {
        typedef typename std::remove_cv<T>::type U;
        if constexpr (std::is_void<U>::value) return "void";
        else if constexpr (std::is_enum<U>::value) return Describe<typename std::underlying_type<U>::type>::get();
        else if constexpr (std::is_same<U, char>::value) return "char";
        else if constexpr (std::is_same<U, bool>::value) return "bool";
        else if constexpr (std::is_integral<U>::value) return (std::is_signed<U>::value ? "s" : "u") + std::to_string(sizeof(U) * 8);
        else if constexpr (std::is_floating_point<U>::value) return "float" + std::to_string(sizeof(U) * 8);
        else return Name<U>::get();
    }
};
template <class... A> struct List { static std::string get() { return ""; } };
template <class A> struct List<A> { static std::string get() { return Describe<A>::get(); } };
template <class A, class B, class... C> struct List<A, B, C...> { static std::string get() { return Describe<A>::get() + ", " + List<B, C...>::get(); } };
// By overloads and not by specialization: a pointer to a procedure with an effect such as `nonblocking`, which Apple's
// real-time callbacks have, converts to one without.
template <class R, class... A> std::string procedure(R (*)(A...)) { return "(" + List<A...>::get() + ") -> " + Describe<R>::get(); }
template <class R, class... A> std::string procedure(R (*)(A..., ...)) { return "(...)"; }
template <class T> struct Describe<T *> {
    static std::string get() {
        if constexpr (std::is_function<T>::value) return procedure(static_cast<T *>(nullptr));
        else if constexpr (std::is_void<T>::value) return "*void";
        else if constexpr (!Complete<T>::value) return "*void";
        else return "*" + Describe<T>::get();
    }
};
template <class T> struct Describe<T *const> : Describe<T *> {};
template <class T, size_t N> struct Describe<T[N]> { static std::string get() { return "[" + std::to_string(N) + "]" + Describe<T>::get(); } };
template <class T> const char *text() { static std::string s = Describe<T>::get(); return s.c_str(); }
CPP

main :: () {
    set_working_directory(tprint("%..", #filepath));
    headers := SDK_HEADERS;
    destination := "tests/layout_values.jai";
    args := get_command_line_arguments();
    own := args.count >= 3;      // the program first
    if own {
        headers = tprint("#include \"%\"\n", args[args.count - 2]);
        destination = args[args.count - 1];
    }
    #if OS != .MACOS if !own { print("layout: the headers exist only on macOS\n"); exit(1); }

    // One question to a line, after `lines_before` lines of what they all need, so that an error names its question.
    names: String_Builder;
    questions: [..] Question;
    read_declarations(*names, *questions);
    start := tprint("%1%2%3int main(void) {\n", headers, DESCRIBE, builder_to_string(*names));
    lines_before := 0;
    for 0..start.count - 1 if start[it] == #char "\n" lines_before += 1;

    make_directory_if_it_does_not_exist(".build");
    unanswered := 0;
    while true {
        c: String_Builder;
        append(*c, start);
        on_macos := false;
        for questions {
            if !on_macos && (it.kind == .PROCEDURE || it.kind == .GLOBAL) {
                on_macos = true;
                append(*c, "    printf(\"    #if OS == .MACOS {\\n\");");
            }
            print_to_builder(*c, "%\n", ifx it.failed then "" else it.code);
        }
        append(*c, "    return 0;\n}\n");
        write_entire_file(".build/layout.cpp", builder_to_string(*c));
        command: [..] string;
        array_add(*command, "clang++", "-std=c++17", "-ferror-limit=0", "-fno-caret-diagnostics", "-Wno-deprecated-declarations", ".build/layout.cpp", "-o", ".build/layout");
        if !own array_add(*command, "-framework", "AudioToolbox", "-framework", "CoreFoundation");
        result, _, err := run_command(..command, capture_and_return_output = true);
        if result.type == .EXITED && result.exit_code == 0 break;
        // Leave out the questions with errors, and ask the rest.
        found := 0;
        for line: split(err, "\n") {
            at := find_index_from_left(line, ".build/layout.cpp:");
            if at != 0 || !contains(line, "error:") continue;
            number := string_to_int(slice(line, 18, line.count - 18));
            index := number - lines_before - 1;
            if index < 0 || index >= questions.count || questions[index].failed continue;
            questions[index].failed = true;
            print("layout: the headers don't have it, or not like this: %\n    %\n", questions[index].what, line);
            found += 1;
        }
        unanswered += found;
        if !found { print("layout: clang++ failed:\n%\n", err); exit(1); }
    }
    ran, out := run_command("./.build/layout", capture_and_return_output = true);
    if ran.type != .EXITED || ran.exit_code != 0 { print("layout: .build/layout failed\n"); exit(1); }

    counts: [Kind.COUNT] int;
    for questions if !it.failed counts[it.kind] += 1;
    test: String_Builder;
    print_to_builder(*test, HEADER, counts[Kind.SIZE], counts[Kind.FIELD], counts[Kind.ALIAS], counts[Kind.CONSTANT], counts[Kind.PROCEDURE], counts[Kind.GLOBAL]);
    append(*test, out);
    append(*test, "    }\n} @test\n");
    append(*test, CHECKS);
    write_entire_file(destination, builder_to_string(*test));
    print("layout: wrote %: % structs and unions, % fields, % other types, % constants, % procedures, % global variables\n", destination,
        counts[Kind.SIZE], counts[Kind.FIELD], counts[Kind.ALIAS], counts[Kind.CONSTANT], counts[Kind.PROCEDURE], counts[Kind.GLOBAL]);
    if unanswered { print("layout: % declarations have no answer\n", unanswered); exit(1); }
}

Kind :: enum { SIZE; FIELD; ALIAS; CONSTANT; PROCEDURE; GLOBAL; COUNT; }
Question :: struct {
    kind: Kind;
    what: string;       // the line of c/module.jai
    code: string;       // one line of C++
    failed: bool;
}

// Reads c/module.jai line by line. `names` gets the C++ that gives each struct its name. Procedures come after everything else, in the
// file and so in the test, which has them in a block for macOS.
read_declarations :: (names: *String_Builder, questions: *[..] Question) {
    source, ok := read_entire_file("c/module.jai");
    if !ok { print("layout: can't read c/module.jai\n"); exit(1); }
    in_struct := "";        // its name
    in_c := "";             // its type in C++
    on_macos := false;
    for whole: split(source, "\n") {
        line := trim(whole);
        comment := find_index_from_left(line, "//");
        note := ifx comment >= 0 then trim(slice(line, comment + 2, line.count - comment - 2)) else "";
        if comment >= 0 line = trim(slice(line, 0, comment));
        if !line continue;

        if in_struct {
            if line == "}" { in_struct = ""; continue; }
            colon := find_index_from_left(line, ":");
            if colon <= 0 || !ends_with(line, ";") give_up(line);
            field := slice(line, 0, colon);
            ask(questions, .FIELD, line, tprint("    { typedef % T; printf(\"    check_field(Au_C.%, \\\"%\\\", $zu, \\\"$s\\\");\\n\", offsetof(T, %), text<decltype(T::%)>()); }", in_c, in_struct, field, field, field));
            continue;
        }
        if line == "#if OS == .MACOS {" {
            on_macos = true;
            continue;
        }
        if line == "}" && on_macos { on_macos = false; continue; }

        // `name: [48] u8 #elsewhere library;`
        if on_macos && contains(line, " #elsewhere ") {
            name := slice(line, 0, find_index_from_left(line, ":"));
            ask(questions, .GLOBAL, line, tprint("    printf(\"        check_global(size_of(type_of(Au_C.%)), $zu, \\\"%\\\");\\n\", sizeof(%));", name, name, name));
            continue;
        }
        colons := find_index_from_left(line, " :: ");
        if colons <= 0 give_up(line);
        name := slice(line, 0, colons);
        value := slice(line, colons + 4, line.count - colons - 4);
        if contains(name, " ") give_up(line);
        if on_macos {
            if begins_with(value, "#system_library ") continue;
            if !begins_with(value, "(") || !contains(value, " #foreign ") give_up(line);
            ask(questions, .PROCEDURE, line, tprint("    printf(\"        check_type(type_of(Au_C.%), \\\"$s\\\", \\\"%\\\");\\n\", text<decltype(&%)>());", name, name, name));
        } else if value == "struct {" || value == "union {" {
            in_struct = copy_string(name);
            in_c = in_struct;
            if begins_with(note, "in C: ") {
                path := slice(note, 6, note.count - 6);
                dot := find_index_from_left(path, ".");
                if dot <= 0 give_up(line);
                in_c = tprint("decltype(((% *)0)->%)", slice(path, 0, dot), slice(path, dot + 1, path.count - dot - 1));
            }
            print_to_builder(names, "template <> struct Name<%> { static std::string get() { return \"%\"; } };\n", in_c, name);
            ask(questions, .SIZE, line, tprint("    { typedef % T; printf(\"    check_size(Au_C.%, $zu, $zu);\\n\", sizeof(T), alignof(T)); }", in_c, name));
        } else if begins_with(name, "k") || name == "noErr" {
            ask(questions, .CONSTANT, line, tprint("    printf(\"    check_constant(Au_C.%, $lld, \\\"%\\\");\\n\", (long long) %);", name, name, name));
        } else {
            ask(questions, .ALIAS, line, tprint("    printf(\"    check_type(Au_C.%, \\\"$s\\\", \\\"%\\\");\\n\", text<%>());", name, name, name));
        }
        if !ends_with(line, ";") && !in_struct give_up(line);
    }
}

ask :: (questions: *[..] Question, kind: Kind, line: string, code: string) {
    array_add(questions, .{kind, copy_string(line), replace(code, "$", "%"), false});    // a % in C's printf is written $ here
}

give_up :: (line: string) {
    print("layout: can't check this line of c/module.jai, so nothing is written: %\n", line);
    exit(1);
}

HEADER :: #string JAI
// What the headers of the macOS SDK say about every declaration in c/module.jai, written by tools/layout.jai. Don't edit:
// CI writes it again on macos-arm64 and macos-x64 and fails if it differs. The README says what a Mac has confirmed so far.
// % structs and unions, % fields, % other types, % constants, % procedures, % global variables.
#import "Basic";
#import "Extensions/Testing";
Au_C :: #import "audio-unit/c";

layout_matches_the_sdk :: (t: *Test) {
JAI

CHECKS :: #string JAI

types_that_differ_are_told_apart :: (t: *Test) {
    Other :: struct { a: s32; }
    Callback :: #type (a: *void, b: *Other, c: float32) -> s32 #c_call;
    Jai_Callback :: #type (a: *void, b: *Other, c: float32) -> s32;
    expect(!type_is(Jai_Callback, "(*void, *Other, float32) -> s32"), "a procedure with a context");
    for string.["(*void, *Other, float32) -> s32", "(*struct, *Other, float32) -> s32", "((*u8) -> void, *Other, float32) -> s32"] expect(type_is(Callback, it), it);
    for string.[
        "(*void, *Other, float32) -> u32", "(*void, *Other, float32) -> void", "(*void, *Other) -> s32", "(*void, *Other, float32, u8) -> s32",
        "(*void, *void, float32) -> s32", "(u64, *Other, float32) -> s32", "(*void, *Other, float64) -> s32", "(*void, *Another, float32) -> s32", "*void", "(...)", "",
    ] expect(!type_is(Callback, it), it);
    expect(type_is(u8, "u8") && type_is(u8, "char") && !type_is(u8, "s8") && !type_is(u8, "u16") && !type_is(s8, "u8"));
    expect(type_is(*void, "(...)") && type_is(*void, "*u8") && !type_is(*void, "u64") && !type_is(*void, "*u8, u8"));
    expect(type_is([2] u16, "[2]u16") && !type_is([2] u16, "[3]u16") && !type_is([2] u16, "[2]s16") && !type_is([2] u16, "u32"));
} @test

#scope_file
// The official compiler has no align_of or offset_of.
After_A_Byte :: struct (T: Type) { byte: u8; value: T; }
alignment_of :: ($T: Type) -> int { return type_info(After_A_Byte(T)).members[1].offset_in_bytes; }

check_size :: ($T: Type, size: int, alignment: int) {
    expect(size_of(T) == size, tprint("size_of(%) is %, the SDK says %", T, size_of(T), size));
    expect(alignment_of(T) == alignment, tprint("the alignment of % is %, the SDK says %", T, alignment_of(T), alignment));
}

check_field :: ($T: Type, field: string, offset: int, type: string) {
    for (cast(*Type_Info_Struct) type_info(T)).members if it.name == field {
        expect(it.offset_in_bytes == offset, tprint("%.% is at %, the SDK says %", T, field, it.offset_in_bytes, offset));
        rest := type;
        expect(eat_type(it.type, *rest) && rest == "", tprint("%.%: the SDK says %", T, field, type));
        return;
    }
    expect(false, tprint("% has no %", T, field));
}

check_constant :: (value: s64, expected: s64, name: string) {
    expect(value == expected, tprint("% is %, the SDK says %", name, value, expected));
}

check_type :: ($T: Type, type: string, name: string) {
    expect(type_is(T, type), tprint("% is %, the SDK says %", name, T, type));
}

check_global :: (size: int, expected: int, name: string) {
    expect(size == expected, tprint("% has % bytes, the SDK says %", name, size, expected));
}

type_is :: ($T: Type, type: string) -> bool {
    rest := type;
    if !eat_type(type_info(T), *rest) return false;
    return rest == "";
}

// Whether the text begins with this type, as tools/layout.jai writes types, and the text after it. `*void` takes a pointer to
// anything, as in C. `char` is u8: C's text.
eat_type :: (info: *Type_Info, text: *string) -> bool {
    if info.type == {
        case .INTEGER;
            i := cast(*Type_Info_Integer) info;
            if !i.signed && i.runtime_size == 1 && eat(text, "char") return true;
            return eat(text, tprint("%1%2", ifx i.signed then "s" else "u", i.runtime_size * 8));
        case .FLOAT;
            return eat(text, tprint("float%", info.runtime_size * 8));
        case .STRUCT;
            return eat(text, (cast(*Type_Info_Struct) info).name);
        case .ARRAY;
            a := cast(*Type_Info_Array) info;
            if a.array_type != .FIXED return false;
            return eat(text, tprint("[%]", a.array_count)) && eat_type(a.element_type, text);
        case .POINTER;
            to := (cast(*Type_Info_Pointer) info).pointer_to;
            if to.type == .VOID {
                if !text.count || (text.*[0] != #char "*" && text.*[0] != #char "(") return false;
                return skip_type(text);
            }
            return eat(text, "*") && eat_type(to, text);
        case .PROCEDURE;
            p := cast(*Type_Info_Procedure) info;
            if !(p.procedure_flags & .IS_C_CALL) || !eat(text, "(") return false;      // C calls no procedure that wants a context
            for p.argument_types {
                if it_index && !eat(text, ", ") return false;
                if !eat_type(it, text) return false;
            }
            if !eat(text, ") -> ") return false;
            if p.return_types.count == 0 return eat(text, "void");
            return p.return_types.count == 1 && eat_type(p.return_types[0], text);
    }
    return false;
}

skip_type :: (text: *string) -> bool {
    if eat(text, "(...)") return true;
    if eat(text, "*") return skip_type(text);
    if eat(text, "(") {
        while !eat(text, ") -> ") {
            if !skip_type(text) return false;
            eat(text, ", ");
        }
        return skip_type(text);
    }
    count := 0;
    while count < text.count && is_word(text.*[count]) count += 1;
    advance(text, count);
    return count > 0;
}

// `word` at the start of the text, and no longer word.
eat :: (text: *string, word: string) -> bool {
    if text.count < word.count || !word.count return false;
    for 0..word.count - 1 if text.*[it] != word[it] return false;
    if text.count > word.count && is_word(word[word.count - 1]) && is_word(text.*[word.count]) return false;
    advance(text, word.count);
    return true;
}

is_word :: (c: u8) -> bool { return (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || (c >= #char "0" && c <= #char "9") || c == #char "_"; }
JAI
