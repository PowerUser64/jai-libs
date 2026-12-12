// Question: can a constant array of u64 with values above 2^63, and a constant string, be indexed by a variable at run time?
// The JSON code's table of powers of ten is one.
#import "Basic";

ID :: "constant_array_indexed";

TABLE :: u64.[
    0xeef453d6923bd65a, 0x113faa2906a13b3f,
    0x9558b4661b6565f8, 0x4ac7ca59a424c507,
];
HEX :: "0123456789abcdef";

pick :: (i: int) -> u64, u8 { return TABLE[i * 2], HEX[i + 10]; }

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    sum: u64;
    letters: [2] u8;
    for 0..1 {
        value, letter := pick(it);
        sum ^= value;
        letters[it] = letter;
    }
    if sum == 0x7bace7b0895eb3a2 && letters[0] == #char "a" && letters[1] == #char "b" print("PASS %\n", ID);
    else print("FAIL %: % % %\n", ID, sum, letters[0], letters[1]);
}
