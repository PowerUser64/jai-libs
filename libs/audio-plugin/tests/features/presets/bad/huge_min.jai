// Doesn't compile, on purpose: a float parameter's min beyond what a float holds. tests/presets.jai checks the message.
#import "audio-plugin";
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs"};
    x: float = 1; @Param(min=-1e39,max=2)
    process :: (b: *Bad, block: *Process_Block) {}
}
#run make_plugin_class(Bad);
main :: () {}
