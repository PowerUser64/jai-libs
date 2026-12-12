// Builds and runs every probe in this folder with the compiler that is compiling this file, one compiler process per
// probe, and prints one line per probe. Everything happens at compile time; no executable is written for this file.
//
//     jai run_all.jai                       every probe (official compiler; Jacket: jaic run_all.jai)
//     jai run_all.jai - verbose             also print the compiler's messages for probes that didn't produce a line,
//                                           whose compile failed, or that printed FAIL
//     jai run_all.jai - ws_build note_text  only these probes (verbose can be added too)
//
// The report holds only what our own probes print, plus exit codes. See README.md.

#import "Basic";
#import "Compiler";
#import "Process";
#import "System";
#import "File";
#import "File_Utilities";

COMPILE_TIMEOUT_MS :: 300_000;  // ct_limit runs for up to 30 s at compile time
RUN_TIMEOUT_MS     :: 60_000;

Probe :: struct {
    id: string;
    extra: [] string;  // flags for the compiler, then "-" and the metaprogram's words
}

probes: [..] Probe;

add :: (id: string, extra: ..string) {
    probe: Probe;
    probe.id = id;
    probe.extra = array_copy(extra);
    array_add(*probes, probe);
}

list_probes :: (here: string) {
    modules := tprint("%helpers/modules", here);
    // Questions the compatibility page leaves UNKNOWN.
    add("ws_fail_exit");
    add("ctcl_contents", "-", "alpha", "beta");
    add("system_library_link_always");
    add("string_cr");
    add("note_text");
    add("env_getenv");
    add("env_getenv_run");
    add("ct_args_run", "-", "alpha", "beta");
    add("ct_limit");
    add("jai_lexer_fields");
    // Round 2: Jai_Lexer one name at a time.
    add("lexer_import");
    add("lexer_type");
    add("lexer_set_input");
    add("lexer_peek");
    add("lexer_eat");
    add("lexer_token_ident");
    add("lexer_token_string");
    add("lexer_token_end");
    add("lexer_token_hash");
    add("lexer_ident_value");
    add("lexer_string_value");
    add("lexer_reported_error");
    add("curl_module");
    add("is_cross_compiling");
    // What BUILD_PLAN.md depends on.
    add("dash_args", "-", "alpha", "beta");
    add("exe_path_run");
    add("do_output_false");
    add("ws_build");
    add("ws_no_output");
    add("test_discovery");
    add("copy_fields");
    add("buildcpp");
    add("library_system_link_always");
    // Round 2: the library's name ("m" or "libm") apart from the directive and link_always (Linux only).
    add("link_lib_system_m");
    add("link_lib_system_libm");
    add("link_lib_system_always_libm");
    add("link_lib_system_always_libm_run");
    add("link_sys_lib_m");
    add("link_sys_lib_libm");
    add("link_sys_lib_always_libm");
    add("add_context");
    add("module_parameters", "-import_dir", modules);
    add("foreign_libc_run");
    add("run_command_run");
    add("write_file_run");
    add("stdlib_modules");
    // Round 3: import and file messages, for the import check (BUILD_PLAN.md).
    add("ws_import_messages");
    add("ws_import_if_branch");
    add("ws_import_failed_compile");
    // Round 4: library names (Linux; libobjc on macOS) and keyword arguments to standard-library procedures.
    add("libname_pthread_library_system");
    add("libname_pthread_library_system_always");
    add("libname_pthread_system_library");
    add("libname_pthread_system_library_always");
    add("libname_dl_library_system");
    add("libname_dl_library_system_always");
    add("libname_dl_system_library");
    add("libname_dl_system_library_always");
    add("libname_rt_library_system");
    add("libname_rt_library_system_always");
    add("libname_rt_system_library");
    add("libname_rt_system_library_always");
    add("libname_cxx_library_system");
    add("libname_cxx_library_system_always");
    add("libname_cxx_system_library");
    add("libname_cxx_system_library_always");
    add("libname_iconv_library_system");
    add("libname_iconv_library_system_always");
    add("libname_iconv_system_library");
    add("libname_iconv_system_library_always");
    add("libname_objc_library_system");
    add("libname_objc_library_system_always");
    add("libname_objc_system_library");
    add("libname_objc_system_library_always");
    add("kw_make_directory_if_it_does_not_exist_recursive");
    add("kw_formatFloat_trailing_width");
    add("kw_formatFloat_mode");
    add("kw_formatFloat_zero_removal");
    add("kw_formatFloat_width");
    add("kw_run_command_capture_and_return_output");
    add("kw_run_command_working_directory");
    add("kw_run_command_timeout_ms");
    add("kw_formatInt_minimum_digits");
    add("kw_formatInt_base");
    add("kw_formatInt_padding");
    add("kw_read_entire_file_log_errors");
    add("kw_assert_loc");
    add("kw_print_to_standard_error");
    add("kw_write_string_to_standard_error");
    add("kw_visit_files_visit_directories");
    add("kw_visit_files_follow_directory_symlinks");
    add("kw_visit_files_recursive");
    add("kw_visit_files_visit_files");
    add("kw_compiler_report_mode");
    add("kw_file_open_for_writing");
    add("kw_array_resize_initialize");
    add("kw_create_process_working_directory");
    add("kw_create_process_capture_and_return_output");
    add("kw_file_list_recursive");
    add("kw_join_separator");
    add("kw_New_initialized");
    add("kw_copy_string_allocator");
    add("kw_thread_init_name");
    // Round 5: New, exit codes, the build prototype's commands one at a time, and what the build rewrite still relies on.
    add("new_plain");
    add("new_positional_false");
    add("new_array_of_one");
    add("run_exit_3");
    add("run_exit_after_output");
    add("meta_list");
    add("meta_imports");
    add("meta_test");
    add("meta_test_broken");
    add("meta_leftovers");
    add("run_timeout");
    add("run_signal");
    add("run_large_output");
    add("run_setenv");
    add("run_lock_calls");
    add("run_file_move");
    add("name_delete_directory_tree");
    add("header_note_args");
    add("ws_optimized");
    add("library_no_dll");
    // Round 6: output before exit, asked again, and what library modules rely on.
    add("exit_print");
    add("exit_program_print");
    add("exit_many_lines");
    add("static_if_two_names");
    add("exists_builtin");
    add("atomics_message_passing");
    add("atomics_store_buffering");
    add("insert_scope_call_string");
    add("insert_scope_call_exists");
    add("import_in_procedure");
    add("exported_data_symbol");
    // Round 6 too: what a build that starts no compiler relies on.
    add("ws_fail_exit_0");
    add("ws_report_fails");
    add("ws_nested");
    add("ws_child_exit");
    add("ws_unused_constant");
    add("ws_memory");
    add("ws_shared_state");
    add("run_rmdir");
    add("meta_inproc");
    // Round 7: what round 6 left open.
    add("ws_intermediate_path");
    add("insert_scope_call_semicolon");
    add("insert_scope_call_semicolon_parens");
    add("insert_scope_call_parens_inside");
    add("insert_scope_call_statement");
    add("insert_scope_call_direct");
    add("insert_scope_call_scope_caller");
    add("insert_scope_exists_semicolon");
    add("insert_scope_exists_constant");
    add("insert_scope_exists_whole_if");
    add("exported_struct_variable");
    add("exported_struct_constant");
    add("exported_struct_filled_at_start");
    add("header_file_by_load");
    add("header_file_by_location");
    add("type_from_type_info");
    add("print_percent");
    // Round 8: is NaN unequal to itself?
    add("nan_by_ifx");
    add("nan_compared_in_run_float32");
    add("nan_compared_in_run_float64");
    add("nan_constant_float32");
    add("nan_constant_float64");
    add("nan_constant_from_bits_float32");
    add("nan_constant_from_bits_float64");
    add("nan_from_bits_float32");
    add("nan_from_bits_float64");
    add("nan_from_division_float32");
    add("nan_from_division_float64");
    // Round 9: comparisons with a NaN as conditions.
    add("nan_condition_and_or");
    add("nan_condition_if");
    add("nan_condition_ifx_while");
    add("nan_condition_not");
    // Round 11: how exact Math's procedures are, and what type and value float constants have.
    add("math_acos_float32");
    add("math_acos_float64");
    add("math_asin_float32");
    add("math_asin_float64");
    add("math_atan2_float32");
    add("math_atan2_float64");
    add("math_atan_float32");
    add("math_atan_float64");
    add("math_cos_float32");
    add("math_cos_float64");
    add("math_exp_float32");
    add("math_exp_float64");
    add("math_float32_constants");
    add("math_literals");
    add("math_literals_ifx");
    add("math_literals_fraction");
    add("math_literals_values");
    add("math_log_float32");
    add("math_log_float64");
    add("math_pow_float32");
    add("math_pow_float64");
    add("math_sin_float32");
    add("math_sin_float64");
    add("math_sqrt_float32");
    add("math_sqrt_float64");
    add("math_tan_float32");
    add("math_tan_float64");
    // Patterns the repository uses a lot.
    add("os_cpu");
    add("load_relative");
    add("import_file");
    add("import_dir");
    add("insert_code");
    add("caller_location");
    add("bake_arguments");
    add("context_comma_comma");
    add("type_distinct");
    add("type_info_members");
    add("c_call_callback");
    add("atomics_add_cas");
    add("atomics_load_store");
    add("atomics_read_write");
    add("atomics_exchange");
    add("file_mkdir_recursive");
    add("file_read_log_errors");
    add("file_open_for_writing");
    add("file_visit_names");
    // Round 2: claimed differences between Jacket and the official compiler (README, "Claimed differences").
    add("diff_assert_parens_jacket_form");
    add("diff_assert_parens_official_form");
    add("diff_assert_message_jacket_form");
    add("diff_assert_message_official_form");
    add("diff_return_forward_jacket_form");
    add("diff_return_forward_official_form");
    add("diff_modify_single_jacket_form");
    add("diff_modify_single_official_form");
    add("diff_modify_single_jacket_form_reject");
    add("diff_modify_single_official_form_reject");
    add("diff_modify_multi_jacket_form");
    add("diff_modify_multi_official_form");
    add("diff_modify_multi_jacket_form_reject");
    add("diff_modify_multi_official_form_reject");
    add("diff_c_call_any_jacket_form");
    add("diff_c_call_any_official_form");
    add("diff_c_call_any_foreign_form");
    add("diff_c_call_any_spread_form");
    add("diff_align_proc_field_jacket_form");
    add("diff_align_proc_field_official_form");
    add("diff_scope_file_expand_jacket_form");
    add("diff_scope_file_expand_official_form");
    add("diff_scope_file_for_expansion_jacket_form");
    add("diff_scope_file_for_expansion_official_form");
    add("diff_file_scope_block_jacket_form");
    add("diff_file_scope_block_official_form");
    add("diff_file_scope_if_jacket_form");
    add("diff_file_scope_if_official_form");
    add("diff_typed_colon_equals_jacket_form");
    add("diff_typed_colon_equals_official_form");
    add("diff_deref_star_jacket_form");
    add("diff_deref_dot_star_official_form");
    add("diff_deref_index_official_form");
    add("diff_constant_nonconstant_jacket_form");
    add("diff_constant_nonconstant_official_form");
    add("diff_elsewhere_data");
    add("diff_module_params_if_jacket_form", "-import_dir", modules);
    add("diff_module_params_if_official_form", "-import_dir", modules);
    add("diff_math_abs_jacket_form");
    add("diff_math_abs_official_form");
    add("diff_math_max_jacket_form");
    add("diff_math_max_official_form");
    add("diff_math_clamp_jacket_form");
    add("diff_math_clamp_official_form");
    add("diff_math_exp_jacket_form");
    add("diff_math_exp_official_form");
    add("diff_new_array_jacket_form");
    add("diff_new_array_official_form");
    // Round 10: what the new build (build_new.jai) depends on.
    add("run_parallel");
    add("run_openat");
    add("header_filename");
    add("thread_run_command");
    add("ws_output_to_open_folder");
    add("run_links");
    add("process_group");
    add("tracking_allocator");
    add("return_invoker_nested");
    // Round 11: comparisons with a NaN, a form each.
    add("nan_form_equal");
    add("nan_form_not_equal");
    add("nan_form_not_of_equal");
    add("nan_form_itself");
    add("nan_form_not_itself");
    add("nan_form_guarded");
    add("nan_form_not_guarded");
    add("nan_form_less");
    add("nan_is_number_optimized");
    // Round 11: what sqlite, its ORM and the ORM's JSON code rely on. The nodes_* and code_* ones are about filters, `#code it.age > 3`.
    add("import_dir_in_module", "-import_dir", modules);
    add("note_on_struct_options");
    add("note_quoted_text");
    add("constant_array_indexed");
    add("inserted_hex_escape");
    add("initializer_in_run");
    add("u64_arithmetic");
    add("type_info_union");
    add("type_info_enum_internal");
    add("poly_kind_from_run");
    add("poly_local_struct");
    add("poly_recursive_insert");
    add("vector3_members");
    add("nodes_members");
    add("nodes_filter");
    add("nodes_text");
    add("nodes_caller");
    add("nodes_body");
    add("code_default_constant");
    add("code_struct_parameter");
    add("report_at_place");
    add("constant_procedure_minus_one");
    add("temporary_storage_of_its_own");
    add("nodes_subscript");
    add("table_api");
    add("table_type_info");
    add("polymorph_alias");
    add("constant_too_large");
    // Round 11: what uniform relies on.
    add("cast_before_shift");
    add("custom_allocator_modes");
    // Round 11: an enum's members joined as numbers, a form each, as a refused one doesn't compile.
    add("joined_flags_declared");
    add("joined_flags_returned");
    add("joined_flags_two_added");
    add("joined_flags_three_added");
    add("joined_flags_one_at_a_time");
    add("joined_flags_in_parentheses");
    add("cast_reach");
    add("xgetbv_pinned_xsave");
    add("xgetbv_pinned");
    add("xgetbv_declared");
    add("lowest_s64_subtracted");
    add("lowest_s64_from_bits");
    add("cast_force_float");
    add("defer_scope_caller");
    add("defer_backtick");
    add("enum_sizes");
    // Round 11 too: the new build's test runner, as it is.
    add("test_runner_process");
}

#run run_all();

run_all :: () {
    set_build_options_dc(.{do_output = false});

    here := #filepath;
    if here.count && here[here.count-1] != #char "/" && here[here.count-1] != #char "\\" here = tprint("%/", here);
    list_probes(here);

    // The words after a lone "-" (Jacket passes only those; the official list may start with the file name and "-").
    all := get_build_options().compile_time_command_line;
    words := all;
    for all if it == "-" { words = array_view(all, it_index + 1); break; }
    verbose := false;
    wanted: [..] string;
    for words {
        if it == "verbose" || it == "-verbose" verbose = true;
        else array_add(*wanted, it);
    }
    for wanted {
        known := false;
        for p: probes if p.id == it known = true;
        if !known print("note: no probe named \"%\"\n", it);
    }

    compiler := get_path_of_running_executable();
    out_root := tprint("%.out", here);
    make_directory_if_it_does_not_exist(out_root);

    selected := 0;
    for probes if is_wanted(it.id, wanted) selected += 1;
    print("=== jai-libs official probes: % of % probes, host OS=% CPU=% ===\n", selected, probes.count, OS, CPU);

    check_driver();

    pass, fail, info, noline: int;
    start := seconds_since_init();
    for probe: probes {
        if !is_wanted(probe.id, wanted) continue;
        out_dir := tprint("%/%", out_root, probe.id);
        make_directory_if_it_does_not_exist(out_dir);
        make_directory_if_it_does_not_exist(tprint("%/.build", out_dir));  // for sources that a probe writes there
        exe := tprint("%/%", out_dir, probe.id);
        exe_windows := tprint("%.exe", exe);
        progress := tprint("%/progress.txt", out_dir);
        for string.[exe, exe_windows, progress] if file_exists(it) file_delete(it);

        command: [..] string;
        array_add(*command, compiler, tprint("%%.jai", here, probe.id), "-output_path", out_dir, "-exe", probe.id);
        // Compiler flags go before the "-", the metaprogram's words after it.
        array_add(*command, ..probe.extra);

        compiled, compile_out, compile_err, compile_timed_out := run_command(..command, working_directory = out_dir,
            capture_and_return_output = true, timeout_ms = COMPILE_TIMEOUT_MS);
        // Everything the probe said, in order: its lines among the compiler's, and all that its program printed.
        said: [..] string;
        take_probe_lines(*said, compile_out, probe.id);
        take_probe_lines(*said, compile_err, probe.id);

        built := "";
        if file_exists(exe) built = exe;
        else if file_exists(exe_windows) built = exe_windows;

        run_text := "-";
        if built.count {
            ran, run_out, run_err, run_timed_out := run_command(built, working_directory = out_dir,
                capture_and_return_output = true, timeout_ms = RUN_TIMEOUT_MS);
            before := said.count;
            take_all_lines(*said, run_out);
            take_probe_lines(*said, run_err, probe.id);
            answered := false;
            for i: before..said.count-1 if is_probe_line(said[i], probe.id) answered = true;
            if run_timed_out             run_text = "timeout";
            else if ran.signal != 0      run_text = tprint("signal %", ran.signal);
            else                         run_text = tprint("%", ran.exit_code);
            program_failed := run_timed_out || ran.signal != 0 || ran.exit_code != 0;
            if program_failed && !answered
                array_add(*said, tprint("FAIL %: the program ended (%) without printing its line", probe.id, run_text));
            else if run_timed_out || ran.signal != 0
                array_add(*said, tprint("FAIL %: the program printed its line, and then ended badly (%)", probe.id, run_text));
        }
        verdict := verdict_of(said, probe.id);
        line := "";
        if verdict >= 0 line = said[verdict];

        if !line.count {
            line = tprint("NOLINE %: no line printed", probe.id);
            if file_exists(progress) {
                text := read_entire_file(progress);
                line = tprint("% (last progress written: %)", line, text);
            }
        }
        // Probes ending in _reject expect a compile error carrying our own message, PROBE_SENTINEL_<id>; the source
        // spells it in two pieces, so it only appears if the compiler reports the message.
        if ends(probe.id, "_reject") {
            sentinel := tprint("PROBE_SENTINEL_%", probe.id);
            seen := contains(compile_out, sentinel) || contains(compile_err, sentinel);
            line = tprint("% (our #modify message in the compiler output: %)", line, ifx seen then "yes" else "no");
        }
        if      begins(line, "PASS ") pass += 1;
        else if begins(line, "FAIL ") fail += 1;
        else if begins(line, "INFO ") info += 1;
        else noline += 1;

        compile_text := ifx compile_timed_out then "timeout" else tprint("%", compiled.exit_code);
        print("% [compile %, exe %, run %]\n", line, compile_text, ifx built.count then "yes" else "no", run_text);

        // What it said beside its verdict. Indented, so that nothing takes these lines for verdicts.
        // The verbose run, whose report follows the other's, leaves them out.
        if !verbose for said if it_index != verdict print("    said: %\n", it);

        // A FAIL from a probe that starts a child compiler may come with the child's messages.
        if verbose && (compile_timed_out || compiled.exit_code != 0 || begins(line, "NOLINE ") || begins(line, "FAIL ")) {
            print("    --- compiler messages for % (copyrighted or private text: redact as you see fit) ---\n", probe.id);
            print_indented(compile_out);
            print_indented(compile_err);
            print("    --- end of compiler messages for % ---\n", probe.id);
        }
    }
    print("=== % PASS, % FAIL, % INFO, % NOLINE in % s ===\n", pass, fail, info, noline,
          formatFloat(seconds_since_init() - start, trailing_width = 0));
}

is_wanted :: (id: string, wanted: [] string) -> bool {
    if wanted.count == 0 return true;
    for wanted if it == id return true;
    return false;
}

// Which of a probe's lines is its verdict, wherever it stands: the first FAIL, else the first PASS, else the last INFO. -1 if it has none.
// Many probes first print a FAIL that says they stopped early, for the case that they do: it counts only if nothing comes after it.
// Until round 10 the verdict was the last line, so run_parallel's INFO lines hid its FAIL.
verdict_of :: (said: [] string, id: string) -> int {
    pass  := -1;
    info  := -1;
    early := -1;
    for said if is_probe_line(it, id) {
        if begins(it, "FAIL ") {
            if !says_it_stopped(it) return it_index;
            early = it_index;
        }
        if begins(it, "PASS ") && pass < 0 pass = it_index;
        if begins(it, "INFO ") info = it_index;
    }
    if pass >= 0 return pass;
    if info >= 0 return info;
    return early;
}

says_it_stopped :: (line: string) -> bool {
    return contains(line, ": stopped during ") || contains(line, "(a later line replaces this one)");
}

// Whether verdict_of finds each verdict, with lines before and after it. A report without "driver check: ok" says nothing.
check_driver :: () {
    Case :: struct { text: string; verdict: string; lines: int; }
    cases := Case.[
        .{"FAIL x: wrong\nINFO x: more\nINFO x: and more\n", "FAIL x: wrong", 3},  // run_parallel in round 10: it counted as INFO
        .{"INFO x: first\nPASS x\nplain text\n",            "PASS x", 3},
        .{"PASS x\nFAIL x: later\n",                         "FAIL x: later", 2},
        .{"FAIL x: first\nPASS x\n",                         "FAIL x: first", 2},
        .{"INFO x: 3",                                        "INFO x: 3", 1},
        .{"FAIL x: stopped before reporting (a later line replaces this one)\nINFO x: 3\n", "INFO x: 3", 2},
        .{"FAIL x: stopped during this\nFAIL x: wrong\nINFO x: 3\n", "FAIL x: wrong", 3},
        .{"FAIL x: stopped during this\nFAIL x: stopped during that\n", "FAIL x: stopped during that", 2},
        .{"PASS xy\nFAIL y: another's\nPASSx\n",             "", 3},
    ];
    wrong := 0;
    for cases {
        said: [..] string;
        take_all_lines(*said, it.text);
        at := verdict_of(said, "x");
        found := "";
        if at >= 0 found = said[at];
        if found != it.verdict || said.count != it.lines {
            wrong += 1;
            print("DRIVER CHECK FAILED, case %: \"%\" from % lines. Don't trust the results below\n", it_index + 1, found, said.count);
        }
    }
    if !wrong print("driver check: ok, % cases\n", cases.count);
}

// Adds the lines that are "PASS <id>", "FAIL <id>: ..." or "INFO <id>: ...". Nothing else is taken from the compiler's output.
take_probe_lines :: (said: *[..] string, text: string, id: string) {
    lines: [..] string;
    take_all_lines(*lines, text);
    for lines if is_probe_line(it, id) array_add(said, it);
}

take_all_lines :: (said: *[..] string, text: string) {
    rest := text;
    while rest.count {
        end := 0;
        while end < rest.count && rest[end] != #char "\n" end += 1;
        line: string;
        line.data = rest.data;
        line.count = end;
        while line.count && (line[line.count-1] == #char "\r" || line[line.count-1] == #char " ") line.count -= 1;
        if line.count array_add(said, line);
        if end >= rest.count break;
        rest.data += end + 1;
        rest.count -= end + 1;
    }
}

is_probe_line :: (line: string, id: string) -> bool {
    if !(begins(line, "PASS ") || begins(line, "FAIL ") || begins(line, "INFO ")) return false;
    after: string;
    after.data = line.data + 5;
    after.count = line.count - 5;
    if !begins(after, id) return false;
    if after.count == id.count return true;
    next := after[id.count];
    return next == #char ":";
}

ends :: (s: string, suffix: string) -> bool {
    if s.count < suffix.count return false;
    for i: 0..suffix.count-1 if s[s.count - suffix.count + i] != suffix[i] return false;
    return true;
}

contains :: (haystack: string, needle: string) -> bool {
    if needle.count > haystack.count return false;
    for i: 0..haystack.count - needle.count {
        match := true;
        for j: 0..needle.count-1 if haystack[i + j] != needle[j] { match = false; break; }
        if match return true;
    }
    return false;
}

begins :: (s: string, prefix: string) -> bool {
    if s.count < prefix.count return false;
    for i: 0..prefix.count-1 if s[i] != prefix[i] return false;
    return true;
}

print_indented :: (text: string) {
    rest := text;
    while rest.count {
        end := 0;
        while end < rest.count && rest[end] != #char "\n" end += 1;
        line: string;
        line.data = rest.data;
        line.count = end;
        print("    | %\n", line);
        if end >= rest.count break;
        rest.data += end + 1;
        rest.count -= end + 1;
    }
}

main :: () {}
