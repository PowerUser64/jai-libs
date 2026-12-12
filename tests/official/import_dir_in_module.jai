// Question: may a module found by name import a folder inside itself with `#import,dir`, and do that folder's names stay out of the
// program that imports the first? The ORM has its JSON code in such a folder. Compile with -import_dir helpers/modules.
// Files: helpers/modules/Probe_Outer/module.jai, helpers/modules/Probe_Outer/inner/module.jai, helpers/modules/Probe_Outer/inner/more.jai
#import "Basic";
#import "Probe_Outer";

ID :: "import_dir_in_module";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    if outer(20) == 41 && !#exists(inner) && !#exists(Inner) print("PASS %\n", ID);
    else print("FAIL %: % %, inner names visible: % %\n", ID, outer(20), "", #exists(inner), #exists(Inner));
}
