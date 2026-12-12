// test: compile_fail("has 40 sidechain channels; 0 to 32 are allowed")
// More sidechain channels than a port may have.
#import "audio-plugin";
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs", sidechain_inputs = 40};
    process :: (b: *Bad, block: *Process_Block) {}
}
#run make_plugin_class(Bad);
main :: () {}
