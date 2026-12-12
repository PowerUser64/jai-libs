// Question: can a polymorphic procedure of a named import be given a name of one's own, `add :: B.array_add;`, and be called by it, also with `,,`
// and a Type argument? The ORM gives out its JSON procedures so.
#import "Basic";
B :: #import "Basic";

ID :: "polymorph_alias";

add    :: B.array_add;
make   :: B.NewArray;
Buffer :: B.String_Builder;

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    list: [..] int;
    add(*list, 5);
    made := make(3, u8,, temp);
    b: Buffer;
    append(*b, "x");
    if list.count == 1 && list[0] == 5 && made.count == 3 && builder_to_string(*b) == "x" print("PASS %\n", ID);
    else print("FAIL %: % items, % made\n", ID, list.count, made.count);
}
