// Rules of rounds 10 and 11 that the text settles. Their evidence is at the enum `Rule`, in rules.jai.

#scope_module

// ---------------------------------------------------------------------------------------------------------------------
// STATIC_IFX

rule_static_ifx :: (t: *Translator, at: int) {
    s := t.syntax;
    if nearest_procedure(t).kind == .PROCEDURE || in_code(t) return;
    arms := read_ifx(s, at);
    frame := *t.stack[t.stack.count - 1];
    plain := (frame.kind == .FILE || frame.kind == .STATIC_IF) && !in_struct(t) && !frame.in_statement_if && arms.second && !arms.without_then && is(s, arms.end, ";");
    // `NAME ::` or `NAME : type :`, with nothing else before the value.
    first := at - 1;
    if is(s, first, "::") first -= 1;
    else if is(s, first, ":") {
        first -= 1;
        while first > 0 && !is(s, first, ":") && !is(s, first, ";") && !is(s, first, "}") first -= 1;
        first -= 1;
    } else plain = false;
    if plain plain = kind_of(s, first) == .WORD && (first == 0 || is(s, first - 1, ";") || is(s, first - 1, "}") || is(s, first - 1, "{") || kind_of(s, first - 1) == .NOTE);
    // A value that is an `#ifx` itself, or a comment that would come twice or get lost.
    if plain for at+1..arms.end-1 if is(s, it, "#ifx") || is(s, it, "ifx") plain = false;
    if plain {
        declaration := slice(s.text, s.tokens[first].start, s.tokens[arms.end].end - s.tokens[first].start);
        if contains(declaration, "//") || contains(declaration, "/*") plain = false;
    }
    if !plain {
        problem(t, .REJECTED, .STATIC_IFX, at, "#ifx outside a procedure: declare it under #if, once for each value");
        return;
    }
    name := text_of(s, first, at);
    edit(t, .STATIC_IFX, s.tokens[first].start, s.tokens[arms.end].end, sprint("#if % { % %; } else { % %; }", text_of(s, at + 1, arms.first - 1), name, text_of(s, arms.first, arms.first_end), name, text_of(s, arms.second, arms.end)));
    changed(t, .STATIC_IFX, at, "a constant made with #ifx outside a procedure -> declared under #if, once for each value");
}

in_struct :: (t: *Translator) -> bool {
    for < t.stack {
        if it.kind == .STRUCT return true;
        if it.kind == .PROCEDURE return false;
    }
    return false;
}

// ---------------------------------------------------------------------------------------------------------------------
// RUN_IN_HEADER

// `from` to `to`: the parameters or the results. A procedure type among them is read by itself later, so each place is told once.
check_header :: (t: *Translator, from: int, to: int, kind := Problem_Kind.REJECTED, what := "among a procedure's parameters or results") {
    s := t.syntax;
    for i: from..to-1 {
        if i < t.headers_done || !is(s, i, "#run") && !is(s, i, "#assert") continue;
        t.headers_done = i + 1;
        advice := ifx kind == .REJECTED then "the official compiler takes none there" else "the official compiler takes none among a procedure's, and no probe has tried this";
        problem(t, kind, .RUN_IN_HEADER, i, tprint("% %: %. A constant of a struct with parameters can hold what it gives", s.tokens[i].text, what, advice));
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// CONSTANT_VALUE

// At the start of a statement: `NAME :: value;` or `NAME : type : value;`.
rule_constant :: (t: *Translator, at: int) {
    s := t.syntax;
    value := at + 2;
    type_from, type_to := 0;
    if is(s, at + 1, ":") {
        colon := type_end(s, at + 2, s.tokens.count);
        if !is(s, colon, ":") return;
        type_from, type_to = at + 2, colon;
        value = colon + 1;
    } else if !is(s, at + 1, "::") return;
    end := statement_end(s, value);
    was_cast := false;
    from, to := value, end;
    while true {
        while is(s, from, "(") && s.match[from] == to - 1 { from += 1; to -= 1; }
        if !is(s, from, "cast") break;
        open := from + 1;
        while is(s, open, ",") open += 2;
        if !is(s, open, "(") break;
        if !was_cast { type_from, type_to = open + 1, s.match[open]; }
        was_cast = true;
        from = s.match[open] + 1;
    }
    if is(s, from, "ifx") {
        if !is(s, to, ";") && !closes_here(s, to) return;
        if was_cast problem(t, .REJECTED, .CONSTANT_VALUE, at, tprint("%, a constant made with an ifx and a cast, isn't constant there: declare it under #if, once for each value, or write the number", s.tokens[at].text));
        else problem(t, .UNPROBED, .CONSTANT_VALUE, at, tprint("%, a constant made with an ifx: with a cast around it, it isn't constant there, and no probe has tried it without one", s.tokens[at].text));
        return;
    }
    if !was_cast || to != from + 1 || !is(s, from, "null") return;
    if is(s, type_from, "*") || is(s, type_from, "string") {
        problem(t, .UNPROBED, .CONSTANT_VALUE, at, tprint("%, a constant that is a null pointer with a cast: null cast to a procedure type isn't constant there, and no probe has tried another pointer", s.tokens[at].text));
        return;
    }
    kind := Problem_Kind.UNDECIDED;
    type := Pointed.UNKNOWN;
    if is(s, type_from, "(") || is(s, type_from, "#type") type = .PROCEDURE;
    else if t.facts type = constant_pointer(t.facts, s.tokens[at]);
    if type == {
        case .OTHER;     return;
        case .PROCEDURE; kind = .REJECTED;
        case .POINTER;   kind = .UNPROBED;
    }
    problem(t, kind, .CONSTANT_VALUE, at, tprint("%, a constant that is null with a cast: to a procedure type, that isn't constant there. A procedure that returns it works", s.tokens[at].text));
}

// ---------------------------------------------------------------------------------------------------------------------
// NOTE_WITH_SPACE, FOREIGN_NAME and SMALLEST_NUMBER

rule_note_space :: (t: *Translator, at: int) {
    for t.syntax.tokens[at].text if it <= 32 {
        problem(t, .REJECTED, .NOTE_WITH_SPACE, at, tprint("the note % has a space in it, where it ends there, also inside quotes and brackets", t.syntax.tokens[at].text));
        return;
    }
}

rule_foreign_name :: (t: *Translator, at: int) {
    text := t.syntax.tokens[at].text;
    for text if it >= 0x80 {
        if table_find_pointer(*t.foreign_names, text) return;   // once a file
        table_add(*t.foreign_names, text, true);
        problem(t, .REJECTED, .FOREIGN_NAME, at, tprint("the name % has letters that aren't ASCII", text));
        return;
    }
}

rule_smallest :: (t: *Translator, at: int) {
    s := t.syntax;
    if !is(s, at - 1, "-") || ends_operand(s, at - 2) return;
    digits: String_Builder;
    digits.allocator = temp;
    for s.tokens[at].text if it != #char "_" append(*digits, it);
    number := builder_to_string(*digits,, temp);
    if number == "0x8000000000000000" {
        problem(t, .UNPROBED, .SMALLEST_NUMBER, at, "the smallest s64 as a hexadecimal number with a minus: in decimal it's checked before the minus there, and doesn't fit");
        return;
    }
    if number != "9223372036854775808" return;
    bracketed := is(s, at - 2, "(") && s.match[at - 2] == at + 1 && !is_call_bracket(s, at - 2);
    edit(t, .SMALLEST_NUMBER, s.tokens[at - 1].start, s.tokens[at].end, ifx bracketed then "-9223372036854775807 - 1" else "(-9223372036854775807 - 1)");
    changed(t, .SMALLEST_NUMBER, at, "-9223372036854775808 -> -9223372036854775807 - 1");
}

// ---------------------------------------------------------------------------------------------------------------------
// EXPANSION_BY_VALUE

rule_for_expansion :: (t: *Translator, at: int) {
    s := t.syntax;
    if !is(s, at + 1, "::") || !is(s, at + 2, "(") || kind_of(s, at + 3) != .WORD || !is(s, at + 4, ":") return;
    from := at + 5;
    end := find_outside_brackets(s, from, s.match[at + 2], ",");
    if is(s, from, "*") return;
    with_parameters := false;
    for from..end-1 if is(s, it, "(") || is(s, it, "$") || is(s, it, "/") with_parameters = true;
    if with_parameters problem(t, .REJECTED, .EXPANSION_BY_VALUE, at, "a for_expansion that takes a struct with parameters by value: the official compiler gives it a pointer. Take one, as in  (e: *$E/Each, ...)");
}

// ---------------------------------------------------------------------------------------------------------------------
// STATIC_TYPE_INFO

// The condition of an `#if` is from `from` to `to`.
rule_static_type_info :: (t: *Translator, from: int, to: int) {
    s := t.syntax;
    i := from;
    while i < to {
        if is(s, i, "#run") return;   // what it gives is a constant
        // `type_info(T).type`
        asks := is(s, i, "type_info") && is(s, i + 1, "(") && is(s, s.match[i + 1] + 1, ".");
        // `INFO.type`, where INFO is a *Type_Info that the file declares
        if !asks && kind_of(s, i) == .WORD && is(s, i + 1, ".") && !is(s, i - 1, ".") asks = is_type_info_constant(s, s.tokens[i].text);
        // `(cast(*Type_Info) T).type`
        if !asks && is(s, i, "(") && is(s, i + 1, "cast") && is(s, i + 2, "(") && is(s, i + 3, "*") && kind_of(s, i + 4) == .WORD && begins_with(s.tokens[i + 4].text, "Type_Info") && is(s, s.match[i] + 1, ".") asks = true;
        if asks {
            problem(t, .REJECTED, .STATIC_TYPE_INFO, i, "an #if that looks into a type's info: there that isn't constant. Ask in a #run, as in  KIND :: #run type_info(T).type;");
            return;
        }
        i += 1;
    }
}

is_type_info_constant :: (s: *Syntax, name: string) -> bool {
    for s.tokens {
        if it.kind != .WORD || it.text != name || !is(s, it_index + 1, "::") continue;
        i := it_index + 2;
        if is(s, i, "#run") i += 1;
        if is(s, i, "type_info") && is(s, i + 1, "(") && is(s, s.match[i + 1] + 1, ";") return true;
        if is(s, i, "cast") && is(s, i + 1, "(") && is(s, i + 2, "*") && kind_of(s, i + 3) == .WORD && begins_with(s.tokens[i + 3].text, "Type_Info") return true;
    }
    return false;
}

// ---------------------------------------------------------------------------------------------------------------------
// FIXED_REGISTERS

// Those that read or write registers which can't be chosen. Only xgetbv was shown.
FIXED_REGISTERS :: string.["xgetbv", "cpuid", "rdtsc", "rdtscp", "mul", "imul", "div", "idiv", "cmpxchg8b", "cmpxchg16b", "xsetbv"];

rule_asm :: (t: *Translator, at: int) {
    s := t.syntax;
    open := at + 1;
    while open < s.tokens.count && !is(s, open, "{") { if is(s, open, ";") return; open += 1; }
    if open >= s.tokens.count return;
    named := false;
    for open..s.match[open] if is(s, it, "=") || is(s, it, "==") && is(s, it + 1, "=") named = true;   // `high === d`
    if named return;
    for i: open+1..s.match[open]-1 {
        if kind_of(s, i) != .WORD || !(is(s, i - 1, "{") || is(s, i - 1, ";")) || is(s, i + 1, ";") continue;
        for FIXED_REGISTERS if it == s.tokens[i].text {
            problem(t, ifx it == "xgetbv" then Problem_Kind.REJECTED else .UNPROBED, .FIXED_REGISTERS, i, tprint("% reads and writes registers of its own, and they have to be named there, as in  high === d; low === a; index === c;", it));
            break;
        }
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// NESTED_PARAMETERS

// A parameter `frames: Frames(Complex(T))`. `open` is the `(` of the list.
rule_nested_parameters :: (t: *Translator, open: int) {
    s := t.syntax;
    close := s.match[open];
    from := open + 1;
    while from < close {
        to := find_outside_brackets(s, from, close, ",");
        at := from;
        while is(s, at, "$") || is(s, at, "$$") || is(s, at, "using") at += 1;
        if kind_of(s, at) == .WORD && is(s, at + 1, ":") {
            i := at + 2;
            end := find_outside_brackets(s, i, to, "=");
            while is(s, i, "*") || is(s, i, "[") i = ifx is(s, i, "[") then s.match[i] + 1 else i + 1;
            while kind_of(s, i) == .WORD && is(s, i + 1, ".") i += 2;
            if kind_of(s, i) == .WORD && is(s, i + 1, "(") && s.match[i + 1] < end && s.tokens[i].text != "type_of" {
                for k: i+2..s.match[i + 1]-1 {
                    if kind_of(s, k) != .WORD || !is(s, k + 1, "(") || is(s, k - 1, "#run") continue;
                    asks := false;
                    for k+2..s.match[k + 1]-1 if is(s, it, "$") || is_parameter(s, open, s.tokens[it].text) asks = true;
                    if !asks continue;
                    problem(t, .UNDECIDED, .NESTED_PARAMETERS, at, tprint("the type of the parameter % has a type with a parameter inside another: one such call wasn't matched there. Take the parts of the struct instead", s.tokens[at].text));
                    break;
                }
            }
        }
        from = to + 1;
    }
}

// Is there a `$name` in the list?
is_parameter :: (s: *Syntax, open: int, name: string) -> bool {
    for open+1..s.match[open]-1 if is(s, it, "$") && is(s, it + 1, name) return true;
    return false;
}

// ---------------------------------------------------------------------------------------------------------------------
// CAST_OF_LIST and PROCEDURE_TYPE_ARGUMENT

// `cast(string) .[a]`. `at` is the `.[`.
rule_cast_list :: (t: *Translator, at: int) {
    s := t.syntax;
    if is(s, at - 1, ")") && is_cast(s, s.match[at - 1]) problem(t, .REJECTED, .CAST_OF_LIST, at, "a cast of a list without a type, .[...]: there it has no type to begin with. Put the values in a variable first");
}

// `check(t, () -> int, "...")`. `at` is the `->`.
rule_type_argument :: (t: *Translator, at: int) {
    s := t.syntax;
    if !is(s, at - 1, ")") return;
    open := s.match[at - 1];
    if !is(s, open - 1, "(") && !is(s, open - 1, ",") return;
    // In a call, and not among parameters.
    close := enclosing_close(s, at);
    if close >= s.tokens.count || !is(s, close, ")") || !(kind_of(s, s.match[close] - 1) == .WORD) || is_keyword(s, s.match[close] - 1) return;
    if is(s, close + 1, "->") || is(s, close + 1, "{") return;
    comma := find_outside_brackets(s, at + 1, close, ",", "{", "=>", "=");
    if is(s, comma, ",") && comma < close problem(t, .REJECTED, .PROCEDURE_TYPE_ARGUMENT, at, "a procedure type as an argument before others: there what follows the comma is read as another result. Give the type a name");
}
