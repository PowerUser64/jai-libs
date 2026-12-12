// Rules of rounds 10 and 11 about the types and values of numbers. Only the compiler can tell, so each has two halves: what is noted when a program has been compiled,
// and what the rule says at its place in the text. Their evidence is at the enum `Rule`, in rules.jai.

#scope_module

// What the compiler showed at one place. There can be several things at the same one.
Value_Facts :: struct {
    noted: Table(s64, bool);                // every place that is in one of the others
    reaches: Table(s64, Reach);             // by the place of a cast whose expression is | & ^ << or >>
    forced: Table(s64, bool);               // by the place of a cast,force between a float and an integer
    // By the place of a float32 constant that becomes a float64, or of the cast that does it: the names of the constants in it. The compiler doesn't say where they stand what they were declared with, so
    // the rule looks for the names in `Facts.float32_constants`. None: it's a number with a cast.
    float32_constants: Table(s64, [] string);
    float_ifxes: Table(s64, bool);          // by the place of an ifx between numbers with a point that is a float64
    comparisons: Table(s64, Comparison);    // by the place where a comparison of floats starts
    math: Table(s64, string);               // by the place of a call: the name of a procedure of Math's, and "sqrt32" for a float32's sqrt
    integers: Table(s64, Integer_Constant); // by the place of a constant that is an s64 there and something else here
    union_literals: Table(s64, bool);       // by the place of a struct literal that is a union's value
    mixed_arguments: Table(s64, string);    // by the place of a call of max, min or clamp: its name, if the first argument is a whole number and another a float
    other_pointers: Table(s64, bool);       // by the place where a comparison starts of pointers to two different structs
    missing_members: Table(s64, string);    // by the place of an expression: a member that only Jacket's library has
}

Pointed :: enum u8 { UNKNOWN; PROCEDURE; POINTER; OTHER; }

Reach :: struct {
    kind: enum u8 {
        SAME;        // nothing to say
        NARROW;      // a shift in fewer bits than the cast has
        ENUM;        // an enum with an integer
        ENUM_LOSES;  // the same, where brackets around the cast could change the value or the type
        DIFFERS;     // not the same in all programs
    };
}

Comparison :: enum u8 {
    FINE;
    EQUAL_ALONE;     // the whole condition of an if, while or ifx
    ORDERED_VALUE;   // < > <= >= anywhere else
    UNEQUAL_VALUE;
}

Integer_Constant :: struct {
    type: string;     // what Jacket gives it, or "differs"
    place: enum u8 { ARGUMENT; RESULT; DECLARATION; ASSIGNMENT; MEMBER; OPERAND; COMPARED; };
    name: string;     // if it's a constant by itself
    members: [] string;   // the X of each `Module.X` in it: one that isn't an s64 gives its type to the whole
    systems: int;
}

// ---- What is noted ----

note :: (v: *Value_Facts, table: *Table(s64, $T), key: s64, value: T) {
    table_set(table, key, value);
    table_set(*v.noted, key, true);
}

// For every node of a body, a default value, or a declaration.
note_values :: (facts: *Facts, node: *Compiler.Code_Node, system: int) {
    if !node || !node.enclosing_load return;
    f: *File_Facts;
    if node.kind == {
        case .CAST; #through;
        case .IDENT; #through;
        case .IF; #through;
        case .WHILE; #through;
        case .BINARY_OPERATOR; #through;
        case .UNARY_OPERATOR; #through;
        case .PROCEDURE_CALL; #through;
        case .RETURN; #through;
        case .DECLARATION; #through;
        case .LITERAL; f = file_of(facts, node);
    }
    if !f return;
    v := *f.values;
    key := place(node.l0, node.c0);

    if node.kind == {
        case .CAST;
            conversion := cast(*Compiler.Code_Cast) node;
            if !conversion.expression return;
            source, target := conversion.expression.type, node.type;
            if conversion.cast_flags & .FORCE && source && target && (is_float(source) && is_integer_type(target) || is_integer_type(source) && is_float(target)) note(v, *v.forced, key, true);
            if number_type(target) == "float64" note_float32(v, key, conversion.expression);
            if conversion.target_type note_reach(v, key, conversion);

        case .IDENT;
            if number_type(node.type) == "float64" note_float32(v, key, node);

        case .UNARY_OPERATOR;
            inner := (cast(*Compiler.Code_Unary_Operator) node).subexpression;
            if number_type(node.type) == "float64" && inner && number_type(inner.type) == "float32" note_float32(v, key, node);

        case .IF;
            branch := cast(*Compiler.Code_If) node;
            if branch.if_flags & (.IS_STATIC | .IS_SWITCH_STATEMENT) return;
            note_condition(v, branch.condition);
            if (branch.if_flags & .IS_IFX) && number_type(node.type) == "float64" && branch.else_block {
                first, second := value_in(branch.then_block), value_in(branch.else_block);
                if is_point_number(first) && is_point_number(second) && !(fits_float32(first) && fits_float32(second)) note(v, *v.float_ifxes, key, true);
            }

        case .WHILE; note_condition(v, (cast(*Compiler.Code_While) node).condition);

        case .BINARY_OPERATOR;
            binary := cast(*Compiler.Code_Binary_Operator) node;
            if !binary.left || !binary.right return;
            sign := Compiler.operator_to_string(binary.operator_type);
            if sign == "." {
                if number_type(node.type) == "float64" note_float32(v, key, node);
                type := binary.left.type;
                if type && look(type).type == .POINTER type = (cast(*Type_Info_Pointer) look(type)).pointer_to;
                if type && look(type).type == .STRUCT && binary.right.kind == .IDENT && (cast(*Compiler.Code_Ident) binary.right).name == "initialized" && (cast(*Type_Info_Struct) look(type)).name == "String_Builder"
                    note(v, *v.missing_members, key, "initialized");
                return;
            }
            if sign == {
                case "<"; #through;
                case ">"; #through;
                case "<="; #through;
                case ">="; #through;
                case "!=";
                    // A condition of its own is right, and its `if` may come before or after it.
                    if is_float(binary.left.type) && is_float(binary.right.type) && !table_find_pointer(*f.values.comparisons, key) note(v, *v.comparisons, key, ifx sign == "!=" then Comparison.UNEQUAL_VALUE else .ORDERED_VALUE);
                    #through;
                case "==";
                    if points_to_struct(binary.left) && points_to_struct(binary.right) && points_to_struct(binary.left) != points_to_struct(binary.right) note(v, *v.other_pointers, key, true);
                    note_integer(f, binary.left, .COMPARED, system);
                    note_integer(f, binary.right, .COMPARED, system);
                case "="; note_integer(f, binary.right, .ASSIGNMENT, system);
                case "+"; #through;
                case "-"; #through;
                case "*"; #through;
                case "/"; #through;
                case "%"; #through;
                case "|"; #through;
                case "&"; #through;
                case "^"; #through;
                case "+="; #through;
                case "-="; #through;
                case "*="; #through;
                case "/="; #through;
                case "%="; #through;
                case "|="; #through;
                case "&="; #through;
                case "^=";
                    // Between constants it's the whole that counts, in its own place.
                    if is_constant_integer(binary.left) && is_constant_integer(binary.right) return;
                    note_integer(f, binary.left, .OPERAND, system);
                    note_integer(f, binary.right, .OPERAND, system);
            }

        case .PROCEDURE_CALL;
            call := cast(*Compiler.Code_Procedure_Call) node;
            for call.arguments_unsorted note_integer(f, it.expression, .ARGUMENT, system);
            called := call.resolved_procedure_expression;
            if !called || called.kind != .PROCEDURE_HEADER || !called.enclosing_load || !is_standard(called.enclosing_load.fully_pathed_filename) return;
            name := (cast(*Compiler.Code_Procedure_Header) called).name;
            arguments := call.arguments_unsorted;
            if (name == "max" || name == "min" || name == "clamp") && is_float(node.type) && arguments.count > 1 && arguments[0].expression && arguments[0].expression.kind == .LITERAL && !is_point_number(arguments[0].expression) {
                for arguments if it_index && it.expression && it.expression.kind != .LITERAL && is_float(own_type(it.expression)) note(v, *v.mixed_arguments, key, copy_string(name));
            }
            if name == "sqrt" && is_float(node.type) || number_type(node.type) == "float64" && (name == "pow" || name == "atan2" || name == "exp") {
                note(v, *v.math, key, ifx name == "sqrt" && look(node.type).runtime_size == 4 then "sqrt32" else copy_string(name));
            }

        case .RETURN; for (cast(*Compiler.Code_Return) node).arguments_unsorted note_integer(f, it.expression, .RESULT, system);

        case .DECLARATION;
            declaration := cast(*Compiler.Code_Declaration) node;
            if declaration.type_inst && number_type(declaration.type_inst.result) == "float64" && declaration.expression && number_type(declaration.expression.type) == "float32"
                note_float32(v, place(declaration.expression.l0, declaration.expression.c0), declaration.expression);
            if declaration.flags & .IS_CONSTANT { note_constant_value(facts, declaration); return; }
            if declaration.type_inst note_integer(f, declaration.expression, .DECLARATION, system);
            // `rate := RATE`, or `rate: int = RATE`
            if declaration.expression && number_type(declaration.type) == "s64" {
                name := "";
                if declaration.expression.kind == .IDENT && is_constant_integer(declaration.expression) name = (cast(*Compiler.Code_Ident) declaration.expression).name;
                if is_member(declaration.expression) && is_constant_integer(declaration.expression) name = (cast(*Compiler.Code_Ident) (cast(*Compiler.Code_Binary_Operator) declaration.expression).right).name;
                if name && !table_find_pointer(*facts.settled, name) table_add(*facts.settled, copy_string(name), true);
            }

        case .LITERAL;
            literal := cast(*Compiler.Code_Literal) node;
            if literal.value_type == .STRUCT && literal.type && look(literal.type).type == .STRUCT && ((cast(*Type_Info_Struct) look(literal.type)).textual_flags & .UNION) note(v, *v.union_literals, key, true);
            if literal.value_type == .STRUCT && literal.struct_literal_info for literal.struct_literal_info.arguments note_integer(f, it, .MEMBER, system);
            if literal.value_type == .ARRAY && literal.array_literal_info for literal.array_literal_info.array_members note_integer(f, it, .MEMBER, system);
    }
}

// Of a procedure's header only the default values. The name of a local struct in the type of a parameter, `heal :: (h: Holder)`, can have a `type` in Jacket 0.45.0 that can't be read, and reading it ends the
// run (sqlite/orm/tests/transaction_check.jai:282).
note_default_values :: (facts: *Facts, header: *Compiler.Code_Procedure_Header, nodes: [] *Compiler.Code_Node, system: int) {
    for argument: header.arguments {
        note_values(facts, argument, system);
        if !argument.expression continue;
        from, to := place(argument.expression.l0, argument.expression.c0), place(argument.expression.l1, argument.expression.c1);
        for nodes if place(it.l0, it.c0) >= from && place(it.l0, it.c0) <= to note_values(facts, it, system);
    }
}

// The whole condition of an `if`, `while` or `ifx`.
note_condition :: (v: *Value_Facts, condition: *Compiler.Code_Node) {
    if !condition || condition.kind != .BINARY_OPERATOR return;
    binary := cast(*Compiler.Code_Binary_Operator) condition;
    if !binary.left || !is_float(binary.left.type) return;
    key := place(condition.l0, condition.c0);
    sign := Compiler.operator_to_string(binary.operator_type);
    if sign == "==" note(v, *v.comparisons, key, .EQUAL_ALONE);
    else if sign != "&&" && sign != "||" note(v, *v.comparisons, key, .FINE);
}

is_point_number :: (node: *Compiler.Code_Node) -> bool {
    return node && node.kind == .LITERAL && ((cast(*Compiler.Code_Literal) node).value_flags & .FLOAT) != 0;
}

fits_float32 :: (node: *Compiler.Code_Node) -> bool {
    value := (cast(*Compiler.Code_Literal) node)._float64;
    rounded := cast(float32) value;
    return cast(float64) rounded == value;
}

// If the expression is a constant and a float32, and it isn't known that rounding changes nothing.
note_float32 :: (v: *Value_Facts, key: s64, node: *Compiler.Code_Node) {
    if !node return;
    if node.kind == .UNARY_OPERATOR { note_float32(v, key, (cast(*Compiler.Code_Unary_Operator) node).subexpression); return; }
    if node.kind == .CAST {
        // `cast(float64) (cast(float32) 0.1)`
        inner := (cast(*Compiler.Code_Cast) node).expression;
        if number_type(node.type) == "float32" && is_point_number(inner) && !fits_float32(inner) note(v, *v.float32_constants, key, .[]);
        return;
    }
    if node.kind == .BINARY_OPERATOR {
        binary := cast(*Compiler.Code_Binary_Operator) node;
        if cast(s32) binary.operator_type == #char "." {
            if is_namespace(binary.left) && binary.right && binary.right.kind == .IDENT {
                names := NewArray(1, string);
                names[0] = copy_string((cast(*Compiler.Code_Ident) binary.right).name);
                note(v, *v.float32_constants, key, names);
            }
            return;
        }
    }
    names: [..] string;
    if is_constant_float(node, *names) && names note(v, *v.float32_constants, key, names);
}

// A constant, or an expression of constants. Adds the names of those that are a float32.
is_constant_float :: (node: *Compiler.Code_Node, names: *[..] string) -> bool {
    if !node return false;
    if node.kind == .LITERAL return true;
    if node.kind == .UNARY_OPERATOR return is_constant_float((cast(*Compiler.Code_Unary_Operator) node).subexpression, names);
    if node.kind == .BINARY_OPERATOR {
        binary := cast(*Compiler.Code_Binary_Operator) node;
        if is_member(node) return false;
        if !is_constant_float(binary.left, names) return false;
        return is_constant_float(binary.right, names);
    }
    if node.kind != .IDENT return false;
    declaration := (cast(*Compiler.Code_Ident) node).resolved_declaration;
    if !declaration || !(declaration.flags & .IS_CONSTANT) return false;
    type := declaration.type;
    if declaration.type_inst && declaration.type_inst.result type = declaration.type_inst.result;
    if number_type(type) == "float32" array_add(names, copy_string(declaration.name));
    return true;
}

// A float32 whose number isn't one that a float32 can hold.
is_rounded_constant :: (declaration: *Compiler.Code_Declaration) -> bool {
    type := declaration.type;
    if declaration.type_inst && declaration.type_inst.result type = declaration.type_inst.result;
    if number_type(type) != "float32" return false;
    value := declaration.expression;
    while value && (value.kind == .CAST || value.kind == .UNARY_OPERATOR) {
        value = ifx value.kind == .CAST then (cast(*Compiler.Code_Cast) value).expression else (cast(*Compiler.Code_Unary_Operator) value).subexpression;
    }
    if value && value.kind == .LITERAL && (cast(*Compiler.Code_Literal) value).value_type == .NUMBER {
        if !is_point_number(value) return false;   // a whole number: small enough, or nobody would write it so
        return !fits_float32(value);
    }
    return true;
}

// The struct that the expression's own type points to, or null.
points_to_struct :: (node: *Compiler.Code_Node) -> *Type_Info {
    type := own_type(node);
    if !type || look(type).type != .POINTER return null;
    to := (cast(*Type_Info_Pointer) look(type)).pointer_to;
    return ifx to && look(to).type == .STRUCT then to else null;
}

is_signed :: (type: *Type_Info) -> bool {
    under := type;
    if under && look(under).type == .ENUM under = cast(*Type_Info) (cast(*Type_Info_Enum) look(under)).internal_type;
    return under && look(under).type == .INTEGER && (cast(*Type_Info_Integer) look(under)).signed;
}

// 0 for what is neither an integer nor an enum.
bits_of :: (type: *Type_Info) -> int, is_enum: bool {
    if !type || look(type).type != .INTEGER && look(type).type != .ENUM return 0, false;
    return look(type).runtime_size * 8, look(type).type == .ENUM;
}

note_reach :: (v: *Value_Facts, key: s64, conversion: *Compiler.Code_Cast) {
    if conversion.expression.kind != .BINARY_OPERATOR return;
    binary := cast(*Compiler.Code_Binary_Operator) conversion.expression;
    if !binary.left || !binary.right return;
    sign := Compiler.operator_to_string(binary.operator_type);
    shift := sign == "<<" || sign == ">>";
    if !shift && sign != "|" && sign != "&" && sign != "^" return;

    reach: Reach;
    bits := bits_of(conversion.type);
    left_bits, left_enum := bits_of(own_type(binary.left));
    right_bits, right_enum := bits_of(own_type(binary.right));
    signed := is_signed(conversion.type);
    if !bits || !left_bits return;
    plain_right := binary.right.kind == .LITERAL;
    if left_enum != right_enum && !shift && !plain_right {
        reach.kind = .ENUM;
        // With `(cast(T) E.A) | x`, nothing may be lost that wasn't, and the other way round. So T has all the bits of both, the enum has all of x's, and all have the same sign or none.
        loses := right_enum || !right_bits || conversion.cast_flags != 0 || bits < left_bits || bits < right_bits;
        if is_signed(own_type(binary.left)) != signed || is_signed(own_type(binary.right)) != signed loses = true;
        // `cast(u32) E.B` has no more bits set than that enum has.
        if binary.right.kind == .CAST {
            inner := own_type((cast(*Compiler.Code_Cast) binary.right).expression);
            inner_bits, inner_enum := bits_of(inner);
            if inner_enum && is_signed(inner) == signed right_bits = min(right_bits, inner_bits);
        }
        if loses || right_bits > left_bits reach.kind = .ENUM_LOSES;
    } else if sign == "<<" && left_bits < bits reach.kind = .NARROW;
    found, before := table_find(*v.reaches, key);
    if found && before.kind != reach.kind reach.kind = .DIFFERS;
    note(v, *v.reaches, key, reach);
}

// The type that an expression has by itself, where Jacket says what it made of it: in `E.A | cast(u32) E.B` both are the enum.
own_type :: (node: *Compiler.Code_Node) -> *Type_Info {
    if node.kind == .CAST {
        conversion := cast(*Compiler.Code_Cast) node;
        if !(conversion.cast_flags & .IS_AUTO) && conversion.target_type && conversion.target_type.result return conversion.target_type.result;
    }
    if node.kind == .IDENT {
        declaration := (cast(*Compiler.Code_Ident) node).resolved_declaration;
        if !declaration {
            type := type_without_declaration(cast(*Compiler.Code_Ident) node);
            if type return type;
        } else if !(declaration.flags & .IS_CONSTANT) {
            if declaration.type_inst && declaration.type_inst.result return declaration.type_inst.result;
            if declaration.type return declaration.type;
        }
    }
    if node.kind == .BINARY_OPERATOR {
        binary := cast(*Compiler.Code_Binary_Operator) node;
        sign := Compiler.operator_to_string(binary.operator_type);
        if binary.left && (sign == "<<" || sign == ">>" || sign == "|" || sign == "&" || sign == "^") return own_type(binary.left);
    }
    return node.type;
}

note_integer :: (f: *File_Facts, node: *Compiler.Code_Node, where: type_of(Integer_Constant.place), system: int) {
    if !node || !is_integer_type(node.type) return;
    type := number_type(node.type);
    if type == "s64" return;
    named := false;
    if !is_s64_by_itself(node, *named) || !named return;
    constant: Integer_Constant;
    constant.type = type;
    constant.place = where;
    constant.systems = system;
    members: [..] string;
    collect_members(node, *members);
    constant.members = members;
    if node.kind == .IDENT constant.name = copy_string((cast(*Compiler.Code_Ident) node).name);
    else if is_member(node) && members constant.name = members[0];
    key := place(node.l0, node.c0);
    found, before := table_find(*f.values.integers, key);
    if found {
        constant.systems |= before.systems;
        if before.type != type constant.type = "differs";
    }
    note(*f.values, *f.values.integers, key, constant);
}

// A constant, or an expression of constants, which nothing but its place makes anything but an s64. `named`: not only of numbers.
is_s64_by_itself :: (node: *Compiler.Code_Node, named: *bool) -> bool {
    if !node return false;
    if node.kind == {
        case .LITERAL; return is_constant_integer(node);
        case .IDENT; #through;
        case .PROCEDURE_CALL;
            if !is_constant_integer(node) return false;
            named.* = true;
            return true;
        case .UNARY_OPERATOR; return is_constant_integer(node) && is_s64_by_itself((cast(*Compiler.Code_Unary_Operator) node).subexpression, named);
        case .BINARY_OPERATOR;
            binary := cast(*Compiler.Code_Binary_Operator) node;
            if is_member(node) {
                // `count` of a string that is a constant, or of an array of a fixed size.
                if binary.right && binary.right.kind == .IDENT && (cast(*Compiler.Code_Ident) binary.right).name == "count" && binary.left && binary.left.type {
                    type := binary.left.type;
                    if look(type).type == .STRING || look(type).type == .ARRAY { named.* = true; return true; }
                }
                if !is_constant_integer(node) return false;
                named.* = true;
                return true;
            }
            if !is_s64_by_itself(binary.left, named) return false;
            return is_s64_by_itself(binary.right, named);
    }
    return false;
}

// ---- What the rules say ----

constant_pointer :: (f: *File_Facts, token: Token) -> Pointed {
    _, pointed := table_find(*f.constant_pointers, place(token.line, token.column));
    return pointed;
}

// At every token: what starts there.
rule_values :: (t: *Translator, at: int) {
    if !t.facts return;
    s := t.syntax;
    v := *t.facts.values;
    token := s.tokens[at];
    key := place(token.line, token.column);
    while t.reaches && at >= t.reaches[t.reaches.count - 1].end pop(*t.reaches);
    if is(s, at, "cast") note_text_reach(t, at);
    if !table_find_pointer(*v.noted, key) return;

    if is(s, at, "cast") {
        found, reach := table_find(*v.reaches, key);
        if found rule_cast_reach(t, at, reach);
        if table_find_pointer(*v.forced, key) problem(t, .REJECTED, .FORCED_FLOAT, at, "cast,force between a float and an integer converts the number there, where Jacket takes the bits: with the value in a variable, (cast(*u32) *value).* takes the bits on both");
    }

    found, names := table_find(*v.float32_constants, key);
    rounded := found && !names;
    for names if table_find_pointer(*t.all_facts.float32_constants, it) rounded = true;
    if rounded problem(t, .REJECTED, .FLOAT32_CONSTANT, at, tprint("%: a float32 constant that becomes a float64 keeps the number it was written with there, and isn't rounded to a float32: write the number that is meant as a float64", text_of(s, at, unary_end(s, at))));

    if is(s, at, "ifx") && table_find_pointer(*v.float_ifxes, key) rule_float_ifx(t, at);

    is_comparison, comparison := table_find(*v.comparisons, key);
    if is_comparison rule_comparison(t, at, comparison);

    is_math, name := table_find(*v.math, key);
    if is_math && !table_find_pointer(*t.all_facts.own, ifx name == "sqrt32" then "sqrt" else name) {
        what := "";
        if name == {
            case "pow";   what = "pow of a float64 is up to 63,240 units in the last place off there, also pow(10, 3)";
            case "atan2"; what = "atan2 of float64s is only right to 8 digits there where the second is negative";
            case "exp";   what = "exp of a float64 is infinity for 700 there, and 0 for -700";
            case "sqrt";  what = "sqrt of a float64 is one unit in the last place off there for some numbers, as 2. Of infinity it's a NaN, and of a negative number 0";
            case;         what = "sqrt of infinity is a NaN there, and of a negative number 0";
        }
        problem(t, .SOME_VALUES, .MATH_PROCEDURE, at, what);
    }

    if table_find_pointer(*v.union_literals, key) && (is(s, at, ".{") || kind_of(s, at) == .WORD) problem(t, .REJECTED, .UNION_LITERAL, at, "a struct literal as the value of a union: declare a variable and set the member");

    is_mixed, called := table_find(*v.mixed_arguments, key);
    if is_mixed && !table_find_pointer(*t.all_facts.own, called)
        problem(t, .REJECTED, .MIXED_ARGUMENTS, at, tprint("% of a whole number and a float matches none of its overloads there: write the number with a point, as 1.0", called));

    if table_find_pointer(*v.other_pointers, key) problem(t, .REJECTED, .OTHER_POINTER, at, "pointers to two different structs are compared, which only Jacket takes where one is in the other with #as: cast one side");

    is_missing, member := table_find(*v.missing_members, key);
    if is_missing problem(t, .MISSING, .JACKET_ONLY, at, tprint("String_Builder has no member % there (entry 66): keep a bool of your own", member));

    is_integer_constant, integer := table_find(*v.integers, key);
    if is_integer_constant rule_integer_constant(t, at, integer);
}

// A cast that takes in what follows it, by the text: from `at` to just before `end`.
Text_Reach :: struct { at, end: int; sign, type: string; edited: bool; }

note_text_reach :: (t: *Translator, at: int) {
    s := t.syntax;
    open := at + 1;
    while is(s, open, ",") open += 2;
    if !is(s, open, "(") return;
    operand := s.match[open] + 1;
    sign := unary_end(s, operand);
    if is_bit_operator(s, sign) array_add(*t.reaches, .{at = at, end = expression_end(s, operand), sign = s.tokens[sign].text, type = text_of(s, open + 1, s.match[open])});
}

// `x` is cast(T) a | b | c. Is it the same as `(cast(T) a) | b | c` where it stands? Only if every sign in it is the same one, and what's beside it doesn't bind to a part of it.
can_have_brackets :: (t: *Translator, at: int, sign: string) -> bool {
    s := t.syntax;
    if sign == "<<" || sign == ">>" return false;
    this := t.reaches[t.reaches.count - 1];
    i := at;
    while i < this.end {
        if is_bit_operator(s, i) && s.tokens[i].text != sign return false;
        i = ifx opens_here(s, i) then s.match[i] + 1 else i + 1;
    }
    after := false;
    for string.[";", ")", ",", ",,", "]", "}", "{", "then", "else"] if is(s, this.end, it) after = true;
    if !after return false;
    // In what another cast takes in: all of it has to become one row, so that one has brackets now, the same sign and the same type.
    if t.reaches.count > 1 {
        outer := t.reaches[t.reaches.count - 2];
        return outer.edited && outer.sign == sign && outer.type == this.type && is(s, at - 1, sign) && outer.end == this.end;
    }
    if is(s, at - 1, sign) return true;
    for string.["(", ",", "=", ":=", "::", ":", "[", ".[", ".{", "{", "|=", "&=", "^=", "return", "then", "else"] if is(s, at - 1, it) return true;
    return false;
}

is_bit_operator :: (s: *Syntax, i: int) -> bool { return is(s, i, "|") || is(s, i, "&") || is(s, i, "^") || is(s, i, "<<") || is(s, i, ">>"); }

rule_cast_reach :: (t: *Translator, at: int, reach: Reach) {
    s := t.syntax;
    open := at + 1;
    while is(s, open, ",") open += 2;
    if !is(s, open, "(") return;
    operand := s.match[open] + 1;
    end := unary_end(s, operand);
    if !is_bit_operator(s, end) {
        // With brackets around both, or a cast that takes both in itself.
        if (reach.kind == .ENUM || reach.kind == .ENUM_LOSES) && is(s, operand, "(") problem(t, .REJECTED, .CAST_REACH, at, "an enum joined with an integer, which isn't taken there: cast the enum by itself, inside the brackets");
        return;
    }
    sign := s.tokens[end].text;
    kind := reach.kind;
    if kind == .ENUM && !can_have_brackets(t, at, sign) kind = .ENUM_LOSES;
    if kind == {
        case .SAME; return;
        case .NARROW;
            problem(t, .SOME_VALUES, .CAST_REACH, at, "the shift comes before the cast, on both compilers, so in the fewer bits of what is shifted: write (cast(T) a) << n if all of them are meant");
        case .ENUM;
            edit(t, .CAST_REACH, s.tokens[at].start, s.tokens[at].start, "(");
            edit(t, .CAST_REACH, s.tokens[end - 1].end, s.tokens[end - 1].end, ")");
            t.reaches[t.reaches.count - 1].edited = true;
            changed(t, .CAST_REACH, at, tprint("cast(T) a % b, where the cast takes in both, and an enum with an integer -> (cast(T) a) % b", sign, sign));
        case .ENUM_LOSES;
            problem(t, .REJECTED, .CAST_REACH, at, tprint("the cast takes in both sides of the %, which are an enum and an integer: put brackets where they're meant. (cast(T) E.A) % ... isn't surely the same here", sign, sign));
        case .DIFFERS;
            problem(t, .UNDECIDED, .CAST_REACH, at, tprint("the cast takes in both sides of the %, which may be an enum and an integer, depending on the program: put brackets where they're meant", sign));
    }
}

// Just after the operand that starts at `from`: signs, casts, names, members, indexes and calls.
unary_end :: (s: *Syntax, from: int) -> int {
    i := from;
    while true {
        if is(s, i, "-") || is(s, i, "~") || is(s, i, "!") || is(s, i, "*") || is(s, i, "xx") || is(s, i, "inline") { i += 1; continue; }
        if is(s, i, "cast") {
            i += 1;
            while is(s, i, ",") i += 2;
            i = s.match[i] + 1;
            // That cast takes in what follows too.
            return expression_end(s, i);
        }
        break;
    }
    if is(s, i, "#char") || is(s, i, "#run") i += 1;
    if is(s, i, "(") i = s.match[i] + 1; else i += 1;
    while i < s.tokens.count {
        if is(s, i, "(") || is(s, i, "[") || is(s, i, ".{") || is(s, i, ".[") i = s.match[i] + 1;
        else if is(s, i, ".*") i += 1;
        else if is(s, i, ".") && kind_of(s, i + 1) == .WORD i += 2;
        else break;
    }
    return i;
}

// Just after what a cast takes in, from its operand: operands with bit operators between.
expression_end :: (s: *Syntax, from: int) -> int {
    i := unary_end(s, from);
    while is_bit_operator(s, i) i = unary_end(s, i + 1);
    return i;
}

rule_float_ifx :: (t: *Translator, at: int) {
    s := t.syntax;
    arms := read_ifx(s, at);
    if !arms.second || arms.without_then || !is_plain_number(s, arms.first, arms.first_end) || !is_plain_number(s, arms.second, arms.end) return;
    if count_digits(s.tokens[arms.first_end - 1].text) >= 8 || count_digits(s.tokens[arms.end - 1].text) >= 8 return;   // a float64 there too
    edit(t, .FLOAT_IFX, s.tokens[arms.first].start, s.tokens[arms.first].start, "cast(float64) ");
    edit(t, .FLOAT_IFX, s.tokens[arms.second].start, s.tokens[arms.second].start, "cast(float64) ");
    changed(t, .FLOAT_IFX, at, "an ifx between numbers that becomes a float64, and is a float32 there first -> its numbers cast to float64");
}

rule_comparison :: (t: *Translator, at: int, comparison: Comparison) {
    if comparison == .FINE return;
    s := t.syntax;
    // The sign, from the first token of the left side.
    sign := at;
    while sign < s.tokens.count && !is_comparison(s, sign) sign = ifx opens_here(s, sign) then s.match[sign] + 1 else sign + 1;
    if sign >= s.tokens.count return;
    text := s.tokens[sign].text;
    same := has_equal_sides(s, sign);
    if comparison == {
        case .EQUAL_ALONE;
            if same problem(t, .REJECTED, .NAN_COMPARISON, sign, "if x == x is true for a NaN there, so it finds none: if !(x == x) does, and so does  x == x  as a value");
            else problem(t, .SOME_VALUES, .NAN_COMPARISON, sign, "if a == b is true there where one is a NaN. As a value it's right: same := a == b;");
        case .UNEQUAL_VALUE;
            if same return;   // rule_nan
            problem(t, .SOME_VALUES, .NAN_COMPARISON, sign, "a != b is false there where one is a NaN, unless it's the whole condition of an if: !(a == b) is right");
        case .ORDERED_VALUE;
            if is_guarded(s, at, sign) return;
            problem(t, .SOME_VALUES, .NAN_COMPARISON, sign, tprint("a % b is true there where one is a NaN, unless it's the whole condition of an if: x == x && x % b is right", text, text));
    }
}

is_comparison :: (s: *Syntax, i: int) -> bool { return is(s, i, "==") || is(s, i, "!=") || is(s, i, "<") || is(s, i, ">") || is(s, i, "<=") || is(s, i, ">="); }

has_equal_sides :: (s: *Syntax, sign: int) -> bool {
    from := operand_start(s, sign);
    to   := operand_end(s, sign);
    if to - sign - 1 != sign - from return false;
    for 0..sign-from-1 if s.tokens[from + it].text != s.tokens[sign + 1 + it].text return false;
    return true;
}

// Does an `x == x &&` stand before it, in the same row of `&&`, for an x that is in the comparison?
is_guarded :: (s: *Syntax, at: int, sign: int) -> bool {
    end := operand_end(s, sign);
    i := at - 1;
    while i > 0 {
        if opens_here(s, i) || is(s, i, ";") || is(s, i, ",") || is(s, i, "||") || is_keyword(s, i) return false;
        if is(s, i, "==") && has_equal_sides(s, i) {
            from := operand_start(s, i);
            count := i - from;
            for k: at..end-count {
                same := true;
                for 0..count-1 if s.tokens[k + it].text != s.tokens[from + it].text same = false;
                if same return true;
            }
        }
        i = ifx closes_here(s, i) then s.match[i] - 1 else i - 1;
    }
    return false;
}

rule_integer_constant :: (t: *Translator, at: int, constant: Integer_Constant) {
    s := t.syntax;
    for constant.members {
        // A constant with a type of its own gives it to the whole.
        seen, is_s64 := table_find(*t.all_facts.constants, it);
        if !seen || !is_s64 return;
    }
    if !constant.name || !table_find_pointer(*t.all_facts.settled, constant.name) return;
    key := place(s.tokens[at].line, s.tokens[at].column);
    type := constant.type;
    for t.facts.polymorphic if key >= it.from && key <= it.to type = "differs";
    if current_os(t) & (OS_WINDOWS | OS_LINUX | OS_MACOS) & ~constant.systems type = "differs";
    what := tprint("% as %, a constant that is an s64 there since a variable or a parameter has its type from it", constant.name, WHERE[constant.place]);
    if type == "differs" || !facts_are_complete(t) {
        problem(t, .UNDECIDED, .INTEGER_CONSTANT, at, tprint("%, in a polymorphic procedure, or not for every system: cast it", what));
        return;
    }
    known, value := constant_value(t.all_facts, constant.name);
    if !known || !fits_integer(value, type) {
        problem(t, .REJECTED, .INTEGER_CONSTANT, at, tprint("% where a % is wanted, which may not hold it", what, type));
        return;
    }
    edit(t, .INTEGER_CONSTANT, s.tokens[at].start, s.tokens[at].start, sprint("cast(%) ", type));
    changed(t, .INTEGER_CONSTANT, at, tprint("% where a % is wanted -> cast", what, type));
}

fits_integer :: (value: s64, type: string) -> bool {
    if type == {
        case "u8";  return value >= 0 && value <= 0xff;
        case "u16"; return value >= 0 && value <= 0xffff;
        case "u32"; return value >= 0 && value <= 0xffff_ffff;
        case "u64"; return value >= 0;
        case "s8";  return value >= -0x80 && value <= 0x7f;
        case "s16"; return value >= -0x8000 && value <= 0x7fff;
        case "s32"; return value >= -0x8000_0000 && value <= 0x7fff_ffff;
    }
    return false;
}

WHERE :: string.["an argument", "a result", "the value of a declaration", "the value assigned", "a member", "an operand", "a side of a comparison"];
