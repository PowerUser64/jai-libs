// Question: does the Atomics module have atomic_exchange? (5 lines.)
#import "Basic";
#import "Atomics";

ID :: "atomics_exchange";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    v: s64 = 1;
    old := atomic_exchange(*v, 9);
    if old == 1 && v == 9 print("PASS %\n", ID);
    else print("FAIL %: old=% v=%\n", ID, old, v);
}
