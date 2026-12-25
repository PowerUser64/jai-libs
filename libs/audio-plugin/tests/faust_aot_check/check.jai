// Examples/faust_reverb's archives against libfaust's own compilers, sample for sample: against_libfaust.jai. That needs bindings/faust's archive, which plugins
// never do and the build doesn't fetch for audio-plugin, so without it this program only says so. It's in audio-plugin's `tests_need`, and tests/faust_aot.jai runs it.
#import "Basic";

#scope_file
Faust_Here :: #import,dir "faust_here";
#scope_export

#if Faust_Here.HAS_FAUST #load "against_libfaust.jai";
else main :: () {
    print("faust_aot_check: this was built without bindings/faust/lib/%, so there's no libfaust to compare with\n", Faust_Here.FAUST_PLATFORM);
    exit(1);
}
