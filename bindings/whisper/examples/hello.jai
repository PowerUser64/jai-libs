// Says what whisper.cpp is and runs on, without a model. For transcribing, see transcribe_file.jai.
//   jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && examples/hello.bin
#import "Basic";
#import "ggml";
#import "whisper";

main :: () {
    print("whisper.cpp %, on ggml % with the % CPU variant\n", whisper_version(), ggml_version(), ggml_cpu_variant());
    print("% languages:", whisper_language_count());
    for 0..whisper_language_count() - 1 print(" %", whisper_language_code(it));
    print("\n");
    de := whisper_language_id("de");
    print("\"de\" is %, %\n", de, whisper_language_name(de));
    assert(whisper_language_code(de) == "de");
}
