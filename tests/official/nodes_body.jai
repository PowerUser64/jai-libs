// Question: in a for_expansion, does `#run f(body)` see the loop's statements through compiler_get_nodes' second result, with names resolved to
// their declarations and types? The ORM's `for transaction` looks there for writes whose error nobody reads.
#import "Basic";
#import "Compiler";

ID :: "nodes_body";

Once :: struct { x: int; }

look :: (body: Code) -> string {
    root, nodes := compiler_get_nodes(body);
    calls, resolved, typed := 0;
    for nodes {
        if it.kind == .PROCEDURE_CALL {
            call := cast(*Code_Procedure_Call) it;
            calls += 1;
            if call.procedure_expression.kind == .IDENT && (cast(*Code_Ident) call.procedure_expression).name != "write" calls += 100;
        }
        if it.kind == .IDENT && (cast(*Code_Ident) it).name == "failure" {
            if (cast(*Code_Ident) it).resolved_declaration resolved += 1;
            if it.type typed += 1;
        }
    }
    return tprint("% nodes: % call, % uses of a local with a declaration, % with a type", ifx nodes.count > 5 then "some" else "few", calls, resolved, typed);
}

for_expansion :: (once: Once, body: Code, flags: For_Flags) #expand {
    TEXT :: #run look(body);
    seen = TEXT;
    `it := once.x;
    `it_index := 0;
    #insert body;
}

seen: string;
seen_failures: int;
write :: (x: int) -> int { return x; }

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    once: Once;
    for once {
        failure := write(it);
        if failure seen_failures += failure;
    }
    print("INFO %: %\n", ID, seen);
}
