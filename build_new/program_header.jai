// The first line of a test that is a whole program, in tests/ or a folder below it. It's written as `jacket test` reads it:
//
//     // test: timeout(60)                           killed after 60 seconds. 120 without it
//     // test: compile_fail("text")                  must not compile, and the compiler must say the text
//     // test: warns("text")                         must compile, with a warning that says the text
//     // test: skip_on(.WINDOWS, reason = "why")     not tried there. With `mode = .CHECK`, which no run here is, it means nothing
//
// Anything else there is a failure, so that nothing is ignored by mistake.
//
// A program that's expected to end with exit code 1, by its .exit file, passes if it crashes on the official compiler, where a crash ends with 1 too. So give such a program a .stdout or .stderr as well, or
// another code.

DEFAULT_TIMEOUT_S :: 120;

// Lines that `rejections` prints around what the compiler says of one program, followed by its path in the repository.
REJECTION_BEGINS :: "@@rejection begins ";
REJECTION_ENDS   :: "@@rejection ends ";

Program_Header :: struct {
    problem: string;
    must_not_compile: bool;
    says: string;                      // what the compiler must say
    warns: string;
    timeout_s: int;
    skip_reason: string;               // why not to try it on this platform
}

// Reads the first line of a program. A problem for one that isn't understood whole.
read_header :: (text: string) -> Program_Header {
    h: Program_Header;
    h.timeout_s = DEFAULT_TIMEOUT_S;
    START :: "// test:";
    if !begins(text, START) return h;
    line_end := find_byte(text, #char "\n");
    rest := trimmed(cut(text, START.count, (ifx line_end < 0 then text.count else line_end) - START.count));
    while rest.count {
        open := find_byte(rest, #char "(");
        close := end_of_arguments(rest, open);
        if open < 0 || close < 0 { h.problem = tprint("can't read its first line at: %", rest); return h; }
        name := trimmed(cut(rest, 0, open));
        arguments := trimmed(cut(rest, open + 1, close - open - 1));
        rest = trimmed(from(rest, close + 1));
        if name == "timeout" {
            h.timeout_s = whole_number(arguments);
            if h.timeout_s < 0 h.problem = tprint("timeout(%) isn't a number of seconds", arguments);
        } else if name == "compile_fail" || name == "warns" {
            text, ok := one_quoted(arguments);
            if !ok || !text.count h.problem = tprint("%(%) isn't one quoted text", name, arguments);
            if name == "warns" h.warns = text;
            else { h.must_not_compile = true; h.says = text; }
        } else if name == "skip_on" {
            if begins(arguments, ".WINDOWS,") || arguments == ".WINDOWS" {
                #if OS == .WINDOWS h.skip_reason = arguments;
            } else if !begins(arguments, "mode = .CHECK") h.problem = tprint("this build doesn't know skip_on(%)", arguments);
        } else h.problem = tprint("this build doesn't know %(%)", name, arguments);
        if h.problem.count return h;
    }
    return h;
}

header_of :: (file: string) -> Program_Header {
    text, ok := read_entire_file(file);
    if ok return read_header(text);
    h: Program_Header;
    h.problem = "it can't be read";
    return h;
}

#scope_file

// Where the arguments that begin with the "(" at `open` end, with quoted text and \" in it passed over. -1 if they don't.
end_of_arguments :: (s: string, open: int) -> int {
    if open < 0 return -1;
    in_quotes := false;
    i := open + 1;
    while i < s.count {
        if s[i] == #char "\\" && in_quotes { i += 2; continue; }
        if s[i] == #char "\"" in_quotes = !in_quotes;
        if s[i] == #char ")" && !in_quotes return i;
        i += 1;
    }
    return -1;
}

// "a \"b\"" without its outer quotes and its backslashes. Quotes inside may also stand as they are, as `jacket test` takes them, but two texts are
// not one.
one_quoted :: (s: string) -> string, ok: bool {
    if s.count < 2 || s[0] != #char "\"" || s[s.count-1] != #char "\"" return "", false;
    if holds(s, "\", \"") return "", false;
    b: String_Builder;
    i := 1;
    while i < s.count - 1 {
        if s[i] == #char "\\" && i + 2 < s.count i += 1;
        append(*b, s[i]);
        i += 1;
    }
    return builder_to_string(*b), true;
}
