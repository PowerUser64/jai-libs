// test: compile_fail("x has max 1e+39, which a float can't hold")
// A float parameter's max beyond what a float holds (1e39 is infinite as a float, which
// no format can advertise).
#import "audio-plugin";
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs"};
    x: float = 1; @Param(min=0,max=1e39)
    process :: (b: *Bad, block: *Process_Block) {}
}
#run make_plugin_class(Bad);
main :: () {}
