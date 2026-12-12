// Question: do u64 subtraction, addition and multiplication wrap, is >> on u64 unsigned, and may an int give the number of bits?
#import "Basic";

ID :: "u64_arithmetic";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    one: u64 = 1;
    bits := 63;
    top := one << bits;
    small: u64 = 3;
    below := small - 5;
    product := top * 3;
    bytes: [16] u8;
    (cast(*u64) (bytes.data + 3)).* = below;    // Not aligned.
    good := top >> bits == 1 && below == 0xffff_ffff_ffff_fffe && product == top && below + 2 == 0 && bytes[3] == 0xfe && bytes[10] == 0xff;
    if good print("PASS %\n", ID); else print("FAIL %: % % %\n", ID, top, below, product);
}
