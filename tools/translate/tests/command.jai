// The command: what it writes and what it leaves alone, the whole copy of a folder, and the report. And replacements, which the command
// has none of yet.
//
// The command is for #run, so it runs there, on a small repository made under .build. Each test looks at what came of it.
#load "../command.jai";
#import "Extensions/Testing";

Result :: struct {
    report_only, wrote, wrote_again, copied, copied_again, copied_inside, bad_option, no_such: s32;   // exit codes
    unchanged_by_report: bool;
    after_write: string;
    outside_after_write: string;
    second_write_changed: bool;
    copy_listing: string;
    copied_module: string;
    copied_hidden: string;
    script_runs: bool;
    script_mode: u32;   // of a copied script. 0 on Windows
    source_after_copy: string;
    report: string;
    replaced: string;
    not_replaced: string;
    not_replaced_problems: int;
    for_windows, for_macos: string;
    two_modules: string;
    asked_report, build_report: string;
    kept_first: string;
    one_system: string;
    shared_test: string;
    left_by_run, left_by_output: string;
    not_for_memory: [] string;
    memory: int;
    probes_without_line, lines_for_nothing: [] string;
    one_system_code: s32;
    kept_code, kept_changed_code: s32;
    too_many: s32;
    link_out, not_read_code, unwritten_code, linked_code, no_permission_code: s32;
    link_out_made: bool;
    link_report: string;
    not_read_report, not_read_copy: string;
    no_permission_report: string;
    unwritten: string;
    linked: string;
    still_a_link, mode_kept, part_left: bool;
    values_code: s32;
    beside_code, read_only_code: s32;
    beside, beside_file, read_only: string;
}

RESULT :: #run,stallable run_commands();

MODULE :: #string END
#import "Other";
#assert(true, "a message");
END
MODULE_AFTER :: #string END
#import "Other";
#assert true "a message";
END

OWN :: "delete_directory_tree :: (x: int) -> bool { return true; }\nmain :: () { delete_directory_tree(1); }\n";

// translator-verify/repro/05_facts_of_one_system: Word is a u32 on Windows.
ONE_SYSTEM :: #string END
#if OS == .WINDOWS { Word :: u32; two :: () -> int { return 1; } } else { Word :: u64; two :: () -> int, string { return 1, "one"; } }
pick :: (c: bool) -> Word { return ifx c then 1 else 2; }
defaults :: () -> a: int, b: string = "none" { return two(); }
#if OS == .LINUX   { for_linux :: (c: bool) -> u8 { return ifx c then 1 else 2; } }
#if OS == .WINDOWS { for_windows :: (c: bool) -> u8 { return ifx c then 1 else 2; } }
main :: () { }
END
ONE_SYSTEM_AFTER :: #run ifx OS == .LINUX then replace(ONE_SYSTEM, "for_linux :: (c: bool) -> u8 { return ifx c then 1", "for_linux :: (c: bool) -> u8 { return ifx c then cast(u8) 1")
                         else ifx OS == .WINDOWS then replace(ONE_SYSTEM, "for_windows :: (c: bool) -> u8 { return ifx c then 1", "for_windows :: (c: bool) -> u8 { return ifx c then cast(u8) 1") else ONE_SYSTEM;

KEPT_PROBE :: "#system_library \"m\";\nmain :: () { }\n";

TWO_MODULES :: "#import \"Basic\";\n#import,file \"own_new.jai\";\nmain :: () { x: int = New(int, initialized = 3); }\n";

reporting_changes_nothing :: (t: *Test) {
    expect_equal(RESULT.report_only, 1);
    expect(RESULT.unchanged_by_report);
} @test

write_changes_only_what_is_named :: (t: *Test) {
    expect_equal(RESULT.wrote, 0);
    expect_equal(RESULT.after_write, MODULE_AFTER);
    expect_equal(RESULT.outside_after_write, MODULE, "a library that wasn't named");
    expect_equal(RESULT.wrote_again, 0);
    expect(!RESULT.second_write_changed);
} @test

output_is_a_whole_copy :: (t: *Test) {
    expect_equal(RESULT.copied, 1, "something is left in it");
    expect_equal(RESULT.copy_listing, ".github/form.jai LICENSE bindings/README.md build.jai libs/Five/module.jai libs/Four/module.jai libs/One/data.bin libs/One/module.jai libs/One/tests/test.jai libs/Other/module.jai libs/Three/module.jai official_compatibility.txt tests/official/libs/questions/probe.jai");
    expect_equal(RESULT.copied_module, MODULE_AFTER);
    expect_equal(RESULT.copied_hidden, MODULE, "what isn't this command's business is copied as it is");
    expect_equal(RESULT.source_after_copy, MODULE);
    expect(RESULT.script_runs, "a file that can be run stays one");
} @test

output_refuses_to_mix_with_what_is_there :: (t: *Test) {
    expect_equal(RESULT.copied_again, 2);
    expect_equal(RESULT.copied_inside, 2);
    expect_equal(RESULT.bad_option, 2);
    expect_equal(RESULT.no_such, 2);
} @test

// One imports Other, which is fine by itself and imports Three, which uses something missing. One's own tests do too.
the_report_tells_libraries_apart :: (t: *Test) {
    for string.[
        "asked\tnobody\n",
        "left_out\tIFX_LITERALS: ",
        "library\tFour\tnothing_found_in_text\tnothing_found_in_text\n",
        "library\tFive\tunknown\tunknown\n",
        "left\tFive\tmodule\tunknown\tIFX_LITERALS\tmodule.jai:1\t",
        "library\tOne\tnothing_found_in_text\tknown_not_to_work\n",
        "library\tOther\tunknown\tknown_not_to_work\n",
        "library\tThree\tknown_not_to_work\tknown_not_to_work\n",
        "left\tOne\ttests\tknown\tJACKET_ONLY\ttests/test.jai:1\t",
        "left\tOther\tmodule\tunknown\tJACKET_ONLY\tmodule.jai:2\t",
        "left\tThree\tmodule\tknown\tJACKET_ONLY\tmodule.jai:1\t",
    ] expect(contains(RESULT.report, it), tprint("no \"%\" in:\n%", it, RESULT.report));
} @test

a_replacement_takes_the_place_of_the_standard_procedure_only :: (t: *Test) {
    expect_equal(RESULT.replaced, "#import \"File_Utilities\";\nOurs :: struct { delete_tree :: (path: string) -> bool { return true; } }\nmain :: () { Ours.delete_tree(\"x\"); }\n");
    expect_equal(RESULT.not_replaced, OWN);
    expect_equal(RESULT.not_replaced_problems, 1, "it can't be told, and it says so");
} @test

// The same ifx with the compiler asked is settled, and the report doesn't hedge.
the_report_with_the_compiler_asked :: (t: *Test) {
    expect(contains(RESULT.asked_report, "asked\tcompiler\n") && !contains(RESULT.asked_report, "left_out\tIFX_LITERALS: "), RESULT.asked_report);
    expect(contains(RESULT.asked_report, "library\tFour\tnothing_found\tnothing_found\n"), RESULT.asked_report);
    // It has an edit that wasn't written.
    expect(contains(RESULT.asked_report, "library\tFive\tnot_translated_yet\tnot_translated_yet\n"), RESULT.asked_report);
    expect(contains(RESULT.asked_report, "pending\tFive\tmodule\tIFX_LITERALS\tmodule.jai:1\t"), RESULT.asked_report);
} @test

// `libs` deeper in a repository isn't the folder of its libraries.
a_folder_named_libs_elsewhere_is_no_library :: (t: *Test) {
    expect(!contains(RESULT.report, "library\tquestions"), RESULT.report);
    expect(!contains(RESULT.report, "pending\t"), "a copy has its edits");
} @test

// A probe that holds a rejected form on purpose stays as it is, as long as its line says what it holds.
kept_files_are_kept :: (t: *Test) {
    expect_equal(RESULT.kept_first, KEPT_PROBE);
    expect_equal(RESULT.kept_code, 0);
    expect_equal(RESULT.kept_changed_code, 1, "a kept file that doesn't hold what its line says");
} @test

// The identity test sees what the text alone gives away. For the probes where it doesn't, the compiler is asked here: without its line in kept.txt, each has an edit.
every_probe_that_would_change_has_its_line :: (t: *Test) {
    for RESULT.probes_without_line expect(false, tprint("% would be translated, and isn't in kept.txt", it));
    for RESULT.lines_for_nothing expect(false, tprint("%: without its line in kept.txt, nothing would be noticed", it));
} @test

only_probes_may_be_kept :: (t: *Test) {
    push_allocator(temp);
    kept, error := read_kept();
    expect(!error && kept.count > 5, error);
    for string.["libs/x/module.jai\tNAN_COMPARISON", "tests/official/../../libs/x.jai\tNAN_COMPARISON", "tests/official/x.jai", "tests/officially/x.jai\tNAN_COMPARISON"] {
        _, refused := read_kept_text(it);
        expect(refused.count > 0, it);
    }
} @test

// What only this system was asked about isn't certain for the others, except in code that's only for this one.
facts_of_one_system_are_not_enough :: (t: *Test) {
    expect_equal(RESULT.one_system, ONE_SYSTEM_AFTER);
    expect_equal(RESULT.one_system_code, 1);
} @test

// A tool loads a file that the tests share. It's still compiled with them.
tests_are_one_program_with_what_they_share :: (t: *Test) {
    expect_equal(RESULT.shared_test, "f :: (c: bool) -> u8 { return (ifx c then cast(u8) 1 else 2) + shared(); }\n");
} @test

// audio-plugin's #run writes moduleinfo.json, which was committed twice from where the translator is.
what_a_program_writes_goes_to_the_build_folder :: (t: *Test) {
    expect_equal(RESULT.left_by_run, "x");
    expect_equal(RESULT.left_by_output, "y");
} @test

// The rest is said not to be compiled, and nothing fails.
memory_is_bounded :: (t: *Test) {
    #if OS == .LINUX {
        expect(RESULT.memory > 100_000_000 && RESULT.memory < 64_000_000_000, tprint("%", RESULT.memory));
        expect_equal(RESULT.not_for_memory.count, 2);
        for RESULT.not_for_memory expect(contains(it, "taken") && contains(it, ".jai ("), it);
    }
} @test

// For the others it would fail too, or worse: see compile_for_each. A real one that fails would fail these tests too, as a compiler that rejected a program ends with an
// error whatever the metaprogram does. So what compiles here is a stand-in.
a_program_that_fails_here_is_not_compiled_for_other_systems :: (t: *Test) {
    push_allocator(temp);
    Compiles :: struct { fails_on: [] Operating_System_Tag; asked: [..] Operating_System_Tag; }
    stand_in :: (target: Translate.Target, c: *Compiles) -> bool {
        array_add(*c.asked, target.os);
        for c.fails_on if it == target.os return false;
        return true;
    }
    here: Translate.Target;
    others: [..] Translate.Target;
    for Translate.DEFAULT_TARGETS if it.os == OS here = it; else array_add(*others, it);
    expect_equal(others.count, 2);

    fails_here := Compiles.{fails_on = .[OS]};
    expect_equal(Translate.compile_for_each(Translate.DEFAULT_TARGETS, *fails_here, stand_in), 0);
    expect(fails_here.asked.count == 1 && fails_here.asked[0] == OS, tprint("%", fails_here.asked));

    fails_elsewhere := Compiles.{fails_on = .[others[0].os]};
    systems := Translate.compile_for_each(Translate.DEFAULT_TARGETS, *fails_elsewhere, stand_in);
    expect(fails_elsewhere.asked.count == 3 && fails_elsewhere.asked[0] == OS, tprint("%", fails_elsewhere.asked));
    fine: Compiles;
    expect_equal(systems, Translate.compile_for_each(.[here, others[1]], *fine, stand_in), "all but the one that failed");
    expect(systems != 0 && systems != Translate.compile_for_each(Translate.DEFAULT_TARGETS, *fine, stand_in));
} @test

// And its library isn't taken for fine.
the_library_of_a_program_that_fails_is_unknown :: (t: *Test) {
    push_allocator(temp);
    path := "/somewhere/libs/Fails/module.jai";
    text := "f: float32 = missing;\ng :: () { }\n";
    report: Report;
    note_file(*report, path, text, Translate.translate_text(text, path));
    fine := report_text(*report);
    expect(contains(fine, "library\tFails\tnothing_found\tnothing_found\n"), fine);
    note_failed(*report, tprint("% for %", path, OS));
    failed := report_text(*report);
    expect(contains(failed, "library\tFails\tunknown\tunknown\n"), failed);
    expect(contains(failed, tprint("failed\t% for %\n", path, OS)), failed);
} @test

what_is_not_to_be_written_stays :: (t: *Test) {
    expect_equal(RESULT.beside_code, 3);
    expect_equal(RESULT.beside, MODULE);
    expect_equal(RESULT.beside_file, "mine");
    #if OS != .WINDOWS {
        expect_equal(RESULT.read_only_code, 3);
        expect_equal(RESULT.read_only, MODULE);
    }
} @test

// What differs only for some values is listed apart, and changes neither the verdict nor the exit code, and stops no generator.
what_differs_for_some_values_is_no_verdict :: (t: *Test) {
    push_allocator(temp);
    expect_equal(RESULT.values_code, 0);
    translation: Translate.Translation;
    translation.ok = true;
    array_add(*translation.problems, .{.SOME_VALUES, .MATH_PROCEDURE, 3, "pow"});
    report: Report;
    note_file(*report, "/somewhere/libs/Values/module.jai", "", translation);
    text := report_text(*report);
    expect(contains(text, "library\tValues\tnothing_found\tnothing_found\n"), text);
    expect(contains(text, "values\tValues\tmodule\tMATH_PROCEDURE\tmodule.jai:3\tpow\n"), text);
    expect(!contains(text, "left\tValues"), text);
    expect_equal(Translate.what_is_left(translation, "module.jai"), "");
    array_add(*translation.problems, .{.REJECTED, .FORCED_FLOAT, 4, "cast"});
    left := Translate.what_is_left(translation, "module.jai");
    expect(contains(left, "module.jai:4: cast") && !contains(left, "pow") && contains(left, ": 1 forms"), left);
} @test

// Compiling a build program would run it, and end this one when it calls `exit`.
a_build_program_is_not_run :: (t: *Test) {
    expect(contains(RESULT.build_report, "failed\t") && contains(RESULT.build_report, "it builds other programs in #run"), RESULT.build_report);
} @test

// A library name is judged by the systems that load its file, which only the compile shows here.
the_systems_that_load_a_file_count :: (t: *Test) {
    expect_equal(RESULT.for_windows, "w :: #system_library \"m\";\n");
    expect_equal(RESULT.for_macos, "k :: #system_library \"AppKit\";\nm :: #system_library \"libm\";\n");
} @test

// Two modules have a New, and the compiler names the standard library's for a call that goes to the other.
two_modules_with_a_procedure_of_one_name :: (t: *Test) {
    expect_equal(RESULT.two_modules, TWO_MODULES);
} @test

// translator-verify/repro/06_command: the copy was made in what it copies, until the step budget ended.
output_through_a_link_into_the_source :: (t: *Test) {
    #if OS != .WINDOWS {
        expect_equal(RESULT.link_out, 2);
        expect(!RESULT.link_out_made);
    }
} @test

what_the_compiler_says_is_found_through_a_link :: (t: *Test) {
    #if OS != .WINDOWS expect(contains(RESULT.link_report, "pending\tFive\tmodule\tIFX_LITERALS\tmodule.jai:1\t"), RESULT.link_report);
} @test

// Nothing is known about such a file, so nothing is claimed for its library. The copy has it as it was.
what_is_not_read_is_unknown :: (t: *Test) {
    expect_equal(RESULT.not_read_code, 3);
    for string.["library\tBad\tunknown\tunknown\n", "left\tBad\tmodule\tunknown\tnot_read\tmodule.jai\t"] {
        expect(contains(RESULT.not_read_report, it), tprint("no \"%\" in:\n%", it, RESULT.not_read_report));
    }
    expect_equal(RESULT.not_read_copy, "x :: (\n");
    #if OS != .WINDOWS {
        expect_equal(RESULT.no_permission_code, 3);
        expect(contains(RESULT.no_permission_report, "library\tBad\tunknown\tunknown\n"), RESULT.no_permission_report);
        expect(contains(RESULT.no_permission_report, "can't be read"), RESULT.no_permission_report);
    }
} @test

// A folder is where the new text is to be written first, so that fails.
a_failed_write_leaves_the_file_as_it_was :: (t: *Test) {
    expect_equal(RESULT.unwritten_code, 3);
    expect_equal(RESULT.unwritten, MODULE);
} @test

a_written_file_keeps_its_link_and_mode :: (t: *Test) {
    #if OS != .WINDOWS {
        expect_equal(RESULT.linked_code, 0);
        expect_equal(RESULT.linked, MODULE_AFTER);
        expect(RESULT.still_a_link);
        expect(RESULT.mode_kept);
    }
    expect(!RESULT.part_left);
} @test

// write_generated_from exits with 1 for any problem that this returns, and does nothing else.
a_generator_that_fails_leaves_the_file :: (t: *Test) {
    push_allocator(temp);
    folder := Translate.normalized_path(tprint("%../.build/command/generator", #filepath));
    assert(make_directory_if_it_does_not_exist(folder, recursive = true));
    path, raw := tprint("%/module.jai", folder), tprint("%/generated.jai", folder);
    assert(write_entire_file(path, "committed :: 1;\n"));

    assert(write_entire_file(raw, "f: () #c_call #align 16;\n"));
    problem := Translate.try_to_write_generated_from(path, raw);
    expect(contains(problem, "module.jai:1: "), problem);
    expect_equal(read_entire_file(path), "committed :: 1;\n");

    problem = Translate.try_to_write_generated_from(path, tprint("%/nothing.jai", folder));
    expect(contains(problem, "nothing.jai: can't be read"), problem);
    expect_equal(read_entire_file(path), "committed :: 1;\n");

    assert(write_entire_file(raw, "f: () #c_call #align 8;\n"));
    expect_equal(Translate.try_to_write_generated_from(path, raw), "");
    expect_equal(read_entire_file(path), "f: () #c_call;\n");
} @test

// The compiler runs translate.jai in its own folder, wherever it was started, so only PWD says where that was. The workflow runs the command once with a relative path.
relative_paths_are_from_where_it_was_started :: (t: *Test) {
    push_allocator(temp);
    folder := Translate.normalized_path(tprint("%../.build/command/relative", #filepath));
    assert(make_directory_if_it_does_not_exist(tprint("%/in", folder), recursive = true));
    folder = real_path(folder);
    source := path_in(folder, Translate.normalized_path(tprint("%../translate.jai", #filepath)));
    started :: (source: string) -> [] string { return array_copy(string.["jaic", source, "-", "-text_only", "-write", "in"]); }

    path, error := absolute_from("in", folder, started(source));
    expect_equal(path, tprint("%/in", folder), error);
    path, error = absolute_from(".", tprint("%/in", folder), started(tprint("../%", source)));
    expect_equal(path, tprint("%/in", folder), error);
    path, error = absolute_from("in", folder, started(Translate.normalized_path(tprint("%../translate.jai", #filepath))));
    expect_equal(path, tprint("%/in", folder), error);

    #if OS == .LINUX {
        // Something started it in another folder, and left PWD as it was.
        path, error = absolute_from("in", "/usr", started(source));
        expect(!path && contains(error, "started elsewhere"), tprint("% %", path, error));
        path, error = absolute_from("in", folder, .[]);
        expect(!path && contains(error, "can't be read"), tprint("% %", path, error));
        words := command_line();
        expect(words.count > 0 && words[0] == get_command_line_arguments()[0], tprint("%", words));
    }
    for string.["", "in", tprint("%/nowhere", folder)] {
        path, error = absolute_from("in", it, started(source));
        expect(!path && contains(error, "in is relative, and PWD doesn't say where"), tprint("% %", path, error));
    }
    path, error = absolute_from(tprint("%/in", folder), "", .[]);
    expect_equal(path, tprint("%/in", folder), "a whole path needs no PWD");
} @test

a_big_job_is_refused_until_asked_for :: (t: *Test) {
    expect_equal(RESULT.too_many, 2);
} @test

a_generator_hears_what_is_left :: (t: *Test) {
    push_allocator(temp);
    fine := Translate.translate_text("S :: struct { f: () #c_call #align 8; }\n");
    expect_equal(fine.text, "S :: struct { f: () #c_call; }\n");
    expect_equal(Translate.what_is_left(fine, "x.jai"), "");
    expect(contains(Translate.what_is_left(Translate.translate_text("\nf: () #c_call #align 16;"), "x.jai"), "x.jai:2: "));
    expect(contains(Translate.what_is_left(Translate.translate_text("("), "x.jai"), "can't be read"));
} @test

#scope_file

// The way to `path` from `folder`, both whole.
path_in :: (folder: string, path: string) -> string {
    from, to := split(Translate.normalized_path(folder), "/",, temp), split(Translate.normalized_path(path), "/",, temp);
    same := 0;
    while same < from.count && same < to.count && from[same] == to[same] same += 1;
    b: String_Builder;
    for same..from.count-1 append(*b, "../");
    for same..to.count-1 { if it > same append(*b, "/"); append(*b, to[it]); }
    return builder_to_string(*b,, temp);
}

#if OS == .WINDOWS {
    make_executable :: (path: string) { }
    is_executable :: (path: string) -> bool { return ends_with(path, "LICENSE"); }
} else {
    make_executable :: (path: string) { assert(Posix.chmod(temp_c_string(path), 0x1ED) == 0); }   // rwxr-xr-x
    is_executable :: (path: string) -> bool {
        info: Posix.stat_t;
        return Posix.stat(temp_c_string(path), *info) == 0 && (info.st_mode & 0x49) != 0;
    }
}

// Only the probes where a rule can't decide by the text are compiled, or those that load such a file: all of them would take much memory.
check_probes :: (kept: [] Kept) -> without_line: [..] string, for_nothing: [..] string {
    without_line, for_nothing: [..] string;
    root := repository_root();
    if !is_directory(tprint("%/tests/official", root)) return without_line, for_nothing;
    files, asked, texts, helpers: [..] string;
    collect_files(tprint("%/tests/official", root), *files);
    for path: files {
        text := read_entire_file(path);
        t := Translate.translate_text(text);
        undecided := false;
        for t.problems if it.kind == .UNDECIDED && it.rule != .STRUCT_MODIFY undecided = true;
        if !undecided continue;
        if has_main(text) { array_add(*asked, path); array_add(*texts, text); }
        else if contains(path, "/helpers/") array_add(*helpers, path);
    }
    for helper: helpers for path: files {
        text := read_entire_file(path);
        if path == helper || !contains(text, tprint("#load \"helpers/%\"", path_filename(helper))) continue;
        array_add(*asked, path); array_add(*texts, text);
        array_add(*asked, helper); array_add(*texts, read_entire_file(helper));
        break;
    }
    not_compiled: [..] string;
    facts: Translate.Facts;
    Translate.gather_facts(*facts, programs_of(asked, texts, *not_compiled), Translate.DEFAULT_TARGETS, .[tprint("%/bindings", root), tprint("%/libs", root)]);
    changed: [..] string;
    for path: files {
        t := Translate.translate_text(read_entire_file(path), path, .{facts = *facts});
        if t.edits array_add(*changed, slice(path, root.count + 1, path.count - root.count - 1));
    }
    for path: changed { found := false; for kept if it.path == path found = true; if !found array_add(*without_line, path); }
    for kept if !array_find(changed, it.path) array_add(*for_nothing, it.path);
    return without_line, for_nothing;
}

run_commands :: () -> Result {
    r: Result;
    base := tprint("%../.build/command", #filepath);
    if is_directory(base) assert(delete_directory_tree(base), "can't clear %", base);
    root := tprint("%/source", base);
    put :: (path: string, text: string) {
        make_directory_if_it_does_not_exist(path_strip_filename(path), recursive = true);
        assert(write_entire_file(path, text), "can't write %", path);
    }
    get :: (path: string) -> string {
        text, ok := read_entire_file(path, log_errors = false);
        return ifx ok then text else "(not there)";
    }
    put(tprint("%/LICENSE", root), "ours\n");
    put(tprint("%/build.jai", root), "main :: () { }\n");       // these two make it a repository
    put(tprint("%/bindings/README.md", root), "none\n");
    put(tprint("%/tests/official/libs/questions/probe.jai", root), "x :: 1;\n");
    make_executable(tprint("%/LICENSE", root));
    put(tprint("%/.github/form.jai", root), MODULE);
    put(tprint("%/.build/junk.jai", root), MODULE);
    put(tprint("%/target/junk.txt", root), "junk");
    put(tprint("%/libs/One/module.jai", root), MODULE);
    put(tprint("%/libs/One/data.bin", root), "\x00\xff\r\n");
    put(tprint("%/libs/One/tests/test.jai", root), "#import \"Extensions/Testing\";\n");
    put(tprint("%/libs/Other/module.jai", root), "#import \"Three\";\nx: s128;\n");
    put(tprint("%/libs/Three/module.jai", root), "#import \"Extensions/Json\";\n");
    put(tprint("%/libs/Four/module.jai", root), "x :: 1;\n");
    put(tprint("%/libs/Five/module.jai", root), "f :: (w: u32, c: bool) -> u32 { return w | (ifx c then 2 else 0); }\n");
    one := tprint("%/libs/One/module.jai", root);

    r.report_only = run_command_line(.["-quiet", "-no_problems", "-text_only", root]);
    r.unchanged_by_report = get(one) == MODULE;

    copy := tprint("%/copy", base);
    r.copied = run_command_line(.["-quiet", "-no_problems", "-text_only", "-output", copy, root]);
    listing: [..] string;
    for file_list(copy, recursive = true) array_add(*listing, slice(it, copy.count + 1, it.count - copy.count - 1));
    quick_sort(listing, compare_strings);
    r.copy_listing = replace(join(..listing, " "), "\\", "/");
    r.script_runs = is_executable(tprint("%/LICENSE", copy)) && !is_executable(tprint("%/libs/One/data.bin", copy));
    r.copied_module = get(tprint("%/libs/One/module.jai", copy));
    r.copied_hidden = get(tprint("%/.github/form.jai", copy));
    r.source_after_copy = get(one);
    r.report = get(tprint("%/official_compatibility.txt", copy));
    r.copied_again = run_command_line(.["-text_only", "-output", copy, root]);
    r.copied_inside = run_command_line(.["-text_only", "-output", tprint("%/inside", root), root]);
    r.bad_option = run_command_line(.["-wrong", root]);
    r.no_such = run_command_line(.["-text_only", tprint("%/nowhere", root)]);

    put(tprint("%/libs/Other/module.jai", root), MODULE);
    r.wrote = run_command_line(.["-quiet", "-text_only", "-write", one]);
    r.after_write = get(one);
    r.outside_after_write = get(tprint("%/libs/Other/module.jai", root));
    r.wrote_again = run_command_line(.["-quiet", "-text_only", "-write", one]);
    r.second_write_changed = get(one) != r.after_write;

    put(tprint("%/systems/main.jai", base), "#if OS == .WINDOWS #load \"windows.jai\";\n#if OS == .MACOS { #load \"macos.jai\"; }\nmain :: () { }\n");
    put(tprint("%/systems/windows.jai", base), "w :: #system_library \"m\";\n");
    put(tprint("%/systems/macos.jai", base), "k :: #system_library \"AppKit\";\nm :: #system_library \"m\";\n");
    assert(run_command_line(.["-quiet", "-write", tprint("%/systems", base)]) == 0);
    r.for_windows = get(tprint("%/systems/windows.jai", base));
    r.for_macos = get(tprint("%/systems/macos.jai", base));

    run_command_line(.["-quiet", "-no_problems", "-report", tprint("%/asked.txt", base), tprint("%/libs/Four", root), tprint("%/libs/Five", root)]);
    r.asked_report = get(tprint("%/asked.txt", base));

    // In the place of a file that kept.txt has.
    probe := tprint("%/tests/official/link_sys_lib_m.jai", root);
    put(probe, KEPT_PROBE);
    r.kept_code = run_command_line(.["-quiet", "-text_only", "-write", probe]);
    r.kept_first = get(probe);
    put(probe, "main :: () { }\n");
    r.kept_changed_code = run_command_line(.["-quiet", "-text_only", "-write", probe]);

    r.probes_without_line, r.lines_for_nothing = check_probes(read_kept());

    put(tprint("%/one/main.jai", base), ONE_SYSTEM);
    r.one_system_code = run_command_line(.["-quiet", "-no_problems", "-host_only", "-write", tprint("%/one", base)]);
    r.one_system = get(tprint("%/one/main.jai", base));

    put(tprint("%/values/main.jai", base), "f :: (a: float32) -> bool { return a < 1; }\nmain :: () { f(2); }\n");
    r.values_code = run_command_line(.["-quiet", "-no_problems", "-host_only", tprint("%/values", base)]);

    put(tprint("%/shared/tests/a.jai", base), "f :: (c: bool) -> u8 { return (ifx c then 1 else 2) + shared(); }\n");
    put(tprint("%/shared/tests/b.jai", base), "shared :: () -> u8 { return 1; }\n");
    put(tprint("%/shared/tools/tool.jai", base), "#load \"../tests/b.jai\";\nmain :: () { shared(); }\n");
    run_command_line(.["-quiet", "-no_problems", "-write", tprint("%/shared", base)]);
    r.shared_test = get(tprint("%/shared/tests/a.jai", base));

    put(tprint("%/writes/main.jai", base), "#import \"File\";\n#import \"Basic\";\nCompiler :: #import \"Compiler\";\nf: float32 = 1;\nmain :: () { f = 2.5; }\n#run write_entire_file(\"left_by_run.txt\", \"x\");\n#run write_entire_file(tprint(\"%/left_by_output.txt\", Compiler.get_build_options().output_path), \"y\");\n");
    left := string.[tprint("%/left_by_run.txt", Translate.PROGRAMS_FOLDER), tprint("%/left_by_output.txt", Translate.PROGRAMS_FOLDER)];
    for left file_delete(it);
    run_command_line(.["-quiet", "-no_problems", "-host_only", tprint("%/writes", base)]);
    r.left_by_run, r.left_by_output = get(left[0]), get(left[1]);

    enough: Translate.Facts;
    two: [2] Translate.Program;
    array_add(*two[0].files, one);
    array_add(*two[1].files, one);
    r.memory = Translate.memory_taken();
    // Elsewhere there's no bound, and these two would be compiled, which fails.
    #if OS == .LINUX Translate.gather_facts(*enough, two, Translate.DEFAULT_TARGETS, .[], memory = 1);
    r.not_for_memory = enough.failed;

    put(tprint("%/build/build.jai", base), "#import \"Basic\";\nf :: (w: u32, c: bool) -> u32 { return w | (ifx c then 2 else 0); }\n#load \"steps.jai\";\nmain :: () { }\n");
    put(tprint("%/build/steps.jai", base), "#run,stallable { exit(0); }\n");   // the file that does it isn't the one that is compiled
    run_command_line(.["-quiet", "-no_problems", "-report", tprint("%/build.txt", base), tprint("%/build", base)]);
    r.build_report = get(tprint("%/build.txt", base));

    put(tprint("%/two/main.jai", base), TWO_MODULES);
    put(tprint("%/two/own_new.jai", base), "New :: ($T: Type, spare := \"\", initialized: int) -> int { return initialized; }\n");
    run_command_line(.["-quiet", "-no_problems", "-write", tprint("%/two", base)]);
    r.two_modules = get(tprint("%/two/main.jai", base));

    for 0..MOST_PROGRAMS put(tprint("%/many/p%.jai", base, it), "f :: () -> int, int { return f(); }\nmain :: () { }\n");
    r.too_many = run_command_line(.["-quiet", tprint("%/many", base)]);

    put(tprint("%/bad/build.jai", base), "main :: () { }\n");
    put(tprint("%/bad/bindings/README.md", base), "none\n");
    put(tprint("%/bad/libs/Bad/module.jai", base), "x :: (\n");
    r.not_read_code = run_command_line(.["-quiet", "-no_problems", "-text_only", "-output", tprint("%/bad_copy", base), tprint("%/bad", base)]);
    r.not_read_report = get(tprint("%/bad_copy/official_compatibility.txt", base));
    r.not_read_copy = get(tprint("%/bad_copy/libs/Bad/module.jai", base));

    // A file of somebody's with the name of what is written first, and one that isn't to be written.
    with_beside := tprint("%/beside.jai", base);
    put(with_beside, MODULE);
    put(tprint("%.translate-part", with_beside), "mine");
    r.beside_code = run_command_line(.["-quiet", "-text_only", "-write", with_beside]);
    r.beside, r.beside_file = get(with_beside), get(tprint("%.translate-part", with_beside));
    #if OS != .WINDOWS {
        read_only := tprint("%/read_only.jai", base);
        if file_exists(read_only) file_delete(read_only);
        put(read_only, MODULE);
        assert(Posix.chmod(temp_c_string(read_only), 0x124) == 0);   // 0444
        r.read_only_code = run_command_line(.["-quiet", "-text_only", "-write", read_only]);
        r.read_only = get(read_only);
    }

    unwritten := tprint("%/unwritten.jai", base);
    put(unwritten, MODULE);
    put(tprint("%.translate-part/in_the_way", unwritten), "");
    r.unwritten_code = run_command_line(.["-quiet", "-text_only", "-write", unwritten]);
    r.unwritten = get(unwritten);

    #if OS != .WINDOWS {
        link := tprint("%/link", base);
        assert(Posix.symlink(temp_c_string(root), temp_c_string(link)) == 0);
        r.link_out = run_command_line(.["-quiet", "-no_problems", "-text_only", "-output", tprint("%/out", link), root]);
        r.link_out_made = is_directory(tprint("%/out", root)) || is_directory(tprint("%/out.translate-part", root));

        run_command_line(.["-quiet", "-no_problems", "-report", tprint("%/through_link.txt", base), tprint("%/libs/Five", link)]);
        r.link_report = get(tprint("%/through_link.txt", base));

        closed := tprint("%/bad/libs/Bad/module.jai", base);
        assert(Posix.chmod(temp_c_string(closed), 0) == 0);
        r.no_permission_code = run_command_line(.["-quiet", "-no_problems", "-text_only", "-report", tprint("%/closed.txt", base), tprint("%/bad", base)]);
        r.no_permission_report = get(tprint("%/closed.txt", base));
        assert(Posix.chmod(temp_c_string(closed), 0x1A4) == 0);

        script, to_script := tprint("%/linked/script.jai", base), tprint("%/linked.jai", base);
        put(script, MODULE);
        make_executable(script);
        assert(Posix.symlink(temp_c_string(script), temp_c_string(to_script)) == 0);
        r.linked_code = run_command_line(.["-quiet", "-text_only", "-write", to_script]);
        r.linked = get(script);
        info: Posix.stat_t;
        r.still_a_link = Posix.lstat(temp_c_string(to_script), *info) == 0 && (info.st_mode & 0xF000) == 0xA000;
        r.mode_kept = is_executable(script);
        r.part_left = file_exists(tprint("%.translate-part", script)) || file_exists(tprint("%.translate-part", to_script));
    }

    replace_in :: (path: string, text: string) -> Translate.Translation {
        assert(write_entire_file(path, text));
        facts: Translate.Facts;
        program: Translate.Program;
        array_add(*program.files, path);
        Translate.gather_facts(*facts, .[program], Translate.DEFAULT_TARGETS, .[]);
        return Translate.translate_text(text, path, .{facts = *facts, replacements = .[.{"delete_directory_tree", "Ours.delete_tree"}]});
    }
    r.replaced = replace_in(tprint("%/replace.jai", base), "#import \"File_Utilities\";\nOurs :: struct { delete_tree :: (path: string) -> bool { return true; } }\nmain :: () { delete_directory_tree(\"x\"); }\n").text;
    own := replace_in(tprint("%/own.jai", base), OWN);
    r.not_replaced = own.text;
    r.not_replaced_problems = own.problems.count;
    return r;
}
