// A plugin for tests of System Exclusive messages through the formats: a MIDI effect that answers each SysEx it hears
// with F0 7D, the bytes between its F0 and F7 in reverse order, and F7, sent from the hook at the message's own sample.
// The answer is written in a buffer of the plugin's own, which is overwritten with 0x55 as soon as it's sent, so only a
// copy made by the core can reach the host intact. Bypassed, the core passes SysEx on as it came.
#import "Basic";
#import "audio-plugin";

Sysex :: struct {
    INFO :: Plugin_Info.{
        id = "org.jai-libs.audio-plugin.sysex",
        name = "Sysex",
        vendor = "jai-libs",
        version = "0.1.0",
        kind = .NOTE_EFFECT,
        audio_inputs = 0,
        audio_outputs = 0,
        features = .["utility"],
    };

    bypass := false;    @Param(bypass)

    answer: [512] u8;

    event :: (using s: *Sysex, e: *Plugin_Event, block: *Process_Block) {
        if e.kind != .SYSEX || e.sysex.count >= answer.count return;
        n := e.sysex.count;
        answer[0] = 0xF0;
        answer[1] = 0x7D;
        for i: 1..n - 2 answer[1 + i] = e.sysex[n - 1 - i];
        answer[n] = 0xF7;
        reply := e.*;
        reply.sysex = array_view(answer, 0, n + 1);
        send_event(block, reply);
        memset(answer.data, 0x55, answer.count);
    }

    process :: (s: *Sysex, block: *Process_Block) {}
}

#insert #run export_plugin(Sysex, .{formats = .[.CLAP, .VST3, .AU, .LV2]});
