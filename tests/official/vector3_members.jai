// Question: how many members does type_info show for Math's Vector3, and do any share memory? A @json member stores each of them, so
// the same struct would be stored as different text if this isn't the same on both compilers. Prints numbers only.
#import "Basic";
#import "Math";

ID :: "vector3_members";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    count, shared := 0;
    end := 0;
    for type_info(Vector3).members {
        if it.flags & .CONSTANT continue;
        count += 1;
        if it.offset_in_bytes < end shared += 1;
        end = max(end, it.offset_in_bytes + it.type.runtime_size);
    }
    print("INFO %: % members, % of them over others\n", ID, count, shared);
}
