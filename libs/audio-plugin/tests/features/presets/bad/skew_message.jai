// Doesn't compile, on purpose: a skew centre at min, whose message must give its numbers to 9 significant digits
// (0.3 is 0.300000012 as a float). tests/presets.jai checks the message.
#import "audio-plugin";
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs"};
    x: float = 0.5; @Param(min=0.3,max=1,centre=0.3)
    process :: (b: *Bad, block: *Process_Block) {}
}
#run make_plugin_class(Bad);
main :: () {}
