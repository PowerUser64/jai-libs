// A plugin for tests of a host resizing its editor: a layout of its own, with limits, that fills what it's given.
#import "Basic";
#import "audio-plugin";
#import "audio-plugin/gui";

Resizing_Plugin :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.audio-plugin.resizing", name = "Resizing", vendor = "jai-libs", version = "0.1.0"};
    gain: float = 1; @Param(min=0,max=2)
    EDITOR_SIZE :: int.[300, 200];
    EDITOR_LIMITS :: int.[200, 100, 600, 400];
    process :: (p: *Resizing_Plugin, block: *Process_Block) {
        for c: 0..block.outputs.count - 1 for i: 0..block.frames - 1 block.outputs[c][i] = block.inputs[c][i] * p.gain;
    }
    editor :: (p: *Resizing_Plugin, ui: *Ui) {
        clear(ui.canvas, ui.theme.background);
        knob(ui, "gain", (ui.width - KNOB_SIZE) / 2, (ui.height - KNOB_SIZE) / 2);
    }
}
#insert #run export_plugin(Resizing_Plugin, .{formats = .[.CLAP, .VST3, .AU]});
