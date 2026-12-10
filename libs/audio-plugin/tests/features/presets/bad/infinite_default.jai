// Doesn't compile, on purpose: a default that isn't a number a parameter can hold. tests/presets.jai checks the message.
#import "Math";
#import "audio-plugin";
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs"};
    x: float = FLOAT32_INFINITY; @Param(min=0,max=1)
    process :: (b: *Bad, block: *Process_Block) {}
}
#run make_plugin_class(Bad);
main :: () {}
