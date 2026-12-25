// test: compile_fail("preset "State" sets bands[1].note, which isn't a parameter")
// A field in a group that isn't a parameter.
#import "audio-plugin";
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs"};
    gain_db: float = 0; @Param(min=-60,max=24)
    meter: float;       @Param(readonly)
    off := false;       @Param(bypass)
    sample_length: int;
    bands: [2] Bad_Band; @Param_Group(name=Band)
    PRESETS :: Plugin_Preset(Bad).[
        .{"State", .{bands = .[.{}, .{note = 1}]}},
    ];
    process :: (b: *Bad, block: *Process_Block) {}
}
Bad_Band :: struct { level: float; @Param
    note: int; }
Other :: struct { x: float; }
#run make_plugin_class(Bad);
main :: () {}
