// The raw module, imported beside the library, has the same types as the library's own.
#import "Basic";
#import "faust";
C :: #import "faust/c";
main :: () {
    faust_lib_context();
    input := C.CsigInput(0);
    factory, error := compile_factory_from_signals("x", .[input]);
    defer close(*factory);
    print("%\n", ifx factory.handle then "compiled" else error);
}
