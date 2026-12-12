// Names in generated modules that are words of the language. Loaded by the generators that meet one, and by tools/check_generated.jai, which refuses them everywhere.
//
// Jacket takes `continue` and `case` as names of enum members. The official compiler doesn't (round 9, zstd and kbtextshape). They get an underscore in front, as the
// generator itself does for a parameter called `context`.
#import "Basic";
#import "File";
#import "String";

RESERVED_WORDS :: string.[
    "if", "ifx", "then", "else", "case", "for", "while", "break", "continue", "return", "defer", "remove", "using", "cast", "xx", "inline", "no_inline", "struct", "union", "enum",
    "enum_flags", "operator", "push_context", "interface", "size_of", "type_of", "type_info", "code_of", "initializer_of", "is_constant", "null", "true", "false", "void", "context",
];

without_comment :: (line: string) -> string {
    code := line;
    comment := find_index_from_left(code, "//");
    if comment >= 0 code.count = comment;
    return code;
}

// The places where a line declares or uses one as a name: ` continue :: ...`, `{ case :: 1; }`, `(case: s32`, `, case: s32`, `using case: X`, ` ZSTD_e_continue :: continue;`, `X :: E.case;`.
// Comments and strings aren't looked at.
find_reserved_name :: (line: string) -> start: int, word: string {
    code := without_comment(line);
    i := 0;
    while i < code.count {
        if code[i] == #char "\"" {   // a string
            i += 1;
            while i < code.count && code[i] != #char "\"" i += ifx code[i] == #char "\\" then 2 else 1;
            i += 1;
            continue;
        }
        if !is_name_start(code[i]) { i += 1; continue; }
        start := i;
        while i < code.count && is_name_part(code[i]) i += 1;
        word := slice(code, start, i - start);
        if !array_find(RESERVED_WORDS, word) continue;
        before := trim(slice(code, 0, start));
        after := trim_left(slice(code, i, code.count - i));
        last := ifx before then before[before.count - 1] else 0;
        a_name_may_start := !before || last == #char "(" || last == #char "," || last == #char "{" || last == #char ";" || before == "using" || ends_with(before, " using")
            || ends_with(before, "(using") || ends_with(before, "{using");
        if begins_with(after, ":") && a_name_may_start return start, word;
        if last == #char "." return start, word;   // a member
        is_value := word == "null" || word == "true" || word == "false" || word == "void" || word == "context";
        if begins_with(after, ";") && ends_with(before, " ::") && !is_value return start, word;
    }
    return -1, "";
}

rename_reserved_names :: (text: string) -> result: string, renamed: int {
    lines := split(text, "\n");
    renamed := 0;
    for * line: lines {
        while true {
            start, word := find_reserved_name(line.*);
            if start < 0 break;
            line.* = tprint("%_%", slice(line.*, 0, start), slice(line.*, start, line.count - start));
            renamed += 1;
        }
    }
    return join(..lines, separator = "\n"), renamed;
}

// For a generator whose header has such a name. Stops it if there's none any more, so that this call doesn't outlive its reason.
rename_reserved_names_in_file :: (path: string) {
    text, ok := read_entire_file(path);
    if !ok {
        print("cannot read %\n", path);
        exit(1);
    }
    result, renamed := rename_reserved_names(text);
    if !renamed {
        print("% has no reserved word as a name any more: take rename_reserved_names_in_file out of this generator\n", path);
        exit(1);
    }
    if !write_entire_file(path, result) exit(1);
}

#scope_file

is_name_start :: (c: u8) -> bool { return is_alpha(c) || c == #char "_"; }
is_name_part :: (c: u8) -> bool { return is_alnum(c) || c == #char "_"; }
