// Question: does copy_commonly_propagated_fields(from, *to) exist and run in a metaprogram? (BUILD_PLAN.md's
// build_program; verified in raylib-jai's commented-out code.) Jacket: yes.
#import "Basic";
#import "Compiler";

ID :: "copy_fields";

#run {
    from := get_build_options();
    to: Build_Options = from;
    to.import_path = .[];
    copy_commonly_propagated_fields(from, *to);
    print("PASS %\n", ID);
}

main :: () {}
