// Compiles a Faust program from a string and runs it for one block.
#import "Basic";
#import "faust";

main :: () {
    print("libfaust %\n", faust_version());

    dsp, error := compile_dsp(#string END
        declare name "half";
        process = _ * 0.5;
    END);
    if error {
        print("compile error: %\n", error);
        exit(1);
    }
    defer close(*dsp);
    print("% in, % out, at % Hz\n", dsp.num_inputs, dsp.num_outputs, dsp.sample_rate);

    input := float32.[1, 2, 3, 4];
    output: [4] float32;
    compute(*dsp, .[input], .[output]);
    print("%\n", output); // [0.5, 1, 1.5, 2]
}
