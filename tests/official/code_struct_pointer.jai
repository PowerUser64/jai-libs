// Question: code_struct_parameter with `for_expansion :: (e: *$E/Each, ...)`. There the struct by value, with its parameters as `$where`, was refused: "Type wanted: Each(...); type given: *Each(...)".
#import "Basic";
#import "Compiler";

ID :: "code_struct_pointer";

number_in :: (code: Code) -> int {
    node := compiler_get_nodes(code);
    while node && node.kind == .DIRECTIVE_CODE node = (cast(*Code_Directive_Code) node).expression;
    return (cast(*Code_Literal) node)._s64;
}

Each :: struct(where: Code, call: Code) { limit: int; }

each :: (limit: int, $where: Code, $call := #caller_code) -> Each(where, call) {
    out: Each(where, call);
    out.limit = limit;
    return out;
}

for_expansion :: (e: *$E/Each, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    MULTIPLE_OF :: #run number_in(E.where);
    it_index := -1;
    for number: 1..e.limit {
        it := number;
        if number % MULTIPLE_OF continue;
        it_index += 1;
        #scope_bind(iterators)(it_index, it);
        #insert,scope(body_scope) body;
    }
}

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    sum := 0;
    for each(10, #code 3) sum = sum * 10 + it;
    if sum == 369 print("PASS %\n", ID); else print("FAIL %: %\n", ID, sum);
}
