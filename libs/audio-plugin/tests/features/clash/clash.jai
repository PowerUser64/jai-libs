// A plugin that wants MIDI controllers in VST3 and has a parameter whose id is one of those they use: 2^31 - 2080, the
// first. The factory must refuse it, saying which.
#import "audio-plugin";
Clash :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.audio-plugin.clash", name = "Clash", vendor = "jai-libs", midi_controllers = true, note_input = true};
    gain: float = 1; @Param(min=0,max=2,id=2147481568)
    process :: (c: *Clash, block: *Process_Block) {}
}
#insert #run export_plugin(Clash, .{formats = .[.VST3]});
