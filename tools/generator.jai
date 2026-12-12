// What the generators, bindings/*/tools/generate.jai, have in common with each other and with the compiler's own Bindings_Generator. Each loads this file in place of importing that module:
//     #load "../../../tools/generator.jai";
//
// Jacket and the official compiler each have a Bindings_Generator of their own. What has to differ between them in a generator goes here. The build's side of it, how a generator is run and
// whether its text can be compared with what's in git, is in build_new/generator.jai.
#import "Bindings_Generator";

// The options to start from. Both compilers' modules have these two (rounds 6 and 8 on the official compiler).
usual_options :: () -> Generate_Bindings_Options {
    o: Generate_Bindings_Options;
    o.generate_library_declarations = false;   // c/link.jai picks the archive for each platform. Some bindings have nothing to link
    o.add_generator_command = false;           // it would put this program's name in the file, and on the official compiler this machine's folders
    return o;
}
