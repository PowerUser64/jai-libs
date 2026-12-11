// Question: does File_Utilities have delete_directory_tree, taking a path and returning a bool? The build clears its own
// unpacking folders with it. This only compiles a call: nothing calls the procedure it is in, so nothing is deleted.
#import "Basic";
#import "File_Utilities";

ID :: "name_delete_directory_tree";

never_called :: (path: string) -> bool {
    ok := delete_directory_tree(path);
    return ok;
}

main :: () {
    procedure := never_called;  // makes sure it is type-checked
    if procedure != null print("PASS %: the call compiles (it was not run)\n", ID);
    else print("FAIL %: no procedure\n", ID);
}
