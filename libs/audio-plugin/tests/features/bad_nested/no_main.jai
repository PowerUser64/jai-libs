// test: compile_fail("has a sidechain with no main audio input")
// A sidechain with no main input.
#import "audio-plugin";
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs", audio_inputs = 0, sidechain_inputs = 1};
    process :: (b: *Bad, block: *Process_Block) {}
}
#run make_plugin_class(Bad);
main :: () {}
