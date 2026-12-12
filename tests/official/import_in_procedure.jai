// Question: is a module imported inside a polymorphic procedure that is never called left alone, even one that doesn't exist?
// The ORM imports its JSON module that way. If this doesn't compile, every program that imports the ORM needs that module.
#import "Basic";

ID :: "import_in_procedure";

never_called :: (value: $T) {
    Missing :: #import "Surely_No_Such_Module_1234";
    Missing.nothing(value);
}

main :: () { print("PASS %: the import in a procedure nobody calls was left alone\n", ID); }
