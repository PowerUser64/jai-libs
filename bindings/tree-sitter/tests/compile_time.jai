// tree-sitter inside `#run`, where a shared build sits next to the archive. There's one on linux-x64 only, with the
// runtime and the JSON and C grammars.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "tree-sitter";

#scope_file
#import "File_Utilities";

HAS_SHARED :: #run file_exists(tprint("%../lib/linux-x64/libtree-sitter.so", #filepath));
#scope_export

#if OS == .LINUX && CPU == .X64 && HAS_SHARED {
    // A metaprogram's view of some C: every function a header declares, found while compiling.
    HEADER :: "int add(int a, int b);\nvoid reset(void);\nstatic int hidden;\n";
    DECLARED :: #run declared_functions(HEADER);
    SEXP :: #run json_sexp("{\"compile\": [\"time\"]}");

    declared_functions :: (source: string) -> string {
        tree, error := parse(language(.C), source);
        defer close(*tree);
        assert(error.kind == .NONE);
        query, query_error := compile_query(language(.C), "(declaration declarator: (function_declarator declarator: (identifier) @name))");
        defer close(*query);
        assert(query_error.kind == .NONE);
        names: [..] string;
        defer array_free(names);
        for captures(*query, root_node(*tree)) array_add(*names, text(it.node));
        return join(..names, ",");
    }

    json_sexp :: (source: string) -> string {
        tree := parse(language(.JSON), source);
        defer close(*tree);
        return to_sexp(*tree);
    }

    parses_at_compile_time :: (t: *Test) {
        expect_equal(DECLARED, "add,reset");
        expect_equal(SEXP, "(document (object (pair key: (string (string_content)) value: (array (string (string_content))))))");
        // The same work at run time, from the archive, agrees.
        at_run_time := declared_functions(HEADER);
        defer free(at_run_time);
        expect_equal(at_run_time, DECLARED);
    } @test
} else {
    parses_at_compile_time :: (t: *Test) {
        skip(t, "no lib/linux-x64/libtree-sitter.so, or not on linux-x64");
    } @test
}
