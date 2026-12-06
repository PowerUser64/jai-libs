// The smallest program using dsp. Build from libs/dsp: jaic examples/hello.jai -import_dir .. -exe .build/hello
#import "Basic";
#import "dsp";

main :: () {
    print("dsp %\n", dsp_version());
}
