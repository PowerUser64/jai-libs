// Two faults that a generator can bring into a raw module: a reserved word as a name (see reserved_names.jai), and a name that users should reach but that comes after a `#scope_file`.
// Loaded by tools/check_generated.jai and build_new/generated_tool.jai.
#import "Basic";
#import "String";
#load "reserved_names.jai";

// What a raw module declares for itself only: the layout checks' helper.
PRIVATE_NAMES :: string.["Layout_Basic", "Layout_Of", "check_layout"];

// Each begins with the line's number and a colon. Only module.jai has names for users: another file in c/ is loaded by it.
faults_in_raw_file :: (text: string, is_module: bool) -> [..] string {
    faults: [..] string;
    hidden := false;   // after #scope_file or #scope_module
    depth := 0;
    for line: split(text, "\n") {
        start, word := find_reserved_name(line);
        if start >= 0 array_add(*faults, copy_string(tprint("%: `%` is a reserved word on the official compiler: see tools/reserved_names.jai", it_index + 1, word)));
        if !is_module continue;
        code := without_comment(line);
        if !depth {
            if begins_with(code, "#scope_export") hidden = false;
            else if begins_with(code, "#scope_file") || begins_with(code, "#scope_module") hidden = true;
            declared := declared_name(code);
            if hidden && declared && !array_find(PRIVATE_NAMES, declared) {
                array_add(*faults, copy_string(tprint("%: users can't reach `%`, which comes after a #scope_file. Put #scope_export before it, in the generator's footer", it_index + 1, declared)));
            }
        }
        for 0..code.count - 1 { if code[it] == #char "{" depth += 1; if code[it] == #char "}" depth -= 1; }
    }
    return faults;
}

// `NAME ::`, `NAME :` or `#if ... NAME ::` at the start of a line. Empty if there's none.
declared_name :: (code: string) -> string {
    text := code;
    if begins_with(text, "#if ") {
        at := find_index_from_left(text, " :: ");
        if at < 0 return "";
        space := at;
        while space > 0 && text[space - 1] != #char " " space -= 1;
        text = slice(text, space, text.count - space);
    }
    count := 0;
    while count < text.count && (is_alnum(text[count]) || text[count] == #char "_") count += 1;
    if !count || is_digit(text[0]) return "";
    rest := trim_left(slice(text, count, text.count - count));
    return ifx begins_with(rest, ":") then slice(text, 0, count) else "";
}
