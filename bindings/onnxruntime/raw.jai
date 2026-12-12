// The raw C API, as C: see "The raw module" in docs/MAKING_BINDINGS.md. This file is the same in every binding but for the name.
//
// A program that writes `#import "onnxruntime/c"` must get the same module as this library, or handles don't pass between them. The official
// compiler takes a module imported by name and by file for two, so this imports it by name where a program can: where the import path has
// it, and it's this library's own rather than another version's. Elsewhere, as when a program imports this library by its folder, by file.
#scope_module
#if RAW_MODULE_BY_NAME C :: #import "onnxruntime/c";
else C :: #import,file "c/module.jai";

#scope_file
// A constant, and not `#if #run` above: with that, Jacket 0.45.0 couldn't compile a program that imports a second library inside an #if of its own.
RAW_MODULE_BY_NAME :: #run raw_module_is_on_the_import_path("onnxruntime/c");

Raw_Basic    :: #import "Basic";
Raw_Compiler :: #import "Compiler";
Raw_File     :: #import "File";

// The first folder of the import path that has it is the one the compiler takes.
raw_module_is_on_the_import_path :: (name: string) -> bool {
    for Raw_Compiler.get_build_options().import_path {
        theirs, found := Raw_File.read_entire_file(Raw_Basic.tprint("%/%/module.jai", it, name), log_errors = false);
        if !found continue;
        ours, here := Raw_File.read_entire_file(Raw_Basic.tprint("%c/module.jai", #filepath));
        return here && theirs == ours;
    }
    return false;
}
