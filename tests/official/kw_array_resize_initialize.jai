// Question: does array_resize take a parameter named "initialize", called by keyword as the repository does? The repository passes false; this passes true so the result can be checked.
// Round 4: keyword arguments to standard-library procedures (a survey of the repository's calls). A compile failure
// means the name is wrong there. The program computes a value and prints it with PASS.
#import "Basic";

ID :: "kw_array_resize_initialize";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    a: [..] int;
    array_resize(*a, 5, initialize = true);
    sum := 0;
    for a sum += it;
    if a.count == 5 && sum == 0 print("PASS %: 5 elements, zeroed\n", ID);
    else print("FAIL %: count %, sum %\n", ID, a.count, sum);
}
