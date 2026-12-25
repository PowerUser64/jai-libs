// test: compile_fail("preset "Over" sets third to 0.333333373, outside its range 0 to 0.333333343")
// A value one float above the end of its range, an end a float can't hold exactly
// (0.33333334 is 0.3333333433 as a float; the next float up is 0.3333333731).
#import "audio-plugin";
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs"};
    third: float = 0; @Param(min=0,max=0.33333334)
    PRESETS :: Plugin_Preset(Bad).[
        .{"At", .{third = 0.33333334}},
        .{"Over", .{third = cast(float) 0.33333337}},
    ];
    process :: (b: *Bad, block: *Process_Block) {}
}
#run make_plugin_class(Bad);
main :: () {}
