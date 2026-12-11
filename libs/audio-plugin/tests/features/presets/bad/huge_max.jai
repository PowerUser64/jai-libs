// Doesn't compile, on purpose: a float parameter's max beyond what a float holds (1e39 is infinite as a float, which
// no format can advertise). tests/presets.jai checks the message.
#import "audio-plugin";
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs"};
    x: float = 1; @Param(min=0,max=1e39)
    process :: (b: *Bad, block: *Process_Block) {}
}
#run make_plugin_class(Bad);
main :: () {}
