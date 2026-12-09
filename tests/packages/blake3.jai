// Against the blake3 package, with a known vector, and on linux-x64 at compile time too: that needs the .so it ships.
#import "Basic";
#import "blake3";

EMPTY :: "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262";

#if OS == .LINUX && CPU == .X64 {
    AT_COMPILE_TIME :: #run to_hex(hash(""));
    #assert(AT_COMPILE_TIME == EMPTY);
}

main :: () {
    assert(to_hex(hash("")) == EMPTY);
    print("blake3 %\n", to_hex(hash("")));
}
