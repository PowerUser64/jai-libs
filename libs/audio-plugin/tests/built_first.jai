// Whether a test takes a plugin from this run, and not yesterday's: helper/built.jai, which clap.jai loads for all the tests in this folder. Only what it decides, and what it finds in a folder of the test's own.
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Extensions/Testing";

only_what_this_run_built_counts :: () {
    push_allocator(temp);
    LIST :: "tests/probe/build\t\ntests/probe/allocates\t/a b/allocates\n";
    listed, program := in_list(LIST, "tests/probe/build");
    expect(listed && program == "");
    listed, program = in_list(LIST, "tests/probe/allocates");
    expect(listed && program == "/a b/allocates", program);
    for string.["tests/probe", "probe/build", "tests/probe/build\t", "", "tests/probe/allocates2"] { listed, program = in_list(LIST, it); expect(!listed, it); }

    expect_equal(built_problem("a", listed = true, "A.clap", there = true, is_old = false), "");
    expect(contains(built_problem("a", listed = false, "A.clap", there = true, is_old = false), "tests_need"));
    expect(contains(built_problem("a", listed = true, "A.clap", there = false, is_old = false), "A.clap isn't there"));
    expect(contains(built_problem("a", listed = true, "A.clap", there = true, is_old = true), "from an earlier run"));
} @test

// Run by another runner, a test builds nothing itself, and says how to run it with the build.
without_the_build_a_test_says_how_to_run_it :: () {
    problem := not_run_by_the_build("tests/probe/build", "test audio-plugin in=denoise");
    expect(contains(problem, "tests/probe/build") && contains(problem, "JAI_LIBS_BUILT"), problem);
    expect(contains(problem, "jaic build_new.jai - test audio-plugin in=denoise"), problem);
    expect(contains(RUN_THESE_TESTS_WITH, "test audio-plugin") && !contains(RUN_THESE_TESTS_WITH, "in="), RUN_THESE_TESTS_WITH);
} @test

a_bundle_is_as_old_as_its_binary :: (t: *Test) {
    push_allocator(temp);
    bundle := tprint("%/A.vst3", temp_dir(t));
    inside := tprint("%/Contents/x86_64-linux", bundle);
    make_directory_if_it_does_not_exist(inside, recursive = true);
    write_entire_file(tprint("%/A.so", inside), "a library, the largest file in its bundle");
    write_entire_file(tprint("%/Contents/moduleinfo.json", bundle), "{}");
    expect(ends_with(largest_file(bundle), "A.so"), largest_file(bundle));
    expect_equal(largest_file(tprint("%/A.so", inside)), tprint("%/A.so", inside));
    empty := tprint("%/Empty.clap", temp_dir(t));
    make_directory_if_it_does_not_exist(empty);
    expect_equal(largest_file(empty), "");
} @test
