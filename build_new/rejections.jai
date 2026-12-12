// `rejections`: programs that must not compile, and must be rejected for the right reason, and those that must compile with a warning.
//
// It takes two steps, because a metaprogram learns that a program was rejected and not why: the reason is only in what the compiler prints. So the
// output is kept, and a program made here reads it:
//
//     jaic build_new.jai - rejections sqlite 3/10 > rejections.log 2>&1
//     <the path it names> rejections.log .build/results/rejections-sqlite-3-of-10.txt
//
// Do the second before the library's next run of any kind: the program is in this run's own folder, which that one clears. So with parts it's one part, its check, the next part, its check.
//
// The first always ends with an error when a program was rejected, as a compiler does once any program in it was. The second says how it went: it succeeds only if the first
// got to its end with no failure, and each program's own part of the output holds the text that its first line says.
//
// Ending the first with exit(0) would hide that error, on both compilers. But the official compiler then loses what's printed and still in a buffer, and that's
// what the second step reads.
//
// In parts, as a compiler keeps the memory of every program and gets slower with each: the ORM's 235 in one run outgrew a machine with 32 GB.

REJECTIONS_PER_RUN :: 30;

// `part` of `parts`, from 1; 0 and 0 for all of them.
try_rejections :: (l: Library, part: int, parts: int) {
    what := tprint("rejections of %", l.name);
    if archive_missing(l) { fail(what, tprint("its archive isn't here. %", how_to_get_archive(l))); return; }
    To_Try :: struct { folder: string; file: string; }
    all: [..] To_Try;
    for folder: folders_with_tests(l) {
        files := test_files_in(folder);
        for files.must_not_compile array_add(*all, .{folder, it});
        for files.must_warn        array_add(*all, .{folder, it});
    }
    if !all.count { pass(tprint("%: it has no such programs", what)); return; }
    chosen: [..] To_Try;
    for all if !parts || it_index % parts == part - 1 array_add(*chosen, it);
    if chosen.count > REJECTIONS_PER_RUN {
        fail(what, tprint("% programs are too many for one run. Do them in parts: 1/%2, 2/%2 and so on", all.count, (all.count + REJECTIONS_PER_RUN - 1) / REJECTIONS_PER_RUN));
        return;
    }
    if !chosen.count { fail(what, tprint("there are only % programs, so part % of % is empty", all.count, part, parts)); return; }

    reader: Compile_Request;
    reader.label  = "check_rejections";
    reader.files  = string.[copy_string(from_anywhere("build_new/check_rejections.jai"))];
    reader.run_in = copy_string(from_anywhere("build_new"));
    reader.name   = "check_rejections";
    made := compile(reader);
    if !made.ok { fail(what, "the program that reads the compiler's messages didn't compile"); return; }

    rules := rules_for_library(l, tests = true);
    for chosen {
        name := in_repository(it.file);
        h := header_of(it.file);
        if h.problem.count     { fail(name, h.problem); continue; }
        if h.skip_reason.count { skip(name, h.skip_reason); continue; }
        if !h.says.count && !h.warns.count { fail(name, "its first line doesn't say what the compiler must say"); continue; }
        r := program_request(l, it.folder, it.file, rules);
        if h.must_not_compile r.name = "";
        print("%1%2\n", REJECTION_BEGINS, name);
        program := compile(r);
        print("%1%2\n", REJECTION_ENDS, name);
        if h.warns.count compare_output(l, it.folder, name, it.file, program, rules, h);
        else if program.ok fail(name, "it compiles, and must not");
        else reject(name);
    }
    print("\nNow check why they were rejected, with this run's output in a file, and before the next run or part, which deletes this program:\nCHECK WITH %1 <that file> %2\n", made.path, results_path);
}

// "3/10" is 3 and 10.
part_and_parts :: (word: string) -> part: int, parts: int, ok: bool {
    slash := find_byte(word, #char "/");
    if slash < 0 return 0, 0, false;
    part  := whole_number(cut(word, 0, slash));
    parts := whole_number(from(word, slash + 1));
    return part, parts, part >= 1 && parts >= part;
}
