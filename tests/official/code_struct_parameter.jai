// Question: may a struct have `where: Code` as a parameter, so that a for_expansion over it can work with it while compiling? That's `for each(db, User, #code it.age > 3)`.
#import "Basic";
#import "Compiler";

ID :: "code_struct_parameter";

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

for_expansion :: (e: Each($where, $call), body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    MULTIPLE_OF :: #run number_in(where);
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
