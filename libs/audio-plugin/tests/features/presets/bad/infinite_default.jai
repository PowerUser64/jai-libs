// test: compile_fail("x starts at inf, which isn't a number a parameter can hold")
// A default that isn't a number a parameter can hold.
#import "Math";
#import "audio-plugin";
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs"};
    x: float = FLOAT32_INFINITY; @Param(min=0,max=1)
    process :: (b: *Bad, block: *Process_Block) {}
}
#run make_plugin_class(Bad);
main :: () {}
