// Question: does the Atomics module have atomic_load and atomic_store? (The repository's most used atomics: 28 and
// 21 lines.)
#import "Basic";
#import "Atomics";

ID :: "atomics_load_store";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    v: s64 = 0;
    atomic_store(*v, 5);
    x := atomic_load(*v);
    if x == 5 print("PASS %\n", ID);
    else print("FAIL %: read %\n", ID, x);
}
