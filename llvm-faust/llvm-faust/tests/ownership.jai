// Who owns what: closing, ownership moving to a JIT or a link, null handles, and compile time.
#import "Basic";
#import "String";
#import "Extensions/Testing";
#import "llvm-faust";
C :: #import "llvm-faust/c";

Returns_S32 :: #type () -> s32 #c_call;

FORTY :: "define i32 @forty() {\n  ret i32 40\n}\n";
OTHER_FORTY :: "define i32 @forty() {\n  ret i32 -1\n}\n";
FORTY_TWO :: "declare i32 @forty()\ndefine i32 @forty_two() {\n  %x = call i32 @forty()\n  %y = add i32 %x, 2\n  ret i32 %y\n}\n";

has :: (haystack: string, needle: string) -> bool {
    return find_index_from_left(haystack, needle) >= 0;
}

// Runs `body`, in which a failed assert is noted rather than ending the test. Gives what the last one said.
last_assert_in :: (body: Code) -> string #expand {
    caught = "";
    new_context := context;
    new_context.assertion_failed = note_assert;
    push_context new_context {
        #insert body;
    }
    return caught;
}

caught: string;

note_assert :: (loc: Source_Code_Location, message: string) -> bool {
    caught = message;
    return false;
}

// ---- close -------------------------------------------------------------------------------------------------------

close_twice_is_safe_for_every_handle :: (t: *Test) {
    llvm_init_native_target();

    c := llvm_context_create();
    require(c != null);
    m := module_create(c, "m");
    require(m != null);
    b := builder_create(c);
    require(b != null);
    tm := llvm_target_machine_create();
    require(tm != null);
    jit := llvm_jit_create();
    require(jit.handle != null);

    close(*jit);
    expect(jit.handle == null && jit.llvm_context == null && jit.safe_context == null);
    close(*jit);

    close(*tm);
    expect(tm == null);
    close(*tm);

    close(*b);
    expect(b == null);
    close(*b);

    close(*m);
    expect(m == null);
    close(*m);

    close(*c);
    expect(c == null);
    close(*c);
} @test

close_on_zero_values_is_safe :: (t: *Test) {
    c: Llvm_Context;
    m: Llvm_Module;
    b: Llvm_Builder;
    tm: Llvm_Target_Machine;
    jit: Llvm_Jit;
    close(*c);
    close(*m);
    close(*b);
    close(*tm);
    close(*jit);
} @test

close_on_failed_results_is_safe :: (t: *Test) {
    c := llvm_context_create();
    defer close(*c);
    m, parse_error := parse_ir(c, "not IR");
    defer close(*m);
    expect(m == null && parse_error != "");

    llvm_init_native_target();
    tm, target_error := llvm_target_machine_create("not-a-real-target");
    defer close(*tm);
    expect(tm == null && target_error != "");
} @test

deferred_closes_run_in_creation_order_reversed :: (t: *Test) {
    // The usual shape: everything deferred, with the module and builder freed before the context that holds them.
    for 1..3 {
        c := llvm_context_create();
        defer close(*c);
        m := module_create(c, "m");
        defer close(*m);
        b := builder_create(c);
        defer close(*b);
        fn := add_function(m, "f", function_type(int_type(c, 32)));
        position_at_end(b, append_block(c, fn, "entry"));
        build_ret(b, const_int(int_type(c, 32), 1));
    }
} @test

closing_a_context_frees_its_modules :: (t: *Test) {
    // Why a module's close has to come first: the context takes the module with it, and a variable holding it would be stale from here on.
    c := llvm_context_create();
    expect(module_create(c, "m") != null);
    close(*c);
    expect(c == null);
} @test

jit_context_cannot_be_closed :: (t: *Test) {
    jit := llvm_jit_create();
    defer close(*jit);

    borrowed := jit.llvm_context;
    said := last_assert_in(#code close(*borrowed));
    expect(has(said, "belongs to a Llvm_Jit"), said);
    expect(borrowed == null);

    // The JIT is unharmed: it still builds, compiles and runs.
    m, error := parse_ir(jit.llvm_context, FORTY);
    expect_equal(error, "");
    expect_equal(jit_add_module(*jit, *m), "");
    forty := jit_lookup(*jit, "forty", Returns_S32);
    require(forty != null);
    expect_equal(forty(), 40);
} @test

// ---- Ownership moving to the JIT -----------------------------------------------------------------------------------

jit_takes_the_module_and_close_then_does_nothing :: (t: *Test) {
    jit := llvm_jit_create();
    defer close(*jit);
    m := parse_ir(jit.llvm_context, FORTY);
    defer close(*m); // would crash if the JIT's module were freed here
    require(m != null);

    expect_equal(jit_add_module(*jit, *m), "");
    expect(m == null);
    close(*m);

    forty := jit_lookup(*jit, "forty", Returns_S32);
    require(forty != null);
    expect_equal(forty(), 40);
} @test

jit_takes_the_module_when_adding_it_fails :: (t: *Test) {
    jit := llvm_jit_create();
    defer close(*jit);
    first := parse_ir(jit.llvm_context, FORTY);
    defer close(*first);
    second := parse_ir(jit.llvm_context, OTHER_FORTY);
    defer close(*second);

    expect_equal(jit_add_module(*jit, *first), "");
    error := jit_add_module(*jit, *second);
    expect(has(error, "forty"), error);
    expect(second == null);

    // The first definition still stands.
    forty := jit_lookup(*jit, "forty", Returns_S32);
    require(forty != null);
    expect_equal(forty(), 40);
} @test

jit_refuses_a_module_from_another_context_and_leaves_it_yours :: (t: *Test) {
    jit := llvm_jit_create();
    defer close(*jit);
    c := llvm_context_create();
    defer close(*c);
    m := parse_ir(c, FORTY);
    defer close(*m);
    require(m != null);

    expect(has(jit_add_module(*jit, *m), "jit.llvm_context"));
    expect(m != null);
    expect_equal(verify_module(m), ""); // still alive
} @test

closed_jit_refuses_and_leaves_the_module_yours :: (t: *Test) {
    c := llvm_context_create();
    defer close(*c);
    m := parse_ir(c, FORTY);
    defer close(*m);
    jit: Llvm_Jit;

    expect(has(jit_add_module(*jit, *m), "isn't open"));
    expect(m != null);

    fn, lookup_error := jit_lookup(*jit, "forty", Returns_S32);
    expect(fn == null && has(lookup_error, "isn't open"));
    _, address_error := jit_lookup_address(*jit, "forty");
    expect(has(address_error, "isn't open"));
    expect(has(jit_define_symbol(*jit, "x", cast(*void) *jit), "isn't open"));

    opened := llvm_jit_create();
    close(*opened);
    expect(has(jit_add_module(*opened, *m), "isn't open"));
    expect(m != null);
} @test

adding_the_same_module_twice_is_refused :: (t: *Test) {
    jit := llvm_jit_create();
    defer close(*jit);
    m := parse_ir(jit.llvm_context, FORTY);
    expect_equal(jit_add_module(*jit, *m), "");
    expect(has(jit_add_module(*jit, *m), "null"));
    empty: Llvm_Module;
    expect(has(jit_add_module(*jit, *empty), "null"));
} @test

define_symbol_refuses_null_and_duplicates :: (t: *Test) {
    jit := llvm_jit_create();
    defer close(*jit);
    expect(has(jit_define_symbol(*jit, "x", null), "null"));
    expect_equal(jit_define_symbol(*jit, "x", cast(*void) *jit), "");
    expect(jit_define_symbol(*jit, "x", cast(*void) *jit) != "");
} @test

// ---- Ownership moving in a link --------------------------------------------------------------------------------------

link_consumes_source_and_the_result_runs :: (t: *Test) {
    jit := llvm_jit_create();
    defer close(*jit);
    dest := parse_ir(jit.llvm_context, FORTY_TWO);
    defer close(*dest);
    source := parse_ir(jit.llvm_context, FORTY);
    defer close(*source); // would crash if the link had left this set
    require(dest != null && source != null);

    expect_equal(link_modules(dest, *source), "");
    expect(source == null);
    close(*source);
    expect(module_function(dest, "forty") != null);
    expect_equal(verify_module(dest), "");

    expect_equal(jit_add_module(*jit, *dest), "");
    forty_two := jit_lookup(*jit, "forty_two", Returns_S32);
    require(forty_two != null);
    expect_equal(forty_two(), 42);
} @test

link_failure_reports_why_and_still_consumes_source :: (t: *Test) {
    c := llvm_context_create();
    defer close(*c);
    dest := parse_ir(c, FORTY);
    defer close(*dest);
    source := parse_ir(c, OTHER_FORTY);
    defer close(*source);

    error := link_modules(dest, *source);
    expect(has(error, "forty") && has(error, "multiply defined"), error);
    expect(source == null);
} @test

link_refusals_leave_source_yours :: (t: *Test) {
    c := llvm_context_create();
    defer close(*c);
    other := llvm_context_create();
    defer close(*other);

    dest := parse_ir(c, FORTY);
    defer close(*dest);
    foreign_module := parse_ir(other, FORTY_TWO);
    defer close(*foreign_module);
    expect(has(link_modules(dest, *foreign_module), "different contexts"));
    expect(foreign_module != null);
    expect_equal(verify_module(foreign_module), "");

    same := dest;
    expect(has(link_modules(dest, *same), "itself"));
    expect(same == dest);
    expect_equal(verify_module(dest), "");

    empty: Llvm_Module;
    expect(has(link_modules(dest, *empty), "`source` is null"));
    source := parse_ir(c, FORTY_TWO);
    defer close(*source);
    no_dest: Llvm_Module;
    expect(has(link_modules(no_dest, *source), "`dest` is null"));
    expect(source != null);
} @test

link_puts_back_the_contexts_diagnostic_handler :: (t: *Test) {
    jit := llvm_jit_create();
    defer close(*jit);
    ctx := jit.llvm_context;
    a := parse_ir(ctx, FORTY);
    defer close(*a);
    b := parse_ir(ctx, OTHER_FORTY);
    defer close(*b);
    expect(link_modules(a, *b) != "");

    // The JIT's mark on its context survived, so it's still refused.
    said := last_assert_in(#code close(*ctx));
    expect(has(said, "belongs to a Llvm_Jit"), said);
} @test

// ---- Null handles ----------------------------------------------------------------------------------------------------

errors_name_null_handles :: (t: *Test) {
    c := llvm_context_create();
    defer close(*c);
    m := module_create(c, "m");
    llvm_init_native_target();
    tm := llvm_target_machine_create();
    defer close(*tm);
    live := module_create(c, "live");
    defer close(*live);
    close(*m);

    expect(has(verify_module(m), "llvm-faust.verify_module"));
    expect(has(optimize(m), "llvm-faust.optimize"));
    expect(has(emit_object_file(tm, m, "x.o"), "llvm-faust.emit_object_file"));
    _, emit_error := emit_to_memory(tm, m);
    expect(has(emit_error, "llvm-faust.emit_to_memory"));

    no_tm: Llvm_Target_Machine;
    expect(has(emit_object_file(no_tm, live, "x.o"), "target machine"));
    _, tm_error := emit_to_memory(no_tm, live);
    expect(has(tm_error, "target machine"));

    no_context: Llvm_Context;
    parsed, parse_error := parse_ir(no_context, FORTY);
    defer close(*parsed);
    expect(parsed == null && has(parse_error, "llvm-faust.parse_ir"));
} @test

use_after_close_asserts_and_does_nothing :: (t: *Test) {
    c: Llvm_Context;
    m: Llvm_Module;
    b: Llvm_Builder;
    fn: Llvm_Value;
    type: Llvm_Type;

    expect(has(last_assert_in(#code expect(module_create(c, "m") == null)), "llvm-faust.module_create"));
    expect(has(last_assert_in(#code expect(builder_create(c) == null)), "llvm-faust.builder_create"));
    expect(has(last_assert_in(#code expect(int_type(c, 32) == null)), "llvm-faust.int_type"));
    expect(has(last_assert_in(#code expect(print_ir(m) == "")), "llvm-faust.print_ir"));
    expect(has(last_assert_in(#code expect(module_function(m, "f") == null)), "llvm-faust.module_function"));
    expect(has(last_assert_in(#code expect(add_function(m, "f", type) == null)), "llvm-faust.add_function"));
    expect(has(last_assert_in(#code expect(write_bitcode(m).count == 0)), "llvm-faust.write_bitcode"));
    expect(has(last_assert_in(#code expect(build_ret(b) == null)), "llvm-faust.build_ret"));
    expect(has(last_assert_in(#code expect(build_add(b, fn, fn) == null)), "llvm-faust.build_add"));
    expect(has(last_assert_in(#code expect(function_param(fn, 0) == null)), "llvm-faust.function_param"));
    expect(has(last_assert_in(#code expect(const_int(type, 1) == null)), "llvm-faust.const_int"));
    expect(has(last_assert_in(#code position_at_end(b, null)), "llvm-faust.position_at_end"));
    expect(has(last_assert_in(#code set_name(fn, "x")), "llvm-faust.set_name"));
} @test

wrong_arguments_assert_rather_than_crash :: (t: *Test) {
    c := llvm_context_create();
    defer close(*c);
    m := module_create(c, "m");
    defer close(*m);
    b := builder_create(c);
    defer close(*b);
    i32 := int_type(c, 32);
    fn := add_function(m, "f", function_type(i32, .[i32]));
    not_fn := const_int(i32, 1);
    null_type: Llvm_Type;
    null_value: Llvm_Value;

    expect_equal(function_param_count(fn), 1);
    expect(function_param(fn, 0) != null);
    expect(has(last_assert_in(#code expect(function_param(fn, 1) == null)), "outside this function's 1 parameters"));
    expect(has(last_assert_in(#code expect(function_param(fn, -1) == null)), "outside"));
    expect(has(last_assert_in(#code expect(function_param(not_fn, 0) == null)), "isn't a function"));
    expect(has(last_assert_in(#code expect(append_block(c, not_fn) == null)), "isn't a function"));
    expect(has(last_assert_in(#code expect(int_type(c, 0) == null)), "bits"));
    expect(has(last_assert_in(#code expect(function_type(i32, .[null_type]) == null)), "item 0"));

    position_at_end(b, append_block(c, fn, "entry"));
    expect(has(last_assert_in(#code expect(build_call(b, not_fn) == null)), "isn't a function"));
    expect(has(last_assert_in(#code expect(build_call(b, fn, .[null_value]) == null)), "item 0"));
} @test

global_string_needs_a_positioned_builder :: (t: *Test) {
    c := llvm_context_create();
    defer close(*c);
    m := module_create(c, "m");
    defer close(*m);
    b := builder_create(c);
    defer close(*b);
    expect(has(last_assert_in(#code expect(build_global_string(b, "hi") == null)), "position the builder"));

    fn := add_function(m, "f", function_type(void_type(c)));
    position_at_end(b, append_block(c, fn, "entry"));
    expect(build_global_string(b, "hi") != null);
    build_ret(b);
    expect(has(print_ir(m), "c\"hi\\00\""));
    expect_equal(verify_module(m), "");
} @test

// ---- Memory ----------------------------------------------------------------------------------------------------------

returned_data_comes_from_context_allocator :: (t: *Test) {
    Counts :: struct {
        allocs: int;
        frees: int;
    }
    counting :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
        counts := cast(*Counts) data;
        if mode == .ALLOCATE counts.allocs += 1;
        if mode == .FREE counts.frees += 1;
        return context.default_allocator.proc(mode, size, old_size, old_memory, context.default_allocator.data);
    }
    llvm_init_native_target();
    tm := llvm_target_machine_create();
    defer close(*tm);
    c := llvm_context_create();
    defer close(*c);
    m := parse_ir(c, FORTY);
    defer close(*m);
    configure_module(m, tm);

    counts: Counts;
    mine := Allocator.{ counting, *counts };

    bitcode := write_bitcode(m,, mine);
    expect_equal(counts.allocs, 1);
    expect(bitcode.count > 4);

    object := emit_to_memory(tm, m,, mine);
    expect_equal(counts.allocs, 2);

    symbols := object_symbols(object,, mine);
    expect_equal(counts.allocs, 3); // one block, freed in one go
    found := false;
    for symbols if it == "forty" || it == "_forty" found = true;
    expect(found);

    push_allocator(mine);
    array_free(bitcode);
    array_free(object);
    array_free(symbols);
    expect_equal(counts.frees, 3);
} @test

temp_works_for_returned_data :: (t: *Test) {
    c := llvm_context_create();
    defer close(*c);
    m := parse_ir(c, FORTY);
    defer close(*m);
    bitcode := write_bitcode(m,, temp);
    back := parse_ir(c, cast(string) bitcode);
    defer close(*back);
    expect(module_function(back, "forty") != null);
} @test

object_symbols_of_rubbish_is_an_error :: (t: *Test) {
    symbols, error := object_symbols(cast([] u8) "not an object");
    expect(symbols.count == 0 && error != "");
    _, empty_error := object_symbols(.[]);
    expect(empty_error != "");
} @test

// ---- Names and the raw API --------------------------------------------------------------------------------------------

raw_api_takes_the_wrappers_handles :: (t: *Test) {
    c := llvm_context_create();
    defer close(*c);
    m := module_create(c, "named");
    defer close(*m);
    count: u64;
    name := C.GetModuleIdentifier(m, *count);
    expect_equal(to_string(name, cast(s64) count), "named");
    expect(C.GetModuleContext(m) == c);
} @test

enums_match_the_headers :: (t: *Test) {
    same :: (a: $A, b: $B) -> bool {
        return cast(u32) a == cast(u32) b;
    }

    expect(same(Llvm_Linkage.EXTERNAL, C.Linkage.ExternalLinkage) && same(Llvm_Linkage.AVAILABLE_EXTERNALLY, C.Linkage.AvailableExternallyLinkage));
    expect(same(Llvm_Linkage.LINK_ONCE_ANY, C.Linkage.LinkOnceAnyLinkage) && same(Llvm_Linkage.LINK_ONCE_ODR, C.Linkage.LinkOnceODRLinkage));
    expect(same(Llvm_Linkage.LINK_ONCE_ODR_AUTO_HIDE, C.Linkage.LinkOnceODRAutoHideLinkage) && same(Llvm_Linkage.WEAK_ANY, C.Linkage.WeakAnyLinkage));
    expect(same(Llvm_Linkage.WEAK_ODR, C.Linkage.WeakODRLinkage) && same(Llvm_Linkage.APPENDING, C.Linkage.AppendingLinkage));
    expect(same(Llvm_Linkage.INTERNAL, C.Linkage.InternalLinkage) && same(Llvm_Linkage.PRIVATE, C.Linkage.PrivateLinkage));
    expect(same(Llvm_Linkage.DLL_IMPORT, C.Linkage.DLLImportLinkage) && same(Llvm_Linkage.DLL_EXPORT, C.Linkage.DLLExportLinkage));
    expect(same(Llvm_Linkage.EXTERNAL_WEAK, C.Linkage.ExternalWeakLinkage) && same(Llvm_Linkage.GHOST, C.Linkage.GhostLinkage));
    expect(same(Llvm_Linkage.COMMON, C.Linkage.CommonLinkage) && same(Llvm_Linkage.LINKER_PRIVATE, C.Linkage.LinkerPrivateLinkage));
    expect(same(Llvm_Linkage.LINKER_PRIVATE_WEAK, C.Linkage.LinkerPrivateWeakLinkage));

    expect(same(Llvm_Int_Predicate.EQ, C.IntPredicate.IntEQ) && same(Llvm_Int_Predicate.NE, C.IntPredicate.IntNE));
    expect(same(Llvm_Int_Predicate.UGT, C.IntPredicate.IntUGT) && same(Llvm_Int_Predicate.UGE, C.IntPredicate.IntUGE));
    expect(same(Llvm_Int_Predicate.ULT, C.IntPredicate.IntULT) && same(Llvm_Int_Predicate.ULE, C.IntPredicate.IntULE));
    expect(same(Llvm_Int_Predicate.SGT, C.IntPredicate.IntSGT) && same(Llvm_Int_Predicate.SGE, C.IntPredicate.IntSGE));
    expect(same(Llvm_Int_Predicate.SLT, C.IntPredicate.IntSLT) && same(Llvm_Int_Predicate.SLE, C.IntPredicate.IntSLE));

    expect(same(Llvm_Real_Predicate.FALSE, C.RealPredicate.RealPredicateFalse) && same(Llvm_Real_Predicate.OEQ, C.RealPredicate.RealOEQ));
    expect(same(Llvm_Real_Predicate.OGT, C.RealPredicate.RealOGT) && same(Llvm_Real_Predicate.OGE, C.RealPredicate.RealOGE));
    expect(same(Llvm_Real_Predicate.OLT, C.RealPredicate.RealOLT) && same(Llvm_Real_Predicate.OLE, C.RealPredicate.RealOLE));
    expect(same(Llvm_Real_Predicate.ONE, C.RealPredicate.RealONE) && same(Llvm_Real_Predicate.ORD, C.RealPredicate.RealORD));
    expect(same(Llvm_Real_Predicate.UNO, C.RealPredicate.RealUNO) && same(Llvm_Real_Predicate.UEQ, C.RealPredicate.RealUEQ));
    expect(same(Llvm_Real_Predicate.UGT, C.RealPredicate.RealUGT) && same(Llvm_Real_Predicate.UGE, C.RealPredicate.RealUGE));
    expect(same(Llvm_Real_Predicate.ULT, C.RealPredicate.RealULT) && same(Llvm_Real_Predicate.ULE, C.RealPredicate.RealULE));
    expect(same(Llvm_Real_Predicate.UNE, C.RealPredicate.RealUNE) && same(Llvm_Real_Predicate.TRUE, C.RealPredicate.RealPredicateTrue));

    expect(same(Llvm_Code_Gen_Opt.NONE, C.CodeGenOptLevel.CodeGenLevelNone) && same(Llvm_Code_Gen_Opt.LESS, C.CodeGenOptLevel.CodeGenLevelLess));
    expect(same(Llvm_Code_Gen_Opt.DEFAULT, C.CodeGenOptLevel.CodeGenLevelDefault) && same(Llvm_Code_Gen_Opt.AGGRESSIVE, C.CodeGenOptLevel.CodeGenLevelAggressive));

    expect(same(Llvm_Reloc_Mode.DEFAULT, C.RelocMode.RelocDefault) && same(Llvm_Reloc_Mode.STATIC, C.RelocMode.RelocStatic));
    expect(same(Llvm_Reloc_Mode.PIC, C.RelocMode.RelocPIC) && same(Llvm_Reloc_Mode.DYNAMIC_NO_PIC, C.RelocMode.RelocDynamicNoPic));
    expect(same(Llvm_Reloc_Mode.ROPI, C.RelocMode.RelocROPI) && same(Llvm_Reloc_Mode.RWPI, C.RelocMode.RelocRWPI));
    expect(same(Llvm_Reloc_Mode.ROPI_RWPI, C.RelocMode.RelocROPI_RWPI));

    expect(same(Llvm_Code_Model.DEFAULT, C.CodeModel.CodeModelDefault) && same(Llvm_Code_Model.JIT_DEFAULT, C.CodeModel.CodeModelJITDefault));
    expect(same(Llvm_Code_Model.TINY, C.CodeModel.CodeModelTiny) && same(Llvm_Code_Model.SMALL, C.CodeModel.CodeModelSmall));
    expect(same(Llvm_Code_Model.KERNEL, C.CodeModel.CodeModelKernel) && same(Llvm_Code_Model.MEDIUM, C.CodeModel.CodeModelMedium));
    expect(same(Llvm_Code_Model.LARGE, C.CodeModel.CodeModelLarge));
} @test

enums_reach_llvm :: (t: *Test) {
    c := llvm_context_create();
    defer close(*c);
    m := module_create(c, "m");
    defer close(*m);
    b := builder_create(c);
    defer close(*b);
    i32 := int_type(c, 32);
    f64 := double_type(c);
    fn := add_function(m, "f", function_type(i32, .[i32, f64]));
    set_linkage(fn, .INTERNAL);
    position_at_end(b, append_block(c, fn, "entry"));
    build_icmp(b, .ULT, function_param(fn, 0), const_int(i32, 1), "less");
    build_fcmp(b, .UNE, function_param(fn, 1), const_real(f64, 1.0), "unequal");
    build_ret(b, function_param(fn, 0));
    ir := print_ir(m);
    expect(has(ir, "define internal i32 @f"), ir);
    expect(has(ir, "icmp ult"), ir);
    expect(has(ir, "fcmp une"), ir);

    llvm_init_native_target();
    tm, error := llvm_target_machine_create(opt = .NONE, reloc = .STATIC, code_model = .SMALL);
    defer close(*tm);
    expect_equal(error, "");
} @test

// ---- Compile time ------------------------------------------------------------------------------------------------------

// A plain `#run` of these stops the build with the same message. Here the assert is caught, to see it and go on.
compile_time_use_says_why_it_cannot_work :: (t: *Test) {
    expect(at_compile_time());

    jit: Llvm_Jit;
    error: string;
    said := last_assert_in(#code {
        jit, error = llvm_jit_create();
    });
    expect(has(said, "llvm_jit_create") && has(said, "can't run at compile time"), said);
    expect(jit.handle == null && has(error, "can't run at compile time"), error);

    major: int;
    said = last_assert_in(#code {
        major = llvm_version();
    });
    expect(has(said, "llvm_version") && has(said, "can't run at compile time"), said);
    expect_equal(major, 0);

    c: Llvm_Context;
    said = last_assert_in(#code {
        c = llvm_context_create();
    });
    expect(has(said, "llvm_context_create") && has(said, "can't run at compile time"), said);
    expect(c == null);

    said = last_assert_in(#code llvm_init_native_target());
    expect(has(said, "can't run at compile time"), said);
    said = last_assert_in(#code llvm_init_all_targets());
    expect(has(said, "can't run at compile time"), said);
    said = last_assert_in(#code {
        host := llvm_host_triple();
    });
    expect(has(said, "can't run at compile time"), said);
    tm: Llvm_Target_Machine;
    said = last_assert_in(#code {
        tm, error = llvm_target_machine_create();
    });
    expect(tm == null && has(error, "can't run at compile time"), error);
} @test @compile_time

not_refused_at_run_time :: (t: *Test) {
    expect(!at_compile_time());
    major := llvm_version();
    expect_equal(major, 23);
} @test
