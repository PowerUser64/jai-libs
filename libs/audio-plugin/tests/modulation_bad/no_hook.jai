// test: compile_fail("level is marked per_voice, so the plugin needs an `event` procedure")
#import "audio-plugin";
Bad :: struct { INFO :: Plugin_Info.{id = "a.b", name = "B", vendor = "v", kind = .INSTRUMENT}; level: float; @Param(per_voice)
    process :: (b: *Bad, block: *Process_Block) {} }
main :: () { make_plugin_class(Bad); }
