// Question: does the Atomics module have atomic_add and compare_and_swap? (realtime and audio-plugin use them.)
#import "Basic";
#import "Atomics";

ID :: "atomics_add_cas";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    v: s64 = 1;
    atomic_add(*v, 2);
    swapped := compare_and_swap(*v, 3, 10);
    if v == 10 && swapped print("PASS %\n", ID);
    else print("FAIL %: v=% swapped=%\n", ID, v, swapped);
}
