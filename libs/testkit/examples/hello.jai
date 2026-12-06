// The smallest program using testkit's measurements outside a test. Build from libs/testkit:
//     jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello
#import "Basic";
#import "testkit";

main :: () {
    tone := signal_sine(4800, 1000, 48000, amplitude = 0.5);
    defer array_free(tone);
    frequency, amplitude := signal_dominant_frequency(tone, 48000);
    print("testkit %: a 1000 Hz tone at 0.5 measures % Hz, amplitude %, RMS % dB\n", testkit_version(), frequency, amplitude, signal_rms_db(tone));
}
