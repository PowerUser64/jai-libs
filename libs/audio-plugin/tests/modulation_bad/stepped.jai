// test: compile_fail("steps is marked per_voice, so a host must be able to modulate it")
#import "audio-plugin";
Bad :: struct { INFO :: Plugin_Info.{id = "a.b", name = "B", vendor = "v", kind = .INSTRUMENT}; steps: s32 = 1; @Param(min=0,max=4,per_voice)
    event :: (b: *Bad, e: *Plugin_Event) {}
    process :: (b: *Bad, block: *Process_Block) {} }
main :: () { make_plugin_class(Bad); }
