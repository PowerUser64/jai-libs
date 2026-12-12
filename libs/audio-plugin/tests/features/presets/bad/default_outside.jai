// test: compile_fail("over starts at 1.30000007, outside its range 0.699999988 to 1.29999995")
// A default one float above a max a float can't hold (1.3 is 1.2999999523 as a float;
// the next float up is 1.3000000715), next to a default at a min it can't hold either, which is in range.
// The message must give 9 significant digits to show which side it's on.
#import "audio-plugin";
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs"};
    at_min: float = 0.7;                    @Param(min=0.7,max=1.3)
    over: float = cast(float) 1.30000007;   @Param(min=0.7,max=1.3)
    process :: (b: *Bad, block: *Process_Block) {}
}
#run make_plugin_class(Bad);
main :: () {}
