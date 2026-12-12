// Question: can a macro declared inside a procedure use that procedure's variables by name? sherpa-onnx's
// transcribe_streaming and spot_keywords, and midi's file reader, do.
#import "Basic";
main :: () {
    total := 4;
    add :: (n: int) #expand { total += n; }
    add(3);
    if total == 7 print("PASS local_macro_names\n");
    else print("FAIL local_macro_names: %\n", total);
}
