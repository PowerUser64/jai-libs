// The rules. Each is one difference between the compilers that a probe on the official compiler has shown. "Entry" is an entry of
// docs/OFFICIAL_JAI_COMPATIBILITY.md, "item" a line of its "A list of claimed differences, checked", and names such as
// diff_return_forward_* are probes in tests/official, whose results are in its README. Both are on ci/probes-6 until they reach trunk.

Rule :: enum u8 {
    // `#assert(condition, "message")` -> `#assert condition "message"`. Item 1.1: the official compiler says "Comma-separated
    // expressions in an impermissible place." The result is diff_assert_parens_official_form.
    // By tokens: an #assert outside a procedure isn't in the compiler's messages, and one inside is the same node in both forms.
    ASSERT_MESSAGE;

    // `return f();` that forwards several values -> `a, b := f(); return a, b;`. Item 2.1: "Not enough return values: Wanted 2, got
    // 1." The result is diff_return_forward_official_form.
    // By the compiler where it checked the code: it knows what the call returns. Elsewhere (a branch of #if for a system it wasn't asked
    // about, or no facts at all) a procedure that returns several values, none with a default, settles it: a single call there can
    // only be forwarding. With defaults the call may return just one, which is fine on both, so it's reported instead.
    RETURN_FORWARD;

    // A variadic parameter on a `#c_call` procedure with a body: reported. Item 4.1: "#c_call procedures cannot take varargs unless they are
    // #foreign or #elsewhere (for now)." diff_c_call_any_official_form drops `#c_call`, which changes the calling
    // convention, so no edit is right in general. `#foreign` ones work on both (diff_c_call_any_foreign_form).
    C_CALL_VARARGS;

    // `#align 8` on a field or variable of a written-out procedure type -> removed. Item 5.1: "Invalid directive in procedure header." The
    // result is diff_align_proc_field_official_form: a pointer is 8-byte aligned by itself on the 64-bit systems this
    // repository targets, so nothing moves. Another alignment, or `#no_padding` around it, is reported: there the layout would change.
    // By tokens: the official compiler rejects how it's written, not what it means (an alias of a procedure type is another matter).
    PROCEDURE_ALIGN;

    // `#scope_file`, `#scope_module` or `#scope_export` in an `#expand` body -> removed. Items 5.2 and 13.2: "Scope directives
    // can only be used at toplevel." The results are diff_scope_file_expand_official_form and diff_scope_file_for_expansion_official_form.
    // Jacket ignores the directive there (its body lowering has an empty case for it), so nothing changes.
    // By tokens: the place is the whole rule, and the directive is gone from the tree of a macro in an #if that isn't taken.
    SCOPE_IN_MACRO;

    // `#module_parameters` inside `#if` or another block: reported. Item 9.1: it "can only be used in the toplevel scope of a module".
    // diff_module_params_if_official_form has it at the top level, where it no longer depends on the condition. Whether that's
    // right is for a person to say.
    MODULE_PARAMETERS_PLACE;

    // `NewArray(n, T, initialized = x)` -> `NewArray(n, T, x)`, and `New(T, initialized = x)` -> `New(T, x)`. Item 13.3 and entry 26:
    // "Argument name 'initialized' (number 3) is not found in the procedure being called." The results are diff_new_array_official_form and
    // new_positional_false. In Jacket's `NewArray`, `initialized` is a deprecated last parameter that means the same as the third.
    // By the compiler: only it knows whether the procedure called is the standard library's. Code it didn't check is reported.
    NEW_INITIALIZED;

    // `#system_library "m"` -> `"libm"`, for the names the official compiler was seen to load (see LIBRARY_NAMES), where the code can be
    // compiled for Linux or macOS. Entry 18: "m: cannot open shared object file". The results are link_* and libname_*.
    // Other names without `lib` are reported on Linux, and on macOS if they can't be a framework's.
    // By tokens, with the conditions of the `#if`s around it, because the compiler only shows the branch it takes. Facts add which
    // systems load the file at all.
    LIBRARY_NAME;

    // Modules, names, notes and operators that only Jacket has: reported. Entries 16, 20, 23, 24, 26, 27, 28 and 29.
    JACKET_ONLY;

    // A call of a standard-library procedure that only Jacket has -> a call of our own that does the same (Options.replacements).
    // By the compiler, which says whose procedure it is. Code it didn't check is reported.
    REPLACEMENT;
}

// Bare names whose `lib` form the official compiler loaded on Linux (probes link_*_libm, libname_*, and foreign_libc_run for libc).
// Jacket takes either on Linux and macOS. "iconv" and "objc" aren't here: nobody has run the official compiler on macOS, and
// `libiconv` failed on Linux, where glibc has none.
LIBRARY_NAMES :: string.["m", "pthread", "dl", "rt", "c", "c++"];

// Names only Jacket has, with what there is instead. Declared in the same file, a name is the program's own.
Missing_Name :: struct { name: string; instead: string; probed: bool; }
MISSING_NAMES :: Missing_Name.[
    .{"delete_directory_tree", "entry 26, probe name_delete_directory_tree: delete the files, then the empty folders", true},
    .{"BUILD_OS", "entry 24: OS is the host's inside #run", false},
    .{"BUILD_CPU", "entry 24: CPU is the host's inside #run", false},
    .{"LANGUAGE_VERSION_MAJOR", "entry 24", false},
    .{"LANGUAGE_VERSION_MINOR", "entry 24", false},
    .{"black_box", "entry 24: store the result in a global", false},
    .{"s128", "entry 24", false},
    .{"float128", "entry 24", false},
    .{"atomic_load_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_store_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_exchange_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_fetch_add_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_fetch_sub_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_fetch_and_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_fetch_or_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_fetch_xor_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"atomic_compare_exchange_order", "entry 24: the Atomics module, which has no orders to choose", false},
    .{"compiler_set_memory_breakpoint", "entry 29", false},
    .{"get_runtime_info", "entry 29", false},
    .{"developer_debug", "entry 29", false},
    .{"jaic_build_settings", "entry 29", false},
    .{"jaic_build_settings_applied", "entry 29", false},
];

// Notes that Jacket's compiler reads (its audit finds no other code that uses them). On another compiler they're plain notes, without the effect.
MISSING_NOTES :: string.["@Module_Asm", "@Interpolates", "@Section", "@Cold", "@Interrupt"];

// Which systems a piece of code can be compiled for.
OS_WINDOWS :: 1;
OS_LINUX   :: 2;
OS_MACOS   :: 4;
OS_OTHER   :: 8;   // Android, iOS, WASM and anything else
OS_ALL     :: 15;

#scope_module

Translator :: struct {
    syntax: *Syntax;
    result: *Translation;
    facts: *File_Facts;    // null when there are none for this file
    all_facts: *Facts;
    systems: int;
    replacements: [] Replacement;

    stack: [..] Frame;
    procedures: [] *Procedure;   // by the index of the `{` of the body
    braces: [] Brace;            // what each `{` opens, where that was found out before reaching it
    guarded := -1;               // the first token of the last statement under an #if without braces
}

Brace :: enum u8 { UNKNOWN; PROCEDURE; STATIC_IF; STRUCT; PACKED_STRUCT; CODE; }

Frame :: struct {
    kind: enum u8 { FILE; BLOCK; LITERAL; PROCEDURE; STATIC_IF; STRUCT; CODE; };
    open: int;               // the token that opened it
    procedure: *Procedure;   // PROCEDURE: null for a #modify or a plain #run block
    in_macro: bool;
    packed: bool;            // STRUCT
    os: int;
    surely: int;             // STATIC_IF: the systems for which some condition of the chain so far is surely true
    statement_os: int;       // the systems of a running #if statement without braces, at this level
    statement_surely: int;
    in_statement_if: bool;
}

Procedure :: struct {
    parameters: int;           // the `(`
    returns_from: int;         // the return list, without any parentheses around all of it
    returns_to: int;
    return_count: int;
    return_names: [..] string; // "" for one without
    has_defaults: bool;
    is_macro: bool;
}

apply_rules :: (t: *Translator) {
    s := t.syntax;
    t.procedures = NewArray(s.tokens.count, *Procedure);
    t.braces = NewArray(s.tokens.count, Brace);
    array_add(*t.stack, .{kind = .FILE, open = -1, os = t.systems});
    defer {
        for t.procedures if it { array_free(it.return_names); free(it); }
        array_free(t.procedures);
        array_free(t.braces);
        array_free(t.stack);
    }

    chain_depth := -1;   // the level at which an #if chain just ended, which an `else` may continue
    chain_surely := 0;
    starts := true;      // does this token start a statement?

    i := 0;
    while i < s.tokens.count {
        token := *s.tokens[i];
        started := starts;
        starts = false;
        depth := t.stack.count - 1;

        if token.kind == {
            case .NOTE;
                check_missing_note(t, i);
                starts = started;
                i += 1;
                continue;
            case .STRING; #through;
            case .NUMBER;
                i += 1;
                continue;
        }

        if started && !is(s, i, "else") && chain_depth == depth chain_depth = -1;

        // #if, and `else` after one.
        continues := started && is(s, i, "else") && chain_depth == depth;
        if started && (is(s, i, "#if") || continues) {
            excluded := ifx continues then chain_surely else 0;
            if continues { chain_depth = -1; i += 1; }
            maybe, surely := OS_ALL, OS_ALL;
            body := i;
            if is(s, i, "#if") {
                body = condition_end(s, i + 1);
                maybe, surely = systems_of(s, i + 1, body);
                check_static_switch(t, i, body);
            }
            os := current_os(t) & maybe & ~excluded;
            surely |= excluded;
            if is(s, body, "{") {
                t.braces[body] = .STATIC_IF;
                push(t, body, os, surely);
                starts = true;
                i = body + 1;
                continue;
            }
            // Without braces, the next statement is what's under the condition.
            frame := *t.stack[depth];
            frame.in_statement_if = true;
            frame.statement_os = os;
            frame.statement_surely = surely;
            t.guarded = body;
            starts = true;
            i = body;
            continue;
        }

        if token.kind == .PUNCTUATION {
            if token.text == {
                case "{"; #through;
                case ".{";
                    push(t, i, current_os(t), 0);
                    starts = token.text == "{";
                case "}";
                    closed := pop(*t.stack);
                    was_literal := closed.kind == .LITERAL;
                    if closed.kind == .STATIC_IF { chain_depth = t.stack.count - 1; chain_surely = closed.surely; }
                    if !was_literal {
                        // The end of a block also ends a statement under an #if without braces, as `#if X f :: () { }`.
                        frame := *t.stack[t.stack.count - 1];
                        if frame.in_statement_if && closed.kind != .STATIC_IF { end_statement_if(frame); chain_depth = t.stack.count - 1; chain_surely = frame.statement_surely; }
                        starts = true;
                    }
                case ";";
                    frame := *t.stack[depth];
                    if frame.in_statement_if { end_statement_if(frame); chain_depth = depth; chain_surely = frame.statement_surely; }
                    starts = true;
                case "(";
                    if may_be_parameters(s, i) read_procedure(t, i);
                case "<<<="; #through;
                case ">>>=";
                    problem(t, .PROBABLY_MISSING, .JACKET_ONLY, i, tprint("the operator % is Jacket's (entry 24)", token.text));
            }
            i += 1;
            continue;
        }

        if token.kind == .DIRECTIVE {
            if token.text == {
                case "#assert";            rule_assert(t, i);
                case "#scope_file";        #through;
                case "#scope_module";      #through;
                case "#scope_export";      rule_scope(t, i); starts = true;   // it has no `;`
                case "#module_parameters"; rule_module_parameters(t, i);
                case "#system_library";    #through;
                case "#library";           rule_library_name(t, i);
                case "#import";            check_import(t, i);
                case "#load";              check_load(t, i);
                case "#jaic_type";         problem(t, .PROBABLY_MISSING, .JACKET_ONLY, i, "#jaic_type is Jacket's own (entry 24)");
                case "#code";
                    j := i + 1;
                    while is(s, j, ",") j += 2;
                    if is(s, j, "{") t.braces[j] = .CODE;
                case "#run";
                    j := i + 1;
                    while is(s, j, ",") j += 2;
                    // `#run { }` and `#run -> T { }` are procedures of their own.
                    if is(s, j, "{") t.braces[j] = .PROCEDURE;
                    if is(s, j, "->") read_returns(t, j, j);
            }
            i += 1;
            continue;
        }

        if token.text == {
            case "return";   #through;
            case "`return";  rule_return(t, i);
            case "NewArray"; rule_new(t, i, 2);
            case "New";      rule_new(t, i, 1);
            case "struct";   #through;
            case "union";    mark_struct(t, i);
            case;            if !rule_replacement(t, i) check_missing_name(t, i);
        }
        i += 1;
    }
}

end_statement_if :: (frame: *Frame) { frame.in_statement_if = false; }

current_os :: (t: *Translator) -> int {
    frame := *t.stack[t.stack.count - 1];
    return ifx frame.in_statement_if then frame.os & frame.statement_os else frame.os;
}

push :: (t: *Translator, open: int, os: int, surely: int) {
    parent := *t.stack[t.stack.count - 1];
    frame := Frame.{kind = .BLOCK, open = open, os = os, in_macro = parent.in_macro, surely = surely};
    if is(t.syntax, open, ".{") frame.kind = .LITERAL;
    else if t.braces[open] == {
        case .STATIC_IF; frame.kind = .STATIC_IF;
        case .CODE;      frame.kind = .CODE;
        case .STRUCT;    frame.kind = .STRUCT;
        case .PACKED_STRUCT; frame.kind = .STRUCT; frame.packed = true;
        case .PROCEDURE;
            frame.kind = .PROCEDURE;
            frame.procedure = t.procedures[open];
            if frame.procedure && frame.procedure.is_macro frame.in_macro = true;
    }
    array_add(*t.stack, frame);
}

edit :: (t: *Translator, rule: Rule, start: int, end: int, text: string) {
    array_add(*t.result.edits, .{start, end, text, rule});
}

changed :: (t: *Translator, rule: Rule, i: int, message: string) {
    array_add(*t.result.changes, .{rule, t.syntax.tokens[i].line, copy_string(message)});
}

problem :: (t: *Translator, kind: Problem_Kind, rule: Rule, i: int, message: string) {
    array_add(*t.result.problems, .{kind, rule, t.syntax.tokens[i].line, copy_string(message)});
}

// ---------------------------------------------------------------------------------------------------------------------
// ASSERT_MESSAGE

rule_assert :: (t: *Translator, at: int) {
    s := t.syntax;
    if !is(s, at + 1, "(") return;
    close := s.match[at + 1];
    comma := find_outside_brackets(s, at + 2, close, ",");
    if comma == close return;   // no message, or one after the parentheses: both compilers take it

    // Only a literal: without the comma, anything else could read on from the condition, as `x (y)` does.
    if comma + 2 != close || kind_of(s, comma + 1) != .STRING || comma == at + 2 {
        problem(t, .REJECTED, .ASSERT_MESSAGE, at, "#assert with parentheses around a message that isn't one string literal: write  #assert condition \"message\";");
        return;
    }
    open := s.tokens[at + 1];
    separated := open.start > s.tokens[at].end || s.text[open.end] <= 32;
    edit(t, .ASSERT_MESSAGE, open.start, open.end, ifx separated then "" else " ");
    // Keep what separated the two. `#assert(x,"m")` has nothing there but the comma.
    gap := s.tokens[comma + 1].start - s.tokens[comma].end;
    edit(t, .ASSERT_MESSAGE, s.tokens[comma].start, s.tokens[comma].end, ifx gap == 0 then " " else "");
    edit(t, .ASSERT_MESSAGE, s.tokens[close].start, s.tokens[close].end, "");
    changed(t, .ASSERT_MESSAGE, at, "#assert(condition, \"message\") -> #assert condition \"message\"");
}

// ---------------------------------------------------------------------------------------------------------------------
// RETURN_FORWARD

rule_return :: (t: *Translator, at: int) {
    s := t.syntax;
    backticked := s.tokens[at].text[0] == #char "`";
    end := statement_end(s, at + 1);
    if end == at + 1 || !is(s, end, ";") return;
    if count_commas(s, at + 1, end) > 0 return;

    frame := nearest_procedure(t);
    p := frame.procedure;
    call := is_plain_call(s, at + 1, end);

    // How many values the expression gives. 0: not known.
    values := 0;
    if t.facts values = returned_values(t.facts, s.tokens[at]);
    if values == 1 return;

    if backticked {
        // It returns from whatever procedure the macro is used in, which may want one value or several.
        if values > 1 || call problem(t, ifx values then Problem_Kind.REJECTED else .UNDECIDED, .RETURN_FORWARD, at, "`return of a call that gives, or may give, several values: destructure it in the macro");
        return;
    }
    if !p || p.return_count < 2 return;
    if !call && values < 2 {
        // `return x;` is one value, and the others have defaults. Without defaults it has to give them all.
        if !p.has_defaults problem(t, .REJECTED, .RETURN_FORWARD, at, "forwards several values from something that isn't a plain call: destructure it, then return them");
        return;
    }
    if !values {
        if p.has_defaults {
            problem(t, .UNDECIDED, .RETURN_FORWARD, at, "may forward several values: the procedure's defaults allow either, and the compiler didn't say what the call returns");
            return;
        }
        values = p.return_count;
    }
    if in_code(t) && values != p.return_count {
        problem(t, .UNDECIDED, .RETURN_FORWARD, at, "in #code, and the procedure around it doesn't return as many values as the call");
        return;
    }
    count := min(values, p.return_count);

    names: [..] string;
    names.allocator = temp;
    outermost := frame;
    for t.stack if it.kind == .PROCEDURE && it.procedure { outermost = *it; break; }
    for 0..count-1 {
        name := p.return_names[it];
        if !name name = name_for(s, p, it);
        array_add(*names, fresh_name(s, name, outermost.procedure.parameters, s.match[outermost.open], p, names));
    }
    list := join(..names, ", ",, temp);

    ret := s.tokens[at];
    semicolon := s.tokens[end];
    indent, first_on_line := line_indent(s.text, ret.start);
    if needs_braces(t, at) {
        // The braces of an #if aren't a block: what they hold belongs to the scope around it. So after one, two pairs.
        twice := t.guarded == at;
        edit(t, .RETURN_FORWARD, ret.start, ret.end, sprint("%1{ %2 :=", ifx twice then "{ " else "", list));
        edit(t, .RETURN_FORWARD, semicolon.end, semicolon.end, sprint(" return %1; }%2", list, ifx twice then " }" else ""));
    } else {
        edit(t, .RETURN_FORWARD, ret.start, ret.end, sprint("% :=", list));
        separator := " ";
        if first_on_line separator = tprint("%1%2", ifx uses_crlf(s.text, ret.start) then "\r\n" else "\n", indent);
        edit(t, .RETURN_FORWARD, semicolon.end, semicolon.end, sprint("%return %;", separator, list));
    }
    changed(t, .RETURN_FORWARD, at, tprint("return of a call that gives % values -> destructured first", values));
}

// For a value the procedure doesn't name: `result` for the first, and for another what its type says it is.
name_for :: (s: *Syntax, p: *Procedure, index: int) -> string {
    if index == 0 return "result";
    at := p.returns_from;
    for 1..index at = find_outside_brackets(s, at, p.returns_to, ",") + 1;
    end := find_outside_brackets(s, at, p.returns_to, ",");
    type := s.tokens[end - 1].text;
    if type == "bool" return "ok";
    if ends_with(type, "Error") return "error";
    return tprint("result_%", index + 1);
}

nearest_procedure :: (t: *Translator) -> *Frame {
    for < t.stack if it.kind == .PROCEDURE || it.kind == .FILE return *t.stack[it_index];
    return *t.stack[0];
}

in_code :: (t: *Translator) -> bool {
    for < t.stack {
        if it.kind == .CODE return true;
        if it.kind == .PROCEDURE return false;
    }
    return false;
}

// Declaring the names needs a block of its own unless the `return` stands directly in one. A block under #if doesn't count: its names
// go in the scope around it, where the next translated `return` may declare the same ones.
needs_braces :: (t: *Translator, at: int) -> bool {
    s := t.syntax;
    frame := *t.stack[t.stack.count - 1];
    if frame.kind == .STATIC_IF || frame.in_statement_if return true;
    if is(s, at - 1, "{") || is(s, at - 1, ";") return false;
    if is(s, at - 1, "}") return is(s, s.match[at - 1], ".{");   // `if x == .{1} return f();`
    return true;
}

// `name`, or one made from it, that nothing in the procedure mentions: the call may use a variable of that name.
fresh_name :: (s: *Syntax, name: string, from: int, to: int, p: *Procedure, taken: [] string) -> string {
    candidate := name;
    attempt := 0;
    while true {
        used := false;
        for taken if it == candidate { used = true; break; }
        for i: from..to {
            if used break;
            if i >= p.returns_from && i < p.returns_to continue;   // where the procedure names what it returns
            token := *s.tokens[i];
            if token.kind != .WORD || is(s, i - 1, ".") continue;
            text := token.text;
            if text[0] == #char "`" text = slice(text, 1, text.count - 1);
            if text == candidate used = true;
        }
        if !used return candidate;
        attempt += 1;
        candidate = ifx attempt == 1 then tprint("the_%", name) else tprint("the_%_%", name, attempt);
    }
    return candidate;
}

// `a.b(c)`, `f(x)[1].g()`: names, members, indexes and calls only, ending in a call.
is_plain_call :: (s: *Syntax, from: int, to: int) -> bool {
    i := from;
    if is(s, i, "inline") || is(s, i, "no_inline") i += 1;
    if is(s, i, "(") {
        if s.match[i] == to - 1 return is_plain_call(s, i + 1, to - 1);
        i = s.match[i] + 1;
    } else if kind_of(s, i) == .WORD {
        word := s.tokens[i].text;
        if word == "ifx" || word == "cast" || word == "xx" || word == "if" || word == "case" return false;
        i += 1;
    } else return false;
    ended_in_call := false;
    while i < to {
        ended_in_call = false;
        if is(s, i, "(") { ended_in_call = true; i = s.match[i] + 1; }
        else if is(s, i, "[") i = s.match[i] + 1;
        else if is(s, i, ".{") || is(s, i, ".[") i = s.match[i] + 1;
        else if is(s, i, ".*") i += 1;
        else if is(s, i, ".") && kind_of(s, i + 1) == .WORD i += 2;
        else return false;
    }
    return ended_in_call;
}

statement_end :: (s: *Syntax, from: int) -> int { return find_outside_brackets(s, from, s.tokens.count, ";"); }

uses_crlf :: (text: string, at: int) -> bool {
    i := at;
    while i < text.count && text[i] != #char "\n" i += 1;
    return i > 0 && i < text.count && text[i - 1] == #char "\r";
}

// ---------------------------------------------------------------------------------------------------------------------
// Procedure headers, with PROCEDURE_ALIGN and C_CALL_VARARGS

// A `(` that may open a parameter list, as opposed to a call or an expression in parentheses.
may_be_parameters :: (s: *Syntax, i: int) -> bool {
    return is(s, i - 1, "::") || is(s, i - 1, ":=") || is(s, i - 1, "=") || is(s, i - 1, ":") || is(s, i - 1, ",") || is(s, i - 1, "(") || is(s, i - 1, "#type")
        || is(s, i - 1, "return") || is(s, i - 1, "inline") || is(s, i - 1, "no_inline");
}

read_procedure :: (t: *Translator, open: int) {
    s := t.syntax;
    after := s.match[open] + 1;
    if is(s, after, "->") { read_returns(t, open, after); return; }
    if is(s, after, "{") {
        // `(x) {` is a procedure only where a value is declared: elsewhere it's a condition, as in `if a == (b) {`.
        if is(s, open - 1, "::") || is(s, open - 1, ":=") || is(s, open - 1, "=") || is(s, open - 1, ":") {
            p := New(Procedure);
            p.parameters = open;
            t.procedures[after] = p;
            t.braces[after] = .PROCEDURE;
        }
        return;
    }
    if kind_of(s, after) == .DIRECTIVE {
        p := New(Procedure);
        p.parameters = open;
        read_directives(t, p, after);
    }
}

// From the `->` at `arrow`.
read_returns :: (t: *Translator, open: int, arrow: int) {
    s := t.syntax;
    p := New(Procedure);
    p.parameters = open;
    from := arrow + 1;
    i := from;
    while i < s.tokens.count {
        if is(s, i, "{") || is(s, i, ";") || is(s, i, "=>") || closes_here(s, i) break;
        if kind_of(s, i) == .DIRECTIVE {
            // One after a complete type belongs to the procedure, as `#expand` does, except in `-> a: int #must, b: int`.
            begins := is(s, i - 1, "->") || is(s, i - 1, ",") || is(s, i - 1, ":") || is(s, i - 1, "=") || is(s, i - 1, ":=") || is(s, i - 1, "*") || closes_here(s, i - 1) && is(s, i, "#type");
            if !begins && !(is(s, i, "#must") && is(s, i + 1, ",")) break;
        }
        i = ifx opens_here(s, i) then s.match[i] + 1 else i + 1;
    }
    p.returns_from = from;
    p.returns_to = i;
    if is(s, from, "(") && s.match[from] == i - 1 { p.returns_from = from + 1; p.returns_to = i - 1; }
    at := p.returns_from;
    while at < p.returns_to {
        next := find_outside_brackets(s, at, p.returns_to, ",");
        name := "";
        if kind_of(s, at) == .WORD && (is(s, at + 1, ":") || is(s, at + 1, ":=")) {
            name = s.tokens[at].text;
            if is(s, at + 1, ":=") || find_outside_brackets(s, at, next, "=") < next p.has_defaults = true;
        }
        array_add(*p.return_names, name);
        at = next + 1;
    }
    p.return_count = p.return_names.count;
    if p.return_count == 1 && is(s, p.returns_from, "void") && p.returns_to == p.returns_from + 1 p.return_count = 0;
    read_directives(t, p, i);
}

// What follows the signature, up to the body or the end of the declaration. Keeps `p` if there's a body.
read_directives :: (t: *Translator, p: *Procedure, from: int) {
    s := t.syntax;
    c_call, foreign := false;
    align := -1;
    i := from;
    kept := false;
    while i < s.tokens.count {
        if kind_of(s, i) == .DIRECTIVE {
            if s.tokens[i].text == {
                case "#c_call"; c_call = true;
                case "#foreign"; #through;
                case "#elsewhere"; foreign = true;
                case "#expand"; p.is_macro = true;
                case "#align"; align = i;
                case "#modify";
                    // Its body is a procedure of its own, returning bool and perhaps a message.
                    if is(s, i + 1, "{") { t.braces[i + 1] = .PROCEDURE; i = s.match[i + 1] + 1; continue; }
            }
            i += 1;
            continue;
        }
        if is(s, i, "{") {
            t.braces[i] = .PROCEDURE;
            t.procedures[i] = p;
            kept = true;
            break;
        }
        if is(s, i, ";") || is(s, i, ",") || is(s, i, "=") || is(s, i, "=>") || closes_here(s, i) break;
        if opens_here(s, i) i = s.match[i];
        i += 1;
    }

    if align >= 0 rule_align(t, align);

    if c_call && !foreign {
        for p.parameters+1..s.match[p.parameters]-1 if is(s, it, ":") && is(s, it + 1, "..") && s.match[p.parameters] == enclosing_close(s, it) {
            problem(t, .REJECTED, .C_CALL_VARARGS, p.parameters, "a variadic parameter on a #c_call procedure that isn't #foreign or #elsewhere: pass an array view, or a pointer and a count");
            break;
        }
    }
    if !kept { array_free(p.return_names); free(p); }
}

opens_here :: (s: *Syntax, i: int) -> bool { return s.match[i] > i; }
closes_here :: (s: *Syntax, i: int) -> bool { return s.match[i] >= 0 && s.match[i] < i; }

// The closing bracket of the innermost brackets around token `i`.
enclosing_close :: (s: *Syntax, i: int) -> int {
    j := i;
    while j < s.tokens.count {
        if closes_here(s, j) return j;
        j = ifx opens_here(s, j) then s.match[j] + 1 else j + 1;
    }
    return j;
}

rule_align :: (t: *Translator, at: int) {
    s := t.syntax;
    number := at + 1;
    simple := kind_of(s, number) == .NUMBER && s.tokens[number].text == "8" && (is(s, number + 1, ";") || is(s, number + 1, "=") || is(s, number + 1, ",") || kind_of(s, number + 1) == .NOTE);
    packed := false;
    for < t.stack {
        if it.kind == .PROCEDURE break;
        if it.kind == .STRUCT { packed = it.packed; break; }
    }
    if !simple || packed {
        problem(t, .REJECTED, .PROCEDURE_ALIGN, at, "#align on a procedure type, where removing it would change the layout: pad explicitly, or name the procedure type and align that");
        return;
    }
    // With the blanks before it, unless a comment stands there.
    start := s.tokens[at].start;
    while start > s.tokens[at - 1].end && (s.text[start - 1] == #char " " || s.text[start - 1] == #char "\t") start -= 1;
    edit(t, .PROCEDURE_ALIGN, start, s.tokens[number].end, ifx start == s.tokens[at - 1].end || is(s, number + 1, ";") then "" else " ");
    changed(t, .PROCEDURE_ALIGN, at, "#align 8 on a procedure type -> removed: a pointer is 8-byte aligned by itself");
}

// `struct (T: Type) #no_padding {`
mark_struct :: (t: *Translator, at: int) {
    s := t.syntax;
    packed := false;
    i := at + 1;
    while i < s.tokens.count {
        if is(s, i, "(") { i = s.match[i] + 1; continue; }
        if is(s, i, "#no_padding") packed = true;
        if is(s, i, "#modify") && is(s, i + 1, "{") { t.braces[i + 1] = .PROCEDURE; i = s.match[i + 1] + 1; continue; }
        if is(s, i, "{") { t.braces[i] = ifx packed then Brace.PACKED_STRUCT else .STRUCT; return; }
        if is(s, i, ";") || closes_here(s, i) return;
        i += 1;
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// SCOPE_IN_MACRO and MODULE_PARAMETERS_PLACE

rule_scope :: (t: *Translator, at: int) {
    s := t.syntax;
    in_procedure := nearest_procedure(t).kind == .PROCEDURE;
    if !in_procedure return;
    if !t.stack[t.stack.count - 1].in_macro {
        // The official compiler's message says "only at toplevel", but only macros were probed.
        problem(t, .UNPROBED, .SCOPE_IN_MACRO, at, "a scope directive inside a procedure: the official compiler rejects it in a macro, and probably here");
        return;
    }
    start, end := s.tokens[at].start, s.tokens[at].end;
    if is(s, at + 1, ";") end = s.tokens[at + 1].end;
    // The whole line, if it has nothing else.
    indent, first_on_line := line_indent(s.text, start);
    after := end;
    while after < s.text.count && (s.text[after] == #char " " || s.text[after] == #char "\t" || s.text[after] == #char "\r") after += 1;
    if first_on_line && after < s.text.count && s.text[after] == #char "\n" {
        start -= indent.count;
        end = after + 1;
    } else if after < s.text.count && s.text[after] != #char "\n" && s.text[after - 1] != #char "\r" end = after;
    edit(t, .SCOPE_IN_MACRO, start, end, "");
    changed(t, .SCOPE_IN_MACRO, at, tprint("% in an #expand body -> removed: it has no effect there", s.tokens[at].text));
}

rule_module_parameters :: (t: *Translator, at: int) {
    if t.stack.count == 1 && !t.stack[0].in_statement_if return;
    problem(t, .REJECTED, .MODULE_PARAMETERS_PLACE, at, "#module_parameters inside #if or a block: put it at the module's top level");
}

// ---------------------------------------------------------------------------------------------------------------------
// NEW_INITIALIZED

// `position` is where `initialized` goes when it isn't named.
rule_new :: (t: *Translator, at: int, position: int) {
    s := t.syntax;
    if !is(s, at + 1, "(") return;
    name := s.tokens[at].text;
    close := s.match[at + 1];
    end := find_outside_brackets(s, at + 2, close, ",,");   // `,, temp` sets the context, it isn't an argument

    named, named_index, arguments := -1;
    arguments = 0;
    several := false;
    i := at + 2;
    while i < end {
        if kind_of(s, i) == .WORD && is(s, i + 1, "=") {
            if named >= 0 several = true;
            else { named = i; named_index = arguments; }
        }
        arguments += 1;
        i = find_outside_brackets(s, i, end, ",") + 1;
    }
    if named < 0 return;

    whose := whose_procedure(t, at);

    argument := s.tokens[named].text;
    if argument != "initialized" && whose == .PROGRAM return;
    if argument != "initialized" || named_index != position || arguments != position + 1 || several {
        problem(t, .UNPROBED, .NEW_INITIALIZED, at, tprint("% with the named argument \"%\": no probe has tried this call. By position, NewArray(count, T, false) and New(T, false) work on both", name, argument));
        return;
    }
    if whose != .STANDARD {
        problem(t, .UNDECIDED, .NEW_INITIALIZED, at, tprint("%(..., initialized = ...): the standard library's has no such parameter on the official compiler, but the compiler didn't say whose this is, or the program has a procedure of this name too", name));
        return;
    }
    after := s.tokens[named + 1].end;
    while s.text[after] <= 32 after += 1;
    edit(t, .NEW_INITIALIZED, s.tokens[named].start, after, "");
    changed(t, .NEW_INITIALIZED, at, tprint("%(..., initialized = x) -> %(..., x)", name, name));
}

// ---------------------------------------------------------------------------------------------------------------------
// LIBRARY_NAME

rule_library_name :: (t: *Translator, at: int) {
    s := t.syntax;
    system := is(s, at, "#system_library");
    i := at + 1;
    while is(s, i, ",") { if is(s, i + 1, "system") system = true; i += 2; }
    if !system || kind_of(s, i) != .STRING return;
    quoted := s.tokens[i].text;
    if quoted[0] != #char "\"" return;
    name := slice(quoted, 1, quoted.count - 2);
    base := path_filename(name);
    if !base || begins_with(base, "lib") return;
    os := current_os(t);
    if !(os & (OS_LINUX | OS_MACOS)) return;

    for LIBRARY_NAMES if it == name {
        edit(t, .LIBRARY_NAME, s.tokens[i].start + 1, s.tokens[i].start + 1, "lib");
        changed(t, .LIBRARY_NAME, at, tprint("the system library \"%\" -> \"lib%\"", name, name));
        return;
    }
    framework := base[0] >= #char "A" && base[0] <= #char "Z";
    if os & OS_LINUX || !framework {
        problem(t, .UNPROBED, .LIBRARY_NAME, at, tprint("the system library \"%\" without its \"lib\", in code for %: probably \"lib%\", but no probe has tried it", name, system_names(os), name));
    }
}

system_names :: (os: int) -> string {
    names: [..] string;
    names.allocator = temp;
    if os & OS_LINUX array_add(*names, "Linux");
    if os & OS_MACOS array_add(*names, "macOS");
    if os & OS_WINDOWS array_add(*names, "Windows");
    return join(..names, " and ",, temp);
}

// ---------------------------------------------------------------------------------------------------------------------
// JACKET_ONLY

check_import :: (t: *Translator, at: int) {
    s := t.syntax;
    if kind_of(s, at + 1) != .STRING return;   // #import,dir and #import,file name the program's own
    module := slice(s.tokens[at + 1].text, 1, s.tokens[at + 1].text.count - 2);
    if begins_with(module, "Extensions/") problem(t, .MISSING, .JACKET_ONLY, at, tprint("the module \"%\" is Jacket's (entry 28)", module));
    else if module == "Jai_Lexer" problem(t, .MISSING, .JACKET_ONLY, at, "Jai_Lexer's eat_token behaves differently on the official compiler (entry 27, probe jai_lexer_fields)");
}

check_load :: (t: *Translator, at: int) {
    s := t.syntax;
    if is(s, at + 1, ",") problem(t, .PROBABLY_MISSING, .JACKET_ONLY, at, tprint("#load,% is Jacket's (entry 16)", s.tokens[at + 2].text));
}

check_static_switch :: (t: *Translator, at: int, body: int) {
    if is(t.syntax, body - 1, "==") && is(t.syntax, body, "{") problem(t, .PROBABLY_MISSING, .JACKET_ONLY, at, "a static switch, #if x == { case ... }: no code for the official compiler uses one (entry 20)");
}

check_missing_note :: (t: *Translator, at: int) {
    text := t.syntax.tokens[at].text;
    for MISSING_NOTES {
        if !begins_with(text, it) continue;
        rest := slice(text, it.count, text.count - it.count);
        if rest && rest[0] != #char "(" && rest[0] != #char "," && rest[0] != #char ";" continue;
        problem(t, .PROBABLY_MISSING, .JACKET_ONLY, at, tprint("the note % means something to Jacket's compiler only (entries 23 and 24)", it));
    }
}

check_missing_name :: (t: *Translator, at: int) {
    s := t.syntax;
    text := s.tokens[at].text;
    for MISSING_NAMES {
        if it.name != text continue;
        whose := whose_procedure(t, at);
        if whose == .PROGRAM || whose == .UNKNOWN && declared_here(s, text) return;
        problem(t, ifx it.probed then Problem_Kind.MISSING else .PROBABLY_MISSING, .JACKET_ONLY, at, tprint("% is Jacket's (%)", text, it.instead));
        return;
    }
}

// True if the name is one of the replacements', whatever came of it.
rule_replacement :: (t: *Translator, at: int) -> bool {
    s := t.syntax;
    for t.replacements {
        if it.name != s.tokens[at].text || !is(s, at + 1, "(") continue;
        first := expression_start(s, at);
        if whose_procedure(t, at) != .STANDARD {
            problem(t, .UNDECIDED, .REPLACEMENT, at, tprint("% has a replacement, but the compiler didn't say whose this is", it.name));
            return true;
        }
        edit(t, .REPLACEMENT, s.tokens[first].start, s.tokens[at].end, copy_string(it.with));
        changed(t, .REPLACEMENT, at, tprint("% -> %", it.name, it.with));
        return true;
    }
    return false;
}

// Whose the procedure called at token `at` is. The compiler says so for a call by name. For `B.New(...)` it doesn't say what
// was called, but there `B :: #import "Basic";`, the file's only declaration of `B`, does.
whose_procedure :: (t: *Translator, at: int) -> Whose {
    s := t.syntax;
    first := expression_start(s, at);
    if t.facts {
        whose := called_procedure(t.all_facts, t.facts, s.tokens[first]);
        if whose != .UNKNOWN return whose;
    }
    if first != at - 2 return .UNKNOWN;
    module := "";
    for s.tokens {
        if it.kind != .WORD || it.text != s.tokens[first].text || is(s, it_index - 1, ".") continue;
        if is(s, it_index + 1, ":") || is(s, it_index + 1, ":=") || is(s, it_index + 1, ",") return .UNKNOWN;
        if !is(s, it_index + 1, "::") continue;
        if module || !is(s, it_index + 2, "#import") || kind_of(s, it_index + 3) != .STRING return .UNKNOWN;
        module = s.tokens[it_index + 3].text;
    }
    return ifx module == "\"Basic\"" then Whose.STANDARD else .UNKNOWN;
}

// The first token of `Basic.New`, given its last: where the compiler says the call starts.
expression_start :: (s: *Syntax, at: int) -> int {
    first := at;
    while is(s, first - 1, ".") && kind_of(s, first - 2) == .WORD first -= 2;
    return first;
}

// Does the file declare the name itself, other than as a compiler's intrinsic?
declared_here :: (s: *Syntax, name: string) -> bool {
    for s.tokens {
        if it.kind != .WORD || it.text != name continue;
        if !(is(s, it_index + 1, "::") || is(s, it_index + 1, ":") || is(s, it_index + 1, ":=")) continue;
        end := find_outside_brackets(s, it_index + 2, s.tokens.count, ";", "{");
        intrinsic := false;
        for i: it_index+2..end-1 if is(s, i, "#intrinsic") intrinsic = true;
        if !intrinsic return true;
    }
    return false;
}

// ---------------------------------------------------------------------------------------------------------------------
// The conditions of #if

// Where the condition starting at `from` ends: at its `{`, or where the statement it guards starts.
condition_end :: (s: *Syntax, from: int) -> int {
    i := from;
    while i < s.tokens.count {
        if is(s, i, "{") || is(s, i, ";") return i;
        if opens_here(s, i) {
            // `name(...)` after a complete operand is a call, the guarded statement.
            i = s.match[i] + 1;
            continue;
        }
        if i > from && ends_operand(s, i - 1) {
            // Two operands in a row: the second starts the statement.
            kind := kind_of(s, i);
            if kind == .WORD || kind == .DIRECTIVE return i;
        }
        i += 1;
    }
    return i;
}

ends_operand :: (s: *Syntax, i: int) -> bool {
    kind := kind_of(s, i);
    if kind == .WORD return !(is(s, i, "ifx") || is(s, i, "then") || is(s, i, "else") || is(s, i, "xx"));
    if kind == .NUMBER || kind == .STRING return true;
    return closes_here(s, i) || is(s, i, ".*");
}

// True, false or unknown.
Truth :: enum u8 { NO; YES; UNKNOWN; }

Condition :: struct {
    s: *Syntax;
    at, end: int;
    os: int;
}

// The systems for which the condition may be true, and those for which it surely is.
systems_of :: (s: *Syntax, from: int, to: int) -> maybe: int, surely: int {
    maybe, surely := 0;
    for os: int.[OS_WINDOWS, OS_LINUX, OS_MACOS, OS_OTHER] {
        c := Condition.{s, from, to, os};
        v := read_or(*c);
        if v != .NO maybe |= os;
        if v == .YES surely |= os;
    }
    return maybe, surely;
}

at_token :: (c: *Condition, text: string) -> bool { return c.at < c.end && is(c.s, c.at, text); }

read_or :: (c: *Condition) -> Truth {
    v := read_and(c);
    while at_token(c, "||") {
        c.at += 1;
        w := read_and(c);
        if v == .YES || w == .YES v = .YES;
        else if v == .UNKNOWN || w == .UNKNOWN v = .UNKNOWN;
    }
    return v;
}

read_and :: (c: *Condition) -> Truth {
    v := read_operand(c);
    while at_token(c, "&&") {
        c.at += 1;
        w := read_operand(c);
        if v == .NO || w == .NO v = .NO;
        else if v == .UNKNOWN || w == .UNKNOWN v = .UNKNOWN;
    }
    return v;
}

read_operand :: (c: *Condition) -> Truth {
    s := c.s;
    if at_token(c, "!") {
        c.at += 1;
        v := read_operand(c);
        if v == .YES return .NO;
        if v == .NO return .YES;
        return .UNKNOWN;
    }
    start := c.at;
    if at_token(c, "(") {
        close := s.match[c.at];
        inner := Condition.{s, c.at + 1, close, c.os};
        v := read_or(*inner);
        c.at = close + 1;
        if operand_ends(c) && inner.at == close return v;
    } else if at_token(c, "OS") && (is(s, c.at + 1, "==") || is(s, c.at + 1, "!=")) && is(s, c.at + 2, ".") && kind_of(s, c.at + 3) == .WORD {
        named := OS_OTHER;
        if s.tokens[c.at + 3].text == {
            case "WINDOWS"; named = OS_WINDOWS;
            case "LINUX";   named = OS_LINUX;
            case "MACOS";   named = OS_MACOS;
        }
        equal := is(s, c.at + 1, "==");
        c.at += 4;
        if operand_ends(c) {
            if named == OS_OTHER && c.os == OS_OTHER return .UNKNOWN;   // two other systems may or may not be the same
            return ifx (named == c.os) == equal then Truth.YES else .NO;
        }
    }
    // Anything else is unknown: skip to the next `&&` or `||`.
    c.at = start;
    while c.at < c.end && !operand_ends(c) {
        c.at = ifx opens_here(s, c.at) then s.match[c.at] + 1 else c.at + 1;
    }
    return .UNKNOWN;
}

operand_ends :: (c: *Condition) -> bool { return c.at >= c.end || is(c.s, c.at, "&&") || is(c.s, c.at, "||"); }
