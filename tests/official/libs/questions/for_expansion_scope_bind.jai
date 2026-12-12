// Question: does the five-parameter for_expansion with #scope_bind and #insert,scope work? midi and ebur128 use it. (The
// three-parameter form with backticks works: probe diff_scope_file_for_expansion_official_form.)
#import "Basic";
Three :: struct { values: [3] int = .[1, 2, 3]; }
for_expansion :: (t: Three, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
    for i: 0..2 {
        it := t.values[i];
        it_index := i;
        #scope_bind(iterators)(it, it_index);
        #insert,scope(body_scope) body;
    }
}
main :: () {
    t: Three;
    sum := 0;
    for t sum += it * 10 + it_index;
    if sum == 63 print("PASS for_expansion_scope_bind: %\n", sum);
    else         print("FAIL for_expansion_scope_bind: %, expected 63\n", sum);
}
