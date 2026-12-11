// Needs no model. Run from the binding's folder:
//   jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
#import "Basic";
#import "Math";
#import "sherpa-onnx";

main :: () {
    print("sherpa-onnx % on onnxruntime %\n", sherpa_version(), sherpa_onnxruntime_version());

    // A second of a 440 Hz tone, there and back through a WAV file.
    rate := 16000;
    tone := NewArray(rate, float32);
    defer array_free(tone);
    for *tone it.* = 0.5 * sin(2 * PI * 440 * cast(float32) it_index / cast(float32) rate);

    error := write_wave("hello.wav", tone, rate);
    if error {
        print("%\n", error);
        exit(1);
    }
    wave:, error = read_wave("hello.wav");
    if error {
        print("%\n", error);
        exit(1);
    }
    defer close(*wave);
    print("read back % samples at % Hz\n", wave.samples.count, wave.sample_rate);

    // Halve the rate.
    resampler:, error = open_resampler(rate, rate / 2);
    if error {
        print("%\n", error);
        exit(1);
    }
    defer close(*resampler);
    halved:, error = resample(resampler, wave.samples, flush = true);
    if error {
        print("%\n", error);
        exit(1);
    }
    defer array_free(halved);
    print("resampled to % samples\n", halved.count);
}
