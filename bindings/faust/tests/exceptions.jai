// libfaust reports a program that doesn't compile by throwing a C++ exception and catching it itself. This does that three times, with a good program after each: the
// smallest check that the archive's own C++ runtime and unwinder work however the program was linked. A program of its own, so that nothing else has run before it.
#import "Basic";
#import "String";
#import "faust";

main :: () {
    for 1..3 {
        broken, error := compile_dsp("process = nonexistent_symbol;");
        if !contains(error, "nonexistent_symbol") { print("round %: the error is \"%\"\n", it, error); exit(1); }
        close(*broken);
        good, good_error := compile_dsp("process = _ * 0.5;");
        if good_error { print("round %: a good program failed: %\n", it, good_error); exit(1); }
        input := float32.[2, 4];
        output: [2] float32;
        if !compute(*good, .[input], .[output]) || output[1] != 2 { print("round %: it computed %\n", it, output); exit(1); }
        close(*good);
    }
    print("threw and caught 3 times\n");
}
