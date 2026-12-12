// test: compile_fail("level is marked per_voice, so a host must be able to modulate it")
#import "audio-plugin";
Bad :: struct { INFO :: Plugin_Info.{id = "a.b", name = "B", vendor = "v", kind = .INSTRUMENT}; level: float; @Param(per_voice,no_modulation)
    event :: (b: *Bad, e: *Plugin_Event) {}
    process :: (b: *Bad, block: *Process_Block) {} }
main :: () { make_plugin_class(Bad); }
