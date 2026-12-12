// test: compile_fail("preset "Loud" sets gain_db to 100, outside its range -60 to 24")
// A value outside its range.
#import "audio-plugin";
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs"};
    gain_db: float = 0; @Param(min=-60,max=24)
    meter: float;       @Param(readonly)
    off := false;       @Param(bypass)
    sample_length: int;
    bands: [2] Bad_Band; @Param_Group(name=Band)
    PRESETS :: Plugin_Preset(Bad).[
        .{"Fine", .{gain_db = 24}},
        .{"Loud", .{gain_db = 100}},
    ];
    process :: (b: *Bad, block: *Process_Block) {}
}
Bad_Band :: struct { level: float; @Param
    note: int; }
Other :: struct { x: float; }
#run make_plugin_class(Bad);
main :: () {}
