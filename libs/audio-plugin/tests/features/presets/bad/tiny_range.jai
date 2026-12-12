// test: compile_fail("preset "Under" sets small to 1.23456772e-07, outside its range 1.23456786e-07 to 0.5")
// A value one float below the start of a range that starts at a tiny number, which the
// message must give to 9 significant digits to show which side it's on.
#import "audio-plugin";
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs"};
    small: float = 0.25; @Param(min=0.00000012345678,max=0.5)
    PRESETS :: Plugin_Preset(Bad).[
        .{"At", .{small = 0.00000012345678}},
        .{"Under", .{small = cast(float) 0.000000123456779}},
    ];
    process :: (b: *Bad, block: *Process_Block) {}
}
#run make_plugin_class(Bad);
main :: () {}
