// test: compile_fail("x has min -1e+39, which a float can't hold")
// A float parameter's min beyond what a float holds.
#import "audio-plugin";
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs"};
    x: float = 1; @Param(min=-1e39,max=2)
    process :: (b: *Bad, block: *Process_Block) {}
}
#run make_plugin_class(Bad);
main :: () {}
