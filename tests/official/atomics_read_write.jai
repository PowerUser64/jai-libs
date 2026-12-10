// Question: does the Atomics module have atomic_read and atomic_write? (11 and 5 lines.)
#import "Basic";
#import "Atomics";

ID :: "atomics_read_write";

main :: () {
    v: s64 = 0;
    atomic_write(*v, 6);
    x := atomic_read(*v);
    if x == 6 print("PASS %\n", ID);
    else print("FAIL %: read %\n", ID, x);
}
