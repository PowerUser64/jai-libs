// test: compile_fail("B has 17 per_voice parameters; a Voice_Modulation holds 16")
#import "audio-plugin";
Band :: struct { level: float; @Param(per_voice)
}
Bad :: struct { INFO :: Plugin_Info.{id = "a.b", name = "B", vendor = "v", kind = .INSTRUMENT}; bands: [17] Band; @Param_Group
    event :: (b: *Bad, e: *Plugin_Event) {}
    process :: (b: *Bad, block: *Process_Block) {} }
main :: () { make_plugin_class(Bad); }
