// An instrument whose output is the key held, over 127, and 0 when none is: so a test reading the output sees each
// note on and off at its sample. For tests/standalone.jai's MIDI file checks.
#import "audio-plugin";

Keys :: struct {
    INFO :: Plugin_Info.{
        id = "org.jai-libs.audio-plugin.standalone-keys",
        name = "Keys",
        vendor = "jai-libs",
        kind = .INSTRUMENT,
        audio_inputs = 0,
        audio_outputs = 1,
    };

    level: float = 1; @Param(min=0,max=1)
    held: float;

    process :: (k: *Keys, block: *Process_Block) {
        for i: 0..block.frames - 1 block.outputs[0][i] = k.held * k.level;
    }

    event :: (k: *Keys, e: *Plugin_Event) {
        if e.kind == .NOTE_ON  k.held = e.note.key / 127.0;
        if e.kind == .NOTE_OFF k.held = 0;
    }
}

#insert #run export_plugin(Keys, .{formats = .[.STANDALONE]});
