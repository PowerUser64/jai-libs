// Doesn't compile, on purpose: more sidechain channels than a port may have. tests/features.jai checks the message.
#import "audio-plugin";
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs", sidechain_inputs = 40};
    process :: (b: *Bad, block: *Process_Block) {}
}
#run make_plugin_class(Bad);
main :: () {}
