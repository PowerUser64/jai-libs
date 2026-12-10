// A plugin for tests of a preset set from an editor: its editor's first pass sets each of 104 parameters, four times,
// as gestures of their own, more edits in one pass than any fixed queue that would suit a small plugin.
#import "Basic";
#import "audio-plugin";
#import "audio-plugin/gui";

Trio :: struct {
    a: float = 0.5; @Param(min=0,max=1)
    b: float = 0.5; @Param(min=0,max=1)
    c: float = 0.5; @Param(min=0,max=1)
}

Storm :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.audio-plugin.storm", name = "Storm", vendor = "jai-libs", version = "0.1.0"};
    gain: float = 1; @Param(min=0,max=4)
    level: float = 0; @Param(min=0,max=1)
    trios: [34] Trio; @Param_Group(name=T)
    EDITOR_SIZE :: int.[100, 50];
    done: bool;
    process :: (s: *Storm, block: *Process_Block) {
        for c: 0..block.outputs.count - 1 for i: 0..block.frames - 1 block.outputs[c][i] = block.inputs[c][i] * s.gain;
    }
    editor :: (s: *Storm, ui: *Ui) {
        clear(ui.canvas, ui.theme.background);
        if s.done return;
        s.done = true;
        for 1..4 for 0..ui.params.count - 1 set_param(ui, it, 0.25);
    }
}
#insert #run export_plugin(Storm, .{formats = .[.CLAP, .VST3]});
