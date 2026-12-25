// Fails on code forms that Jacket accepts but the official Jai compiler rejects, so main keeps to forms both accept.
// P1 to P8 were probed on the official compiler (tests/official/ on ci/jai-compat; reports of 2026-12-10). P9 and P10 were not:
// they are what Jacket's own documents say is Jacket's alone (docs/OFFICIAL_JAI_COMPATIBILITY.md there, entries 23, 24 and 28).
//
//   P1  #assert(expr, "message")            write  #assert expr "message";
//   P2  return f(...) forwarding several return values from a procedure that returns several: destructure, then return them
//   P3  ..varargs on a #c_call procedure (or procedure type) that is not #foreign or #elsewhere
//   P4  #align on a procedure-typed field or variable ("Invalid directive in procedure header")
//   P5  #scope_file, #scope_module or #scope_export inside an #expand body (for_expansion included)
//   P6  #module_parameters inside #if (or any block): put it at the module's top level
//   P7  NewArray or New with a named argument: NewArray takes positional arguments. For New(T, initialized = false), write
//       NewArray(1, T, false)
//   P8  #system_library or #library,system naming a library without its "lib" prefix ("m" for libm) where the branch can
//       run on Linux or macOS. Windows-only branches keep their names ("kernel32"); a macOS-only branch may name a
//       framework (a capitalized name such as "CoreFoundation"). Systems this repository doesn't target don't count.
//   P9  a name only Jacket has (BUILD_OS, BUILD_CPU, black_box), its ordered atomics declared with #intrinsic, or a note only
//       Jacket's compiler acts on (@Interpolates, @Module_Asm). A file's own declaration of such a name is its own
//   P10 #import "Extensions/..." in a library module. Tests, tools, examples, benches and build.jai are left out for now
//       The ordered atomics, the notes and P10 are fine inside `#if #exists(BUILD_OS) { ... }`, which only Jacket compiles; more
//       conditions may follow with &&, and its else isn't covered.
//   P11 offset_of and align_of, which only Jacket has: read type_info (round 6 of the probes, question layout_directives)
//   P12 `return with a backtick: write  return,invoker  (deprecated, and to be removed: round 6, question return_backtick)
//   P13 tprint, print, sprint, log or print_to_builder with a literal format string that has more % than there are arguments. `%%` is two
//       of them, not a percent sign (round 6, probe ws_memory: an error for tprint; Jacket only warns)
//   P14 enum_flags without a type, and an enum without one in a folder `c`, where the raw modules are. It compiles on both, with
//       other sizes: without a type, enum_flags has 4 bytes on Jacket 0.45.0 and 8 on the official compiler, and an enum has 8 on both
//       (round 13, probe enum_sizes). A struct shared with C would have other offsets, with no message.
//   P15 `continue` or `case` as a name: after a dot (`.continue`, `E.case`), or before `:`, `::`, `:=` or `=` (`continue :: 0;` in an enum, a
//       parameter, `a, continue := f();`, `using case: T`, `S.{continue = 1}`, `g(continue = 1)`). The words themselves never stand there. Jacket 0.44.0
//       takes the enum members (`continue ::`, `case ::`) and the forms after a dot; it refuses `case: int;` in a struct and `continue` as a parameter.
//       The other forms, and 0.45.0, weren't checked. The official compiler refuses `.continue` as an argument with "Error in unary expression" (round 18,
//       the published zstd 1.6.0-1), and the enum members `continue ::` and `case ::` (round 9). Other words of the language weren't tried. Give it
//       another name, as tools/reserved_names.jai does for the raw modules (`_continue`), or use C's name (`.ZSTD_e_continue`).
//
// Two more differences need types, so only tools/translate finds them: `x | (ifx c then 2 else 0)` beside anything but an s64, and a cast to Type
// from a *Type_Info.
//
// It reads Jai source as tokens, so comments, strings and here-strings never match.
//
// Usage, from the repository's root, once `jaic .github/official-forms/check.jai -exe .build/official_forms` has compiled it:
//   .build/official_forms check [root]       every .jai under root (an absolute path; by default the
//                                                                         repository holding this file), skipping folders
//                                                                         whose name starts with ".", "target" folders and the jacket submodule
//   .build/official_forms self-test           checks the files in fixtures/ against their "// expect:"
//                                                                         markers
//   .build/official_forms named-args [root]   lists calls with named arguments to procedures this
//                                                                         repository doesn't declare (a survey, not a check)
//
// allowed.txt lists findings that are known and kept for now (one per line: path, pattern, the trimmed source line, separated
// by tabs). Each line covers one finding, and must still match one, so a fixed finding has to be removed from it.

#import "Basic";
#import "String";
#import "File";
#import "File_Utilities";
#import "Hash_Table";

HERE :: #filepath;

main :: () {
    args := get_command_line_arguments();
    // What follows the program's own name.
    rest: [..] string;
    seen_dash := false;
    for args {
        if it_index == 0 continue;
        if !seen_dash && it == "--" { seen_dash = true; continue; }
        array_add(*rest, it);
    }
    if rest.count == 0 { usage(); exit(2); }

    mode := rest[0];
    if mode == "check" {
        root := ifx rest.count > 1 then rest[1] else repo_root();
        exit(cast(s32) run_check(root));
    } else if mode == "self-test" {
        exit(cast(s32) run_self_test());
    } else if mode == "named-args" {
        root := ifx rest.count > 1 then rest[1] else repo_root();
        run_named_args(root);
        exit(0);
    }
    usage();
    exit(2);
}

// The repository's root: two folders up from this file, wherever this was started.
repo_root :: () -> string {
    dir := path_strip_filename(HERE);                      // ".../.github/official-forms/"
    while ends_with(dir, "/") dir.count -= 1;
    for 1..2 {
        slash := find_index_from_right(dir, #char "/");
        if slash < 0 return ".";
        dir.count = slash;
    }
    return dir;
}

usage :: () {
    print("usage: official_forms check [root] | self-test | named-args [root]\n");
}

// ---------------------------------------------------------------------------------------------------------------------
// Tokens

Kind :: enum u8 { IDENT; DIRECTIVE; STRING; HERE_STRING; NUMBER; PUNCT; }

Token :: struct {
    kind: Kind;
    text: string;
    line: int;
}

is_ident_start :: (c: u8) -> bool { return (c >= #char "a" && c <= #char "z") || (c >= #char "A" && c <= #char "Z") || c == #char "_" || c >= 0x80; }
is_ident_char :: (c: u8) -> bool { return is_ident_start(c) || is_digit(c); }
is_digit :: (c: u8) -> bool { return c >= #char "0" && c <= #char "9"; }

TWO_CHAR :: string.["::", ":=", "->", "==", "!=", "<=", ">=", "..", "&&", "||", "<<", ">>", "+=", "-=", "*=", "/=", "%=", "|=", "&=", "^=", "=>"];

// Returns false (with a message) on text it can't read as Jai: an unclosed string, comment or here-string.
tokenize :: (src: string, tokens: *[..] Token) -> ok: bool, message: string {
    i := 0;
    line := 1;
    n := src.count;
    while i < n {
        c := src[i];
        if c == #char "\n" { line += 1; i += 1; continue; }
        if c == #char " " || c == #char "\t" || c == #char "\r" { i += 1; continue; }

        if c == #char "/" && i + 1 < n && src[i+1] == #char "/" {
            while i < n && src[i] != #char "\n" i += 1;
            continue;
        }
        if c == #char "/" && i + 1 < n && src[i+1] == #char "*" {
            depth := 1;
            start_line := line;
            i += 2;
            while i < n && depth > 0 {
                if src[i] == #char "\n" line += 1;
                if src[i] == #char "/" && i + 1 < n && src[i+1] == #char "*" { depth += 1; i += 2; continue; }
                if src[i] == #char "*" && i + 1 < n && src[i+1] == #char "/" { depth -= 1; i += 2; continue; }
                i += 1;
            }
            if depth > 0 return false, tprint("unclosed comment from line %", start_line);
            continue;
        }
        if c == #char "\"" {
            start := i;
            start_line := line;
            i += 1;
            while i < n && src[i] != #char "\"" {
                if src[i] == #char "\\" && i + 1 < n i += 1;
                if src[i] == #char "\n" line += 1;
                i += 1;
            }
            if i >= n return false, tprint("unclosed string from line %", start_line);
            i += 1;
            array_add(tokens, .{.STRING, slice(src, start + 1, i - start - 2), start_line});
            continue;
        }
        if c == #char "#" && i + 1 < n && is_ident_start(src[i+1]) {
            start := i;
            i += 1;
            while i < n && is_ident_char(src[i]) i += 1;
            word := slice(src, start, i - start);
            if word != "#string" {
                array_add(tokens, .{.DIRECTIVE, word, line});
                continue;
            }
            // A here-string: #string[,flags] NAME, the rest of the line blank, then lines up to one starting with NAME.
            start_line := line;
            while i < n && src[i] == #char "," {
                i += 1;
                while i < n && src[i] != #char " " && src[i] != #char "\t" && src[i] != #char "\n" i += 1;
            }
            while i < n && (src[i] == #char " " || src[i] == #char "\t") i += 1;
            tag_start := i;
            while i < n && is_ident_char(src[i]) i += 1;
            tag := slice(src, tag_start, i - tag_start);
            if tag.count == 0 return false, tprint("here-string without a name on line %", start_line);
            while i < n && src[i] != #char "\n" i += 1;
            if i < n { i += 1; line += 1; }
            body_start := i;
            closed := false;
            while i < n {
                line_end := i;
                while line_end < n && src[line_end] != #char "\n" line_end += 1;
                j := i;
                while j < line_end && (src[j] == #char " " || src[j] == #char "\t") j += 1;
                if line_end - j >= tag.count && slice(src, j, tag.count) == tag && (j + tag.count >= line_end || !is_ident_char(src[j + tag.count])) {
                    array_add(tokens, .{.HERE_STRING, slice(src, body_start, i - body_start), start_line});
                    i = j + tag.count;
                    closed = true;
                    break;
                }
                i = line_end;
                if i < n { i += 1; line += 1; }
            }
            if !closed return false, tprint("unclosed here-string from line %", start_line);
            continue;
        }
        if is_ident_start(c) {
            start := i;
            while i < n && is_ident_char(src[i]) i += 1;
            array_add(tokens, .{.IDENT, slice(src, start, i - start), line});
            continue;
        }
        if is_digit(c) {
            start := i;
            while i < n {
                if is_ident_char(src[i]) { i += 1; continue; }
                if src[i] == #char "." && i + 1 < n && is_digit(src[i+1]) { i += 1; continue; }
                break;
            }
            array_add(tokens, .{.NUMBER, slice(src, start, i - start), line});
            continue;
        }
        if i + 1 < n {
            two := slice(src, i, 2);
            matched := false;
            for TWO_CHAR if it == two { matched = true; break; }
            if matched {
                array_add(tokens, .{.PUNCT, two, line});
                i += 2;
                continue;
            }
        }
        array_add(tokens, .{.PUNCT, slice(src, i, 1), line});
        i += 1;
    }
    return true, "";
}

// ---------------------------------------------------------------------------------------------------------------------
// Findings

Finding :: struct {
    path: string;
    line: int;
    pattern: int;
    message: string;
}

PATTERN_NAMES :: string.[
    "",
    "#assert with parentheses and a message: write  #assert expr \"message\";",
    "return forwards several return values from a call: destructure, then return them",
    "varargs on a #c_call procedure: allowed only with #foreign or #elsewhere",
    "#align on a procedure type: remove it (pad explicitly if the offset would change)",
    "scope directive inside an #expand body or for_expansion",
    "#module_parameters inside #if or a block: put it at the module's top level",
    "NewArray or New with a named argument: use NewArray with positional arguments",
    "system library named without its \"lib\" prefix where the branch can run on Linux or macOS",
    "a name or note only Jacket has",
    "a library module imports one of Jacket's Extensions",
    "offset_of and align_of are Jacket's: read type_info(T).members, or what comes after a byte in a struct",
    "a backticked return: write  return,invoker",
    "a format string with more % than arguments (%% is two of them)",
    "an enum without a type, whose size may differ on the official compiler: name it, as in  enum_flags u32",
    "a word of the language as a name (a member, an enum literal): give it another name, as _continue",
];

PATTERN_COUNT :: 15;

// Words of the language that the official compiler has refused as names (P15). Jacket takes both. tools/reserved_names.jai keeps a longer list
// out of the raw modules; the others weren't tried there, and hand-written code has one of them (`interface`, a member in audio-plugin's au/module.jai).
REFUSED_WORDS :: string.["continue", "case"];

JACKET_NAMES :: string.["BUILD_OS", "BUILD_CPU", "black_box"];
JACKET_NOTES :: string.["Interpolates", "Module_Asm"];

// Whether an #if condition can hold only with Jacket: #exists(BUILD_OS), alone or with more conditions joined by &&.
is_jacket_gate :: (cond: [] Token) -> bool {
    depth := 0;
    found := false;
    for k, n: cond {
        if k.kind == .PUNCT && depth == 0 && k.text == "||" return false;
        if k.kind == .PUNCT && (k.text == "(" || k.text == "[") depth += 1;
        else if k.kind == .PUNCT && (k.text == ")" || k.text == "]") depth -= 1;
        if depth != 0 || k.text != "#exists" || n + 3 >= cond.count continue;
        starts := n == 0 || cond[n-1].text == "&&";
        ends := n + 4 == cond.count || cond[n+4].text == "&&";
        if starts && ends && cond[n+1].text == "(" && cond[n+2].text == "BUILD_OS" && cond[n+3].text == ")" found = true;
    }
    return found;
}

// Whether the file declares `name` itself: a constant, variable, member, parameter or enum value.
declares :: (t: [] Token, name: string) -> bool {
    for k, n: t {
        if k.kind != .IDENT || k.text != name || n + 1 >= t.count continue;
        next := t[n+1].text;
        if next == "::" || next == ":" || next == ":=" return true;
        if next == ";" && n > 0 && (t[n-1].text == "{" || t[n-1].text == ";") return true;
    }
    return false;
}

// Whether `name` is what this file calls a module it imports.
is_module_name :: (t: [] Token, name: string) -> bool {
    if name == "Basic" return true;
    for k, n: t if k.kind == .IDENT && k.text == name && n + 2 < t.count && t[n+1].text == "::" && t[n+2].text == "#import" return true;
    return false;
}

is_one_of :: (name: string, list: [] string) -> bool {
    for list if it == name return true;
    return false;
}

// Whether programs that use a library compile this file, as far as its path says.
is_library_code :: (path: string) -> bool {
    if path == "build.jai" return false;
    for split(path, "/") if is_one_of(it, .["tests", "tools", "examples", "benches"]) return false;
    return true;
}

// Whether the file is in a folder `c`, as the raw modules are.
is_raw_module :: (path: string) -> bool {
    folders := split(path, "/",, temp);
    for 0..folders.count - 2 if folders[it] == "c" return true;
    return false;
}

// Whether the body follows `enum` or `enum_flags` at `i`, with nothing between but directives such as #specified and notes.
enum_has_no_type :: (t: [] Token, i: int) -> bool {
    j := i + 1;
    while j < t.count {
        if t[j].kind == .DIRECTIVE { j += 1; continue; }
        if t[j].kind != .PUNCT || t[j].text != "@" break;
        j += 2;   // the note's name
        if j < t.count && t[j].kind == .PUNCT && t[j].text == "(" j = match_close(t, j) + 1;
    }
    return j < t.count && t[j].kind == .PUNCT && t[j].text == "{";
}

// ---------------------------------------------------------------------------------------------------------------------
// Which operating systems a piece of code can be compiled for, as a bit set.

OS_WINDOWS :: 1;
OS_LINUX   :: 2;
OS_MACOS   :: 4;
OS_OTHER   :: 8;   // Android, iOS, WASM and anything else
OS_ALL     :: 15;
OS_LIST :: int.[OS_WINDOWS, OS_LINUX, OS_MACOS, OS_OTHER];

Tri :: enum u8 { F; T; U; }
tri_not :: (a: Tri) -> Tri { if a == .T return .F; if a == .F return .T; return .U; }
tri_and :: (a: Tri, b: Tri) -> Tri { if a == .F || b == .F return .F; if a == .T && b == .T return .T; return .U; }
tri_or  :: (a: Tri, b: Tri) -> Tri { if a == .T || b == .T return .T; if a == .F && b == .F return .F; return .U; }

Cond_Eval :: struct {
    tokens: [] Token;
    at: int;
    os: int;
}

// Three-valued evaluation of an #if condition for one OS: `OS == .X` and `OS != .X` are known, anything else is unknown.
eval_or :: (e: *Cond_Eval) -> Tri {
    v := eval_and(e);
    while e.at < e.tokens.count && e.tokens[e.at].text == "||" { e.at += 1; v = tri_or(v, eval_and(e)); }
    return v;
}
eval_and :: (e: *Cond_Eval) -> Tri {
    v := eval_unary(e);
    while e.at < e.tokens.count && e.tokens[e.at].text == "&&" { e.at += 1; v = tri_and(v, eval_unary(e)); }
    return v;
}
eval_unary :: (e: *Cond_Eval) -> Tri {
    t := e.tokens;
    if e.at >= t.count return .U;
    if t[e.at].kind == .PUNCT && t[e.at].text == "!" { e.at += 1; return tri_not(eval_unary(e)); }
    if t[e.at].kind == .PUNCT && t[e.at].text == "(" {
        e.at += 1;
        v := eval_or(e);
        if e.at < t.count && t[e.at].text == ")" e.at += 1;
        return v;
    }
    if t[e.at].kind == .IDENT && t[e.at].text == "OS" && e.at + 3 < t.count + 0 && (t[e.at+1].text == "==" || t[e.at+1].text == "!=")
        && t[e.at+2].text == "." && t[e.at+3].kind == .IDENT {
        equal := t[e.at+1].text == "==";
        name := t[e.at+3].text;
        e.at += 4;
        named := OS_OTHER;
        if name == "WINDOWS" named = OS_WINDOWS;
        else if name == "LINUX" named = OS_LINUX;
        else if name == "MACOS" named = OS_MACOS;
        v: Tri;
        if named == OS_OTHER && e.os == OS_OTHER v = .U;       // two "other" systems may or may not be the same
        else v = ifx named == e.os then Tri.T else Tri.F;
        if !equal v = tri_not(v);
        return v;
    }
    // Something else: skip one operand (balanced) and call it unknown.
    depth := 0;
    while e.at < t.count {
        s := t[e.at].text;
        if t[e.at].kind == .PUNCT {
            if s == "(" || s == "[" depth += 1;
            else if s == ")" || s == "]" { if depth == 0 break; depth -= 1; }
            else if depth == 0 && (s == "&&" || s == "||") break;
        }
        e.at += 1;
    }
    return .U;
}

// The systems for which the condition may be true, and those for which it is certainly true.
os_masks :: (cond: [] Token) -> maybe: int, surely: int {
    maybe, surely := 0;
    for os: OS_LIST {
        e := Cond_Eval.{tokens = cond, os = os};
        v := eval_or(*e);
        if v != .F maybe |= os;
        if v == .T surely |= os;
    }
    return maybe, surely;
}

// ---------------------------------------------------------------------------------------------------------------------
// The scan

Frame_Kind :: enum u8 { FILE; BLOCK; PROC; IF; }

Frame :: struct {
    kind: Frame_Kind;
    nret: int;              // PROC: how many values it returns
    ret_defaults: bool;     // PROC: some return values have defaults
    expand: bool;           // inside an #expand body
    jacket: bool;           // inside `#if #exists(BUILD_OS) {`
    os: int;                // systems this code can be compiled for
    if_surely: int;         // IF: systems for which some #if of the chain so far is surely true
    stmt_if_os: int;        // a brace-less #if statement at this level: its systems, while it lasts (0: none)
}

Header :: struct {
    nret: int;
    ret_defaults: bool;
    expand: bool;
}

Brace_Mark :: enum u8 { NONE; PROC; IF; MODIFY; }

Chain :: struct {
    active: bool;
    depth: int;
    surely: int;            // systems for which an #if of the finished chain was surely true
}

Load :: struct {
    path: string;   // as written
    os: int;        // the systems the #load is compiled for, within its file
}

// `file_os`: the systems the whole file is compiled for (from the #if around the #load that brings it in).
scan :: (path: string, tokens: [] Token, findings: *[..] Finding, file_os := OS_ALL, loads: *[..] Load = null) {
    add :: (line: int, pattern: int, message := "") #expand {
        array_add(findings, .{path, line, pattern, ifx message then message else PATTERN_NAMES[pattern]});
    }

    t := tokens;
    // Every token, since the scan below passes over #if conditions. `#exists(NAME)` is how code asks whether it has the name.
    for k, n: t {
        if k.kind != .IDENT || !is_one_of(k.text, JACKET_NAMES) continue;
        // `Basic.BUILD_OS` is the compiler's; `box.black_box` is a member, and `.BUILD_OS` an enum value.
        if n > 0 && t[n-1].text == "." {
            if n < 2 || t[n-2].kind != .IDENT || !is_module_name(t, t[n-2].text) continue;
        } else if declares(t, k.text) continue;
        if n > 1 && t[n-1].text == "(" && t[n-2].text == "#exists" continue;
        add(k.line, 9, tprint("%: a name only Jacket has", k.text));
    }

    marks := NewArray(t.count, Brace_Mark);
    headers := NewArray(t.count, Header);
    if_os := NewArray(t.count, int);       // for an IF brace: its systems
    if_surely := NewArray(t.count, int);   // for an IF brace: the chain's surely-true systems including it
    if_jacket := NewArray(t.count, bool);  // for an IF brace: only Jacket compiles it
    defer array_free(if_jacket);
    defer { array_free(marks); array_free(headers); array_free(if_os); array_free(if_surely); }

    stack: [..] Frame;
    defer array_free(stack);
    array_add(*stack, .{kind = .FILE, os = file_os});

    stmt_start := true;
    chain: Chain;          // an #if chain that just ended, which an `else` may continue
    stmt_if_depth := -1;   // depth of a running brace-less #if statement
    stmt_if_surely := 0;

    current_os :: () -> int #expand {
        f := *stack[stack.count - 1];
        os := f.os;
        if stmt_if_depth == stack.count - 1 os &= f.stmt_if_os;
        return os;
    }
    nearest_proc :: () -> *Frame #expand {
        for < stack if it.kind == .PROC || it.kind == .FILE return *it;
        return *stack[0];
    }
    end_stmt_if :: () #expand {
        // A brace-less #if statement ended: its chain may continue with `else`.
        if stmt_if_depth == stack.count - 1 {
            stack[stack.count - 1].stmt_if_os = 0;
            stmt_if_depth = -1;
            chain = .{true, stack.count - 1, stmt_if_surely};
        }
    }

    i := 0;
    while i < t.count {
        tok := t[i];
        starts := stmt_start;
        stmt_start = false;

        // A note (`@test`) after a declaration doesn't start a statement.
        if tok.kind == .PUNCT && tok.text == "@" && i + 1 < t.count && t[i+1].kind == .IDENT {
            if is_one_of(t[i+1].text, JACKET_NOTES) && !stack[stack.count - 1].jacket add(tok.line, 9, tprint("@%: a note only Jacket acts on", t[i+1].text));
            stmt_start = starts;
            i += 2;
            continue;
        }

        if starts && !(tok.kind == .IDENT && tok.text == "else") {
            if chain.active && chain.depth == stack.count - 1 chain.active = false;
        }

        // #if and else at the start of a statement
        if starts && ((tok.kind == .DIRECTIVE && tok.text == "#if") || (tok.kind == .IDENT && tok.text == "else" && chain.active && chain.depth == stack.count - 1)) {
            parent := current_os();
            excluded := 0;
            j := i;
            if tok.text == "else" {
                excluded = chain.surely;
                chain.active = false;
                j += 1;
            }
            has_cond := j < t.count && t[j].kind == .DIRECTIVE && t[j].text == "#if";
            maybe, surely := OS_ALL, OS_ALL;
            body := j;
            if has_cond {
                cond_start := j + 1;
                body = cond_end(t, cond_start);
                maybe, surely = os_masks(array_view(t, cond_start, body - cond_start));
            }
            os := parent & maybe & ~excluded;
            chain_surely := excluded | (surely & ~excluded);
            if !has_cond chain_surely = OS_ALL;
            if body < t.count && t[body].text == "{" && t[body].kind == .PUNCT {
                marks[body] = .IF;
                if_os[body] = os;
                if_surely[body] = chain_surely;
                if has_cond if_jacket[body] = is_jacket_gate(array_view(t, j + 1, body - j - 1));
                i = body;
                continue;   // the brace itself is handled below
            }
            // Brace-less: the next statement is under the condition.
            f := *stack[stack.count - 1];
            f.stmt_if_os = os;
            stmt_if_depth = stack.count - 1;
            stmt_if_surely = chain_surely;
            i = body;
            stmt_start = true;   // the guarded declaration starts a statement of its own
            continue;
        }

        if tok.kind == .PUNCT {
            if tok.text == "{" {
                parent_frame := stack[stack.count - 1];
                frame := Frame.{kind = .BLOCK, os = current_os(), expand = parent_frame.expand, jacket = parent_frame.jacket || if_jacket[i]};
                if marks[i] == .PROC {
                    h := headers[i];
                    frame.kind = .PROC;
                    frame.nret = h.nret;
                    frame.ret_defaults = h.ret_defaults;
                    frame.expand = parent_frame.expand || h.expand;
                } else if marks[i] == .MODIFY {
                    frame.kind = .PROC;   // its returns are its own
                } else if marks[i] == .IF {
                    frame.kind = .IF;
                    frame.os = if_os[i];
                    frame.if_surely = if_surely[i];
                } else if i > 0 && t[i-1].kind == .DIRECTIVE && t[i-1].text == "#run" {
                    frame.kind = .PROC;
                }
                array_add(*stack, frame);
                stmt_start = true;
                i += 1;
                continue;
            }
            if tok.text == "}" {
                if stack.count > 1 {
                    closed := pop(*stack);
                    if stmt_if_depth >= stack.count {
                        stmt_if_depth = -1;   // closed by the brace around it
                    }
                    end_stmt_if();
                    if closed.kind == .IF chain = .{true, stack.count - 1, closed.if_surely};
                }
                stmt_start = true;
                i += 1;
                continue;
            }
            if tok.text == ";" {
                end_stmt_if();
                stmt_start = true;
                i += 1;
                continue;
            }
            if tok.text == "(" && is_param_list_start(t, i) {
                check_header(path, t, i, marks, headers, findings);
            }
            i += 1;
            continue;
        }

        if tok.kind == .DIRECTIVE {
            if tok.text == "#assert" && i + 1 < t.count && t[i+1].text == "(" && t[i+1].kind == .PUNCT {
                close := match_close(t, i + 1);
                if count_top_level_commas(t, i + 2, close) > 0 add(tok.line, 1);
            } else if tok.text == "#scope_file" || tok.text == "#scope_module" || tok.text == "#scope_export" {
                if stack[stack.count - 1].expand add(tok.line, 5);
                stmt_start = true;   // a scope directive has no `;`
                i += 1;
                continue;
            } else if tok.text == "#load" && i + 1 < t.count && t[i+1].kind == .STRING {
                if loads array_add(loads, .{t[i+1].text, current_os()});
            } else if tok.text == "#import" && i + 1 < t.count && t[i+1].kind == .STRING {
                if begins_with(t[i+1].text, "Extensions/") && is_library_code(path) && !stack[stack.count - 1].jacket add(tok.line, 10, tprint("a library module imports \"%\", which only Jacket has", t[i+1].text));
            } else if tok.text == "#module_parameters" {
                if stack.count > 1 || stmt_if_depth >= 0 || !starts add(tok.line, 6);
            } else if tok.text == "#system_library" || tok.text == "#library" {
                system := tok.text == "#system_library";
                j := i + 1;
                while j + 1 < t.count && t[j].text == "," && t[j].kind == .PUNCT {
                    if t[j+1].text == "system" system = true;
                    j += 2;
                }
                if system && j < t.count && t[j].kind == .STRING {
                    name := t[j].text;
                    slash := find_index_from_right(name, #char "/");
                    base := ifx slash >= 0 then slice(name, slash + 1, name.count - slash - 1) else name;
                    if !begins_with(base, "lib") {
                        os := current_os();
                        framework := base.count > 0 && base[0] >= #char "A" && base[0] <= #char "Z";
                        // Only the systems this repository targets count (not Android, iOS or WASM).
                        bad := (os & OS_LINUX) != 0 || ((os & OS_MACOS) != 0 && !framework);
                        if bad add(tok.line, 8, tprint("system library \"%\" named without its \"lib\" prefix (compiled for %)", name, os_names(os)));
                    }
                }
            }
            i += 1;
            continue;
        }

        if tok.kind == .IDENT {
            called := i + 1 < t.count && t[i+1].kind == .PUNCT && t[i+1].text == "(" && !(i > 0 && t[i-1].text == ".");
            if called && (tok.text == "offset_of" || tok.text == "align_of") add(tok.line, 11);
            if tok.text == "return" && i > 0 && t[i-1].kind == .PUNCT && t[i-1].text == "`" add(tok.line, 12);
            if too_few_arguments(t, i) add(tok.line, 13);
            if (tok.text == "enum_flags" || (tok.text == "enum" && is_raw_module(path))) && enum_has_no_type(t, i) add(tok.line, 14);
            if is_one_of(tok.text, REFUSED_WORDS) {
                after_dot := i > 0 && t[i-1].kind == .PUNCT && t[i-1].text == ".";
                // As a statement, `continue` and `case` are followed by `;`, a label, a value or a dot, never by these.
                declared := i + 1 < t.count && t[i+1].kind == .PUNCT && (t[i+1].text == "::" || t[i+1].text == ":" || t[i+1].text == ":=" || t[i+1].text == "=");
                if after_dot || declared add(tok.line, 15, tprint("%: a word of the language as a name (a member, an enum literal): give it another name, as _%", tok.text, tok.text));
            }
            if tok.text == "return" {
                proc := nearest_proc();
                if proc.kind == .PROC && proc.nret >= 2 {
                    end := statement_end(t, i + 1);
                    if end > i + 1 && count_top_level_commas(t, i + 1, end) == 0 {
                        if proc.ret_defaults add(tok.line, 2, "a single value returned from a procedure that returns several (some with defaults): if it is a call returning several, destructure it");
                        else add(tok.line, 2);
                    }
                }
            } else if (tok.text == "NewArray" || tok.text == "New") && i + 1 < t.count && t[i+1].text == "(" {
                close := match_close(t, i + 1);
                // `New(T,, allocator = a)` sets the context, not an argument.
                for i+2..close-1 if t[it].text == "," && t[it].kind == .PUNCT && t[it+1].text == "," && t[it+1].kind == .PUNCT { close = it; break; }
                if has_named_argument(t, i + 1, close) add(tok.line, 7);
            } else if begins_with(tok.text, "atomic_") && ends_with(tok.text, "_order") && !stack[stack.count - 1].jacket && i + 1 < t.count && t[i+1].text == "::" {
                end := statement_end(t, i + 1);
                for i+2..end-1 if t[it].kind == .DIRECTIVE && t[it].text == "#intrinsic" { add(tok.line, 9, tprint("%: an intrinsic only Jacket has", tok.text)); break; }
            }
        }
        i += 1;
    }
}

os_names :: (os: int) -> string {
    b: String_Builder;
    if os & OS_WINDOWS append(*b, "Windows ");
    if os & OS_LINUX append(*b, "Linux ");
    if os & OS_MACOS append(*b, "macOS ");
    if os & OS_OTHER append(*b, "others ");
    s := builder_to_string(*b);
    if s.count > 0 s.count -= 1;
    return s;
}

// Where an #if condition starting at `at` ends: at its `{`, or where the guarded statement starts.
cond_end :: (t: [] Token, at: int) -> int {
    depth := 0;
    j := at;
    while j < t.count {
        k := t[j];
        if k.kind == .PUNCT {
            if k.text == "(" || k.text == "[" depth += 1;
            else if k.text == ")" || k.text == "]" depth -= 1;
            else if depth == 0 && (k.text == "{" || k.text == ";") return j;
        } else if depth == 0 && j > at {
            if k.kind == .IDENT && j + 1 < t.count && (t[j+1].text == "::" || t[j+1].text == ":" || t[j+1].text == ":=") return j;
            if k.kind == .IDENT && (k.text == "return" || k.text == "if" || k.text == "for" || k.text == "while" || k.text == "using" || k.text == "defer") return j;
            if k.kind == .DIRECTIVE {
                if k.text == "#load" || k.text == "#import" || k.text == "#assert" || k.text == "#module_parameters" || k.text == "#insert"
                    || k.text == "#scope_file" || k.text == "#scope_module" || k.text == "#scope_export" || k.text == "#placeholder" || k.text == "#add_context"
                    return j;
            }
            // A call statement: `name(` after a complete operand (an identifier or a closing parenthesis).
            if k.kind == .IDENT && j + 1 < t.count && t[j+1].text == "(" {
                prev := t[j-1];
                if prev.kind == .IDENT || prev.kind == .NUMBER || prev.kind == .STRING || prev.text == ")" || prev.text == "]" return j;
            }
        }
        j += 1;
    }
    return j;
}

match_close :: (t: [] Token, open: int) -> int {
    depth := 0;
    for j: open..t.count-1 {
        if t[j].kind != .PUNCT continue;
        s := t[j].text;
        if s == "(" || s == "[" || s == "{" depth += 1;
        else if s == ")" || s == "]" || s == "}" { depth -= 1; if depth == 0 return j; }
    }
    return t.count;
}

count_top_level_commas :: (t: [] Token, from: int, to: int) -> int {
    depth, commas := 0;
    for j: from..to-1 {
        if t[j].kind != .PUNCT continue;
        s := t[j].text;
        if s == "(" || s == "[" || s == "{" depth += 1;
        else if s == ")" || s == "]" || s == "}" depth -= 1;
        else if s == "," && depth == 0 commas += 1;
    }
    return commas;
}

// The `;` ending the statement that starts at `from` (or the `}` closing its block).
statement_end :: (t: [] Token, from: int) -> int {
    depth := 0;
    for j: from..t.count-1 {
        if t[j].kind != .PUNCT continue;
        s := t[j].text;
        if s == "(" || s == "[" || s == "{" depth += 1;
        else if s == ")" || s == "]" || s == "}" { if depth == 0 return j; depth -= 1; }
        else if s == ";" && depth == 0 return j;
    }
    return t.count;
}

// A call of one of the standard library's formatting procedures, with a literal format string that takes more arguments than it's given.
too_few_arguments :: (t: [] Token, i: int) -> bool {
    name := t[i].text;
    index := 0;
    if name == "print_to_builder" index = 1;
    else if !(name == "tprint" || name == "print" || name == "sprint" || name == "log") return false;
    if i + 1 >= t.count || t[i+1].kind != .PUNCT || t[i+1].text != "(" return false;
    close := match_close(t, i + 1);
    if close >= t.count return false;
    number, given, wanted := 0;
    depth := 0;
    start := i + 2;
    for j: i+2..close {
        s := t[j];
        ends := j == close;
        if s.kind == .PUNCT && !ends {
            if s.text == "(" || s.text == "[" || s.text == "{" depth += 1;
            else if s.text == ")" || s.text == "]" || s.text == "}" depth -= 1;
            else if s.text == "," && depth == 0 ends = true;
        }
        if !ends continue;
        if start >= j break;   // `,, temp` sets the context
        if number == index {
            if j != start + 1 || !(t[start].kind == .STRING || t[start].kind == .HERE_STRING) return false;
            wanted = format_arguments(t[start].text);
        } else if number > index {
            if t[start].text == ".." && t[start].kind == .PUNCT return false;
            if !(t[start].kind == .IDENT && t[start+1].text == "=") given += 1;
        }
        number += 1;
        start = j + 1;
    }
    return wanted > given;
}

// `%` takes the next argument and `%2` the second, after which `%` is the third.
format_arguments :: (text: string) -> int {
    next, most := 0;
    i := 0;
    while i < text.count {
        if text[i] == #char "\\" { i += 2; continue; }
        if text[i] != #char "%" { i += 1; continue; }
        i += 1;
        number := 0;
        while i < text.count && is_digit(text[i]) { number = number * 10 + text[i] - #char "0"; i += 1; }
        next = ifx number then number else next + 1;
        most = max(most, next);
    }
    return most;
}

has_named_argument :: (t: [] Token, open: int, close: int) -> bool {
    depth := 0;
    arg_start := true;
    for j: open+1..close-1 {
        k := t[j];
        if arg_start && depth == 0 && k.kind == .IDENT && j + 1 < close && t[j+1].kind == .PUNCT && t[j+1].text == "=" return true;
        arg_start = false;
        if k.kind != .PUNCT continue;
        if k.text == "(" || k.text == "[" || k.text == "{" depth += 1;
        else if k.text == ")" || k.text == "]" || k.text == "}" depth -= 1;
        else if k.text == "," && depth == 0 arg_start = true;
    }
    return false;
}

// A `(` that may open a procedure's parameter list (as opposed to a call or a parenthesized expression).
is_param_list_start :: (t: [] Token, i: int) -> bool {
    if i == 0 return false;
    p := t[i-1];
    if p.kind == .PUNCT return p.text == "::" || p.text == ":=" || p.text == "=" || p.text == ":" || p.text == "," || p.text == "(";
    if p.kind == .DIRECTIVE return p.text == "#type";
    return false;
}

// Reads a procedure header from its parameter list's `(`: records its body for P2 and P5, and checks P3 and P4.
check_header :: (path: string, t: [] Token, open: int, marks: [] Brace_Mark, headers: [] Header, findings: *[..] Finding) {
    close := match_close(t, open);
    if close >= t.count return;
    j := close + 1;
    if j >= t.count return;

    h: Header;
    is_proc := false;
    if t[j].kind == .PUNCT && t[j].text == "->" {
        is_proc = true;
        // The return list: up to the body, a `;`, a directive, or the end of an enclosing list.
        start := j + 1;
        depth := 0;
        k := start;
        while k < t.count {
            s := t[k];
            if s.kind == .PUNCT {
                if s.text == "(" || s.text == "[" depth += 1;
                else if s.text == ")" || s.text == "]" { if depth == 0 break; depth -= 1; }
                else if depth == 0 && (s.text == "{" || s.text == ";" || s.text == "=>" || s.text == "}") break;
            } else if s.kind == .DIRECTIVE && depth == 0 && s.text != "#type" {
                break;
            }
            k += 1;
        }
        // `-> (a: int, b: int)`: the parenthesized list counts.
        list_start, list_end := start, k;
        if k - start >= 2 && t[start].text == "(" && match_close(t, start) == k - 1 {
            list_start, list_end = start + 1, k - 1;
        }
        h.nret = count_top_level_commas(t, list_start, list_end) + 1;
        depth = 0;
        for m: list_start..list_end-1 {
            s := t[m];
            if s.kind != .PUNCT continue;
            if s.text == "(" || s.text == "[" depth += 1;
            else if s.text == ")" || s.text == "]" depth -= 1;
            else if s.text == "=" && depth == 0 h.ret_defaults = true;
        }
        j = k;
    } else if !(t[j].kind == .DIRECTIVE || (t[j].kind == .PUNCT && t[j].text == "{")) {
        return;
    } else if t[j].kind == .PUNCT && t[j].text == "{" {
        // `(x) {` is a procedure only after `::`, `:=`, `=` or `:` (not a parenthesized `if` condition or call argument).
        p := t[open-1].text;
        if !(p == "::" || p == ":=" || p == "=") return;
        is_proc = true;
    } else {
        is_proc = true;
    }

    // Directives after the header, up to the body.
    c_call, foreign, align, expand := false;
    align_line := 0;
    depth := 0;
    while j < t.count {
        s := t[j];
        if s.kind == .DIRECTIVE && depth == 0 {
            if s.text == "#c_call" c_call = true;
            else if s.text == "#foreign" || s.text == "#elsewhere" foreign = true;
            else if s.text == "#expand" expand = true;
            else if s.text == "#align" { align = true; align_line = s.line; }
            else if s.text == "#modify" && j + 1 < t.count && t[j+1].text == "{" {
                marks[j+1] = .MODIFY;
                j = match_close(t, j + 1) + 1;
                continue;
            }
            j += 1;
            continue;
        }
        if s.kind == .PUNCT {
            if s.text == "(" || s.text == "[" { depth += 1; j += 1; continue; }
            if s.text == ")" || s.text == "]" { if depth == 0 break; depth -= 1; j += 1; continue; }
            if depth == 0 && s.text == "{" {
                h.expand = expand;
                marks[j] = .PROC;
                headers[j] = h;
                break;
            }
            if depth == 0 && (s.text == ";" || s.text == "," || s.text == "}" || s.text == "=>" || s.text == "=") break;
        }
        j += 1;
    }

    if !is_proc return;

    if align array_add(findings, .{path, align_line, 4, PATTERN_NAMES[4]});

    if c_call && !foreign {
        // A variadic parameter: `name: ..Type` at the top level of the parameter list.
        d := 0;
        for m: open+1..close-1 {
            s := t[m];
            if s.kind == .PUNCT {
                if s.text == "(" || s.text == "[" || s.text == "{" d += 1;
                else if s.text == ")" || s.text == "]" || s.text == "}" d -= 1;
                else if d == 0 && s.text == ":" && m + 1 < close && t[m+1].text == ".." {
                    array_add(findings, .{path, t[open].line, 3, PATTERN_NAMES[3]});
                    break;
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// Files

collect_files :: (root: string) -> [..] string {
    Walk :: struct { root: string; files: [..] string; }
    walk: Walk;
    walk.root = root;
    visit :: (info: *File_Visit_Info, walk: *Walk) {
        name := info.short_name;
        if info.is_directory {
            // Hidden folders (.git, .github, .build), Jacket's build output (target, ignored by git) and the jacket submodule
            // at the root aren't this repository's code.
            if begins_with(name, ".") || name == "target" || (name == "jacket" && info.full_name == tprint("%/jacket", walk.root)) info.descend_into_directory = false;
            return;
        }
        if ends_with(name, ".jai") array_add(*walk.files, copy_string(info.full_name));
    }
    visit_files(root, true, *walk, visit, visit_files = true, visit_directories = true);
    // A stable order, so the output doesn't depend on the file system.
    quick_sort_strings(walk.files);
    return walk.files;
}

quick_sort_strings :: (a: [] string) {
    // Insertion sort is enough for about a thousand names.
    for i: 1..a.count-1 {
        v := a[i];
        j := i - 1;
        while j >= 0 && compare_strings(a[j], v) > 0 { a[j+1] = a[j]; j -= 1; }
        a[j+1] = v;
    }
}

compare_strings :: (a: string, b: string) -> int {
    n := min(a.count, b.count);
    for 0..n-1 if a[it] != b[it] return cast(int) a[it] - cast(int) b[it];
    return a.count - b.count;
}

relative :: (root: string, full: string) -> string {
    r := root;
    if begins_with(full, r) {
        s := slice(full, r.count, full.count - r.count);
        while begins_with(s, "/") s = slice(s, 1, s.count - 1);
        return s;
    }
    return full;
}

Source :: struct {
    full: string;
    display: string;
    tokens: [..] Token;
    loads: [..] Load;
    os: int;
    loaded: bool;   // some file #loads it
}

read_source :: (full: string, display: string) -> Source, ok: bool {
    source: Source;
    source.full = full;
    source.display = display;
    src, read_ok := read_entire_file(full);
    if !read_ok { print("%: can't read the file\n", display); return source, false; }
    ok, message := tokenize(src, *source.tokens);
    if !ok { print("%: %\n", display, message); return source, false; }
    return source, true;
}

// Scans every file. A file brought in by `#load` is compiled only for the systems of its #load sites (an #if around
// the #load, or the loading file's own systems), so `#if OS == .MACOS #load "cocoa.jai";` makes cocoa.jai macOS code.
scan_sources :: (sources: [] Source, findings: *[..] Finding) {
    ignored: [..] Finding;
    for * s: sources scan(s.display, s.tokens, *ignored, OS_ALL, *s.loads);
    array_free(ignored);

    Site :: struct { loader: int; os: int; }
    sites := NewArray(sources.count, [..] Site);
    for s, index: sources {
        dir := path_strip_filename(s.full);
        for l: s.loads {
            target := normalize_path(tprint("%1%2", dir, l.path));
            for other, k: sources if other.full == target { array_add(*sites[k], .{index, l.os}); break; }
        }
    }
    for * s, k: sources {
        s.loaded = sites[k].count > 0;
        s.os = ifx s.loaded then 0 else OS_ALL;
    }
    // The masks only grow, so this ends.
    changed := true;
    while changed {
        changed = false;
        for * s, k: sources {
            if !s.loaded continue;
            os := 0;
            for site: sites[k] os |= site.os & sources[site.loader].os;
            if os != s.os { s.os = os; changed = true; }
        }
    }
    for s: sources scan(s.display, s.tokens, findings, s.os);
}

// "a/b/../c/./d.jai" -> "a/c/d.jai"
normalize_path :: (path: string) -> string {
    parts := split(path, "/");
    out: [..] string;
    for parts {
        if it == "." || (it == "" && it_index > 0) continue;
        if it == ".." && out.count > 0 && out[out.count - 1] != ".." && out[out.count - 1] != "" { out.count -= 1; continue; }
        array_add(*out, it);
    }
    return join(..out, "/");
}

source_line :: (path: string, line: int) -> string {
    src, ok := read_entire_file(path);
    if !ok return "";
    lines := split(src, "\n");
    if line < 1 || line > lines.count return "";
    return trim(lines[line - 1]);
}

// ---------------------------------------------------------------------------------------------------------------------
// Modes

Allowed :: struct {
    path: string;
    pattern: int;
    text: string;
    used: bool;
}

read_allowed :: () -> [..] Allowed, ok: bool {
    list: [..] Allowed;
    file := tprint("%allowed.txt", path_strip_filename(HERE));
    src, ok := read_entire_file(file);
    if !ok return list, true;
    good := true;
    for line, n: split(src, "\n") {
        l := trim_right(line, "\r");
        if l.count == 0 || begins_with(l, "#") continue;
        fields := split(l, "\t");
        if fields.count != 3 || !begins_with(fields[1], "P") {
            print("%:%: expected three fields separated by tabs: path, pattern (P1-P15), source line\n", file, n + 1);
            good = false;
            continue;
        }
        p := string_to_int(slice(fields[1], 1, fields[1].count - 1));
        array_add(*list, .{fields[0], p, trim(fields[2]), false});
    }
    return list, good;
}

run_check :: (root: string) -> int {
    files := collect_files(root);
    findings: [..] Finding;
    failed := false;
    sources: [..] Source;
    for files {
        source, ok := read_source(it, relative(root, it));
        if !ok { failed = true; continue; }
        array_add(*sources, source);
    }
    scan_sources(sources, *findings);
    allowed, allowed_ok := read_allowed();
    if !allowed_ok failed = true;

    reported := 0;
    kept := 0;
    for f: findings {
        full := tprint("%/%", root, f.path);
        text := source_line(full, f.line);
        is_allowed := false;
        for * a: allowed {
            if !a.used && a.path == f.path && a.pattern == f.pattern && a.text == text { a.used = true; is_allowed = true; break; }
        }
        if is_allowed { kept += 1; continue; }
        print("%:%: P%: %\n    %\n", f.path, f.line, f.pattern, f.message, text);
        reported += 1;
    }
    for allowed if !it.used {
        print("allowed.txt: no longer found, remove it: %\tP%\t%\n", it.path, it.pattern, it.text);
        failed = true;
    }
    print("official-forms: % .jai files, % findings, % of them listed in allowed.txt\n", files.count, findings.count, kept);
    if reported > 0 || failed {
        print("official-forms: FAILED. These forms compile on Jacket, and on the official compiler they don't or mean something else; see the top of .github/official-forms/check.jai.\n");
        return 1;
    }
    print("official-forms: OK\n");
    return 0;
}

// The files in fixtures/ mark each line that must be found with `// expect: P<n>` (several: `// expect: P1 P2`).
run_self_test :: () -> int {
    dir := tprint("%fixtures", path_strip_filename(HERE));
    files := collect_files(dir);
    if files.count == 0 { print("no fixtures in %\n", dir); return 1; }

    Expect :: struct { file: string; line: int; pattern: int; found: bool; }
    expected: [..] Expect;
    sources: [..] Source;
    for full: files {
        display := relative(dir, full);
        source, ok := read_source(full, display);
        if !ok return 1;
        array_add(*sources, source);
        src := read_entire_file(full);
        for line, n: split(src, "\n") {
            at := find_index_from_left(line, "// expect:");
            if at < 0 continue;
            rest := slice(line, at + 10, line.count - at - 10);
            for word: split(trim(rest), " ") {
                number, number_ok := 0, false;
                if word.count > 1 && word[0] == #char "P" number, number_ok = string_to_int(slice(word, 1, word.count - 1));
                if !number_ok || number < 1 || number > PATTERN_COUNT {
                    print("%:%: bad expectation \"%\" (P1 to P%)\n", display, n + 1, word, PATTERN_COUNT);
                    return 1;
                }
                array_add(*expected, .{display, n + 1, number, false});
            }
        }
    }

    findings: [..] Finding;
    scan_sources(sources, *findings);

    failures := 0;
    for f: findings {
        matched := false;
        for * e: expected if e.file == f.path && e.line == f.line && e.pattern == f.pattern { e.found = true; matched = true; }
        if !matched { print("unexpected: %:%: P%: %\n", f.path, f.line, f.pattern, f.message); failures += 1; }
    }
    for e: expected if !e.found { print("missed: %:%: P%\n", e.file, e.line, e.pattern); failures += 1; }

    per: [PATTERN_COUNT + 1] int;
    for expected per[it.pattern] += 1;
    print("self-test: % files, % expected findings (P1 % P2 % P3 % P4 % P5 % P6 % P7 % P8 % P9 % P10 % P11 % P12 % P13 % P14 % P15 %), % findings, % failures\n",
        files.count, expected.count, per[1], per[2], per[3], per[4], per[5], per[6], per[7], per[8], per[9], per[10], per[11], per[12], per[13], per[14], per[15], findings.count, failures);
    for p: 1..PATTERN_COUNT if per[p] == 0 { print("self-test: the fixtures have no case of P%\n", p); failures += 1; }
    if failures > 0 { print("self-test: FAILED\n"); return 1; }
    print("self-test: OK\n");
    return 0;
}

run_named_args :: (root: string) {
    files := collect_files(root);
    declared: Table_Of_Names;
    all_tokens: [..] [..] Token;
    names: [..] string;
    for files {
        src, ok := read_entire_file(it);
        if !ok continue;
        tokens: [..] Token;
        tok_ok := tokenize(src, *tokens);
        if !tok_ok continue;
        for k, i: tokens if k.kind == .IDENT && i + 1 < tokens.count && tokens[i+1].text == "::" add_name(*declared, k.text);
        array_add(*all_tokens, tokens);
        array_add(*names, relative(root, it));
    }
    for tokens, f: all_tokens {
        for k, i: tokens {
            if k.kind != .IDENT || i + 1 >= tokens.count || tokens[i+1].text != "(" continue;
            if i > 0 && (tokens[i-1].text == "::" || tokens[i-1].text == ".") continue;
            if has_name(*declared, k.text) continue;
            close := match_close(tokens, i + 1);
            if has_named_argument(tokens, i + 1, close) print("%:%: %(...) with a named argument\n", names[f], k.line, k.text);
        }
    }
}

Table_Of_Names :: Table(string, bool);
add_name :: (t: *Table_Of_Names, name: string) { table_set(t, name, true); }
has_name :: (t: *Table_Of_Names, name: string) -> bool { _, found := table_find(t, name); return found; }
