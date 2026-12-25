// examples/faust_reverb's archives, which tools/faust_aot.jai made, against libfaust's own JIT and interpreter, sample for sample: tests/faust_aot_check/against_libfaust.jai says how. That's a
// program of its own, which links libfaust, and the build makes it before the tests (tests_need). It needs bindings/faust's archive, which audio-plugin doesn't: get it with
//     jaic build_new.jai - libs faust
// Without it this is skipped, saying so. CI has it.
#import "Basic";
#import "Process";
#import "Extensions/Testing";
// find_built is helper/built.jai, which clap.jai loads for every test in this folder.

the_faust_reverb_is_what_libfaust_makes :: (t: *Test) {
    by_build, program, problem := find_built("tests/faust_aot_check/check");
    if !by_build skip(t, "the build makes the program that compares, so run it with `jaic build_new.jai - test audio-plugin`");
    if !Faust_Here_For_Test.HAS_FAUST skip(t, tprint("bindings/faust/lib/% isn't here: get it with `jaic build_new.jai - libs faust`", Faust_Here_For_Test.FAUST_PLATFORM));
    expect(problem == "", problem);
    _, _, reverb_problem := find_built("examples/faust_reverb/build", tprint("%../examples/faust_reverb/Reverb.clap", #filepath));
    expect(reverb_problem == "", reverb_problem);
    if problem || reverb_problem return;
    result, out, err := run_command(program, capture_and_return_output = true,, temp);
    print("%", out);   // how close they are, for `show`
    expect(result.type == .EXITED && result.exit_code == 0, tprint("the comparison failed (%, %): see what it printed\n%", result.type, result.exit_code, err));
} @test

#scope_file
Faust_Here_For_Test :: #import,dir "faust_aot_check/faust_here";
