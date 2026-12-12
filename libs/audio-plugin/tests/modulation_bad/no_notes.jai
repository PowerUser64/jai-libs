// test: compile_fail("level is marked per_voice, and B takes no notes")
#import "audio-plugin";
Bad :: struct { INFO :: Plugin_Info.{id = "a.b", name = "B", vendor = "v"}; level: float; @Param(per_voice)
    event :: (b: *Bad, e: *Plugin_Event) {}
    process :: (b: *Bad, block: *Process_Block) {} }
main :: () { make_plugin_class(Bad); }
