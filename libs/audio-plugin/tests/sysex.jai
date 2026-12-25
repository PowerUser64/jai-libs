// System Exclusive messages: the core's SYSEX events, in the core alone and through the test host's CLAP, VST3 and LV2
// sides on tests/sysex/sysex.jai.
//
// What must come out is worked out here, not from the core's code: a whole message is 0xF0, bytes below 0x80, 0xF7 (the
// MIDI 1.0 specification's System Exclusive); the test plugin answers F0 a b c F7 with F0 7D c b a F7; the core keeps
// MAX_SYSEX_BYTES_PER_BLOCK = 65536 bytes of copies a block, so 65000 and 536 fit in one block and 65000 and 537 don't.
#import "Basic";
#import "Extensions/Testing";
#import "vst3";
#import "audio-plugin/host";
Sx :: #import "audio-plugin";

// ---- The core alone

// Sends what `script` says from `process`, each message from a buffer on the stack, overwritten once it's sent.
Sx_Sender :: struct {
    INFO :: Sx.Plugin_Info.{id = "org.jai-libs.test.sysex-sender", name = "Sender", vendor = "jai-libs", kind = .NOTE_EFFECT, audio_inputs = 0, audio_outputs = 0};
    script: [] int;         // the size of each message to send, F0 and F7 included; 0 sends a bad one
    sent: [8] bool;         // what send_event said of each
    heard: int;             // SYSEX events the hook was given
    heard_bytes: [] u8;     // the last one's, as given

    event :: (using s: *Sx_Sender, e: *Sx.Plugin_Event) {
        if e.kind != .SYSEX return;
        heard += 1;
        heard_bytes = e.sysex;
    }

    process :: (using s: *Sx_Sender, block: *Sx.Process_Block) {
        buffer: [70000] u8 = ---;
        for size, i: script {
            n := ifx size then size else 3;
            buffer[0] = 0xF0;
            for k: 1..n - 2 buffer[k] = cast(u8) ((k * 7 + i) % 128);
            buffer[n - 1] = ifx size then cast(u8) 0xF7 else 0x42;
            sent[i] = Sx.send_event(block, .{kind = .SYSEX, sysex = array_view(buffer, 0, n)}, i);
            memset(buffer.data, 0x55, n);
        }
    }
}

// The message Sx_Sender sends as its i-th, of `n` bytes: temporary.
sender_message :: (i: int, n: int) -> [] u8 {
    m := NewArray(n, u8,, temp);
    m[0] = 0xF0;
    for k: 1..n - 2 m[k] = cast(u8) ((k * 7 + i) % 128);
    m[n - 1] = 0xF7;
    return m;
}

Collected :: struct {
    events: [16] Sx.Plugin_Event;
    count: int;
    refuse: bool;       // take nothing, as a full host does
}

collect_sysex :: (data: *void, e: *Sx.Plugin_Event) -> bool {
    c := cast(*Collected) data;
    if c.refuse || c.count == c.events.count return false;
    c.events[c.count] = e.*;
    c.count += 1;
    return true;
}

sender_instance :: (script: [] int) -> *Sx.Plugin_Instance, *Sx_Sender {
    class := New(Sx.Plugin_Class,, temp);
    class.* = Sx.make_plugin_class(Sx_Sender);
    instance := Sx.create_instance(class);
    Sx.activate(instance, 48000, 64);
    s := cast(*Sx_Sender) instance.user;
    s.script = script;
    return instance, s;
}

run_sender :: (instance: *Sx.Plugin_Instance, out: *Collected, events: [] Sx.Plugin_Event = .[]) {
    output := Sx.Event_Output.{out, collect_sysex};
    runner := Sx.begin_block(instance, 64, .[], .[], *output);
    for * events { Sx.advance(*runner, it.time); Sx.deliver(*runner, it); }
    Sx.finish_block(*runner);
}

sent_sysex_is_a_copy_that_lasts_to_the_end_of_the_block :: (t: *Test) {
    instance, s := sender_instance(.[5, 300, 2]);
    defer Sx.destroy_instance(instance);
    out: Collected;
    run_sender(instance, *out);
    expect(s.sent[0] && s.sent[1] && s.sent[2]);
    expect_equal(out.count, 3);
    // The plugin's buffer holds 0x55 now: what the host has is the core's copy, one after the other in its space.
    at := instance.sysex_out.data;
    for i: 0..2 {
        e := out.events[i];
        expect(e.kind == .SYSEX);
        expect_equal(e.time, cast(s32) i);
        expect(same_bytes(e.sysex, sender_message(i, s.script[i])), tprint("message %", i));
        expect(e.sysex.data == at, tprint("message % is where the core keeps copies", i));
        at += s.script[i];
    }
    expect_equal(instance.audio_allocations, 0);
} @test

sysex_that_doesnt_fit_the_block_is_refused :: (t: *Test) {
    instance, s := sender_instance(.[65000, 537, 536]);
    defer Sx.destroy_instance(instance);
    out: Collected;
    run_sender(instance, *out);
    expect(s.sent[0]);
    expect(!s.sent[1], "65000 + 537 is more than 65536");
    expect(s.sent[2], "65000 + 536 is 65536 exactly");
    expect_equal(out.count, 2);
    expect(same_bytes(out.events[1].sysex, sender_message(2, 536)));

    // Each block starts with all of it free again.
    s.script = .[537, 65000];
    out = .{};
    run_sender(instance, *out);
    expect(s.sent[0] && !s.sent[1]);
    expect(same_bytes(out.events[0].sysex, sender_message(0, 537)));

    // A message the host doesn't take gives its room back.
    s.script = .[65000, 536];
    out = .{refuse = true};
    run_sender(instance, *out);
    expect(!s.sent[0] && !s.sent[1]);
    out.refuse = false;
    s.script = .[65000, 536];
    run_sender(instance, *out);
    expect(s.sent[0] && s.sent[1], "nothing of the refused ones kept the room");
    expect_equal(instance.audio_allocations, 0);
} @test

only_whole_sysex_is_sent_or_heard :: (t: *Test) {
    instance, s := sender_instance(.[0, 1, 2]);
    defer Sx.destroy_instance(instance);
    out: Collected;
    run_sender(instance, *out);
    expect(!s.sent[0], "F0 xx 42: no F7 at the end");
    expect(!s.sent[1], "one byte");
    expect(s.sent[2], "F0 F7 is whole, with nothing in it");
    expect_equal(out.count, 1);

    // What the hook is given: only whole messages, and the bytes as they came.
    s.script = .[];
    good := u8.[0xF0, 0x01, 0x7F, 0xF7];
    events := Sx.Plugin_Event.[
        .{kind = .SYSEX, time = 1, sysex = u8.[0xF0, 0x01, 0x80, 0xF7]},     // a status byte inside
        .{kind = .SYSEX, time = 2, sysex = u8.[0x01, 0x02, 0xF7]},           // no F0
        .{kind = .SYSEX, time = 3, sysex = u8.[0xF0, 0x01]},                 // no F7
        .{kind = .SYSEX, time = 4},                                           // nothing
        .{kind = .SYSEX, time = 5, sysex = good},
    ];
    run_sender(instance, *out, events);
    expect_equal(s.heard, 1);
    expect(s.heard_bytes.data == good.data && s.heard_bytes.count == 4);

    // The rule itself.
    expect(Sx.is_sysex(u8.[0xF0, 0xF7]));
    expect(Sx.is_sysex(u8.[0xF0, 0x00, 0x7F, 0xF7]));
    expect(!Sx.is_sysex(u8.[0xF0]));
    expect(!Sx.is_sysex(u8.[0xF7, 0xF0]));
    expect(!Sx.is_sysex(u8.[0xF0, 0xF7, 0xF7]));
} @test

Sx_Quiet :: struct {
    INFO :: Sx.Plugin_Info.{id = "org.jai-libs.test.sysex-quiet", name = "Quiet", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 1, note_input = true};
    sent: bool;
    process :: (q: *Sx_Quiet, block: *Sx.Process_Block) {
        q.sent = Sx.send_event(block, .{kind = .SYSEX, sysex = u8.[0xF0, 0xF7]});
    }
}

a_plugin_that_sends_no_notes_sends_no_sysex :: (t: *Test) {
    class := Sx.make_plugin_class(Sx_Quiet);
    instance := Sx.create_instance(*class);
    defer Sx.destroy_instance(instance);
    Sx.activate(instance, 48000, 16);
    expect_equal(instance.sysex_out.count, 0);
    out: Collected;
    output := Sx.Event_Output.{*out, collect_sysex};
    x, y: [16] float;
    runner := Sx.begin_block(instance, 16, *float.[x.data], *float.[y.data], *output);
    Sx.finish_block(*runner);
    expect(!(cast(*Sx_Quiet) instance.user).sent);
    expect_equal(out.count, 0);
} @test

same_bytes :: (a: [] u8, b: [] u8) -> bool {
    if a.count != b.count return false;
    for a if it != b[it_index] return false;
    return true;
}

// ---- Through the formats, on tests/sysex/sysex.jai

sysex_clap_path :: () -> string { return build("tests/sysex/build.jai", "tests/sysex/Sysex.clap"); }
sysex_lv2_path :: () -> string { sysex_clap_path(); return tprint("%../tests/sysex/Sysex.lv2", #filepath); }

SX_IN :: u8.[0xF0, 0x01, 0x02, 0x03, 0xF7];
SX_OUT :: u8.[0xF0, 0x7D, 0x03, 0x02, 0x01, 0xF7];
SX_BAD :: u8.[0xF0, 0x01, 0x02];
SX_THROUGH :: u8.[0xF0, 0x11, 0x22, 0xF7];

// A 300-byte message and the plugin's answer to it, which is longer than any 3-byte event.
long_sysex :: () -> [] u8, [] u8 {
    m := NewArray(300, u8,, temp);
    m[0] = 0xF0;
    for 1..298 m[it] = cast(u8) ((it * 5) % 128);
    m[299] = 0xF7;
    a := NewArray(301, u8,, temp);
    a[0] = 0xF0; a[1] = 0x7D;
    for i: 1..298 a[1 + i] = m[299 - i];
    a[300] = 0xF7;
    return m, a;
}

sysex_in_every_format :: (t: *Test) {
    begin_building(t);
    clap_sysex();
    vst3_sysex();
    lv2_sysex();
} @test

clap_sysex :: () {
    library, error := open_clap(sysex_clap_path());
    defer close(*library);
    assert(error == "", "%", error);
    plugin, plugin_error := create_plugin(*library, "org.jai-libs.audio-plugin.sysex", 48000, 64);
    defer close(*plugin);
    assert(plugin_error == "", "%", plugin_error);

    send_sysex(plugin, SX_IN, 5, port = 0);
    send_sysex(plugin, SX_BAD, 7);
    expect(process(plugin, .[], .[], 64));
    expect_equal(plugin.received.count, 1);
    if plugin.received.count == 1 {
        r := plugin.received[0];
        expect_equal(r.type, cast(u16) C.CLAP_EVENT.MIDI_SYSEX);
        expect_equal(r.time, 5);
        expect(same_bytes(r.sysex, SX_OUT), tprint("CLAP answer %", r.sysex));
    }
    long, answer := long_sysex();
    send_sysex(plugin, long, 63);
    expect(process(plugin, .[], .[], 64));
    expect(plugin.received.count == 1 && same_bytes(plugin.received[0].sysex, answer) && plugin.received[0].time == 63);

    // Bypassed, it goes out as it came.
    set_param(plugin, plugin.params[find_param(plugin, "Bypass")].id, 1);
    send_sysex(plugin, SX_THROUGH, 9);
    expect(process(plugin, .[], .[], 64));
    expect(plugin.received.count == 1 && same_bytes(plugin.received[0].sysex, SX_THROUGH) && plugin.received[0].time == 9);
}

vst3_sysex :: () {
    library, error := open_vst3(vst3_beside(sysex_clap_path()));
    defer close(*library);
    assert(error == "", "%", error);
    plugin, plugin_error := create_plugin(*library, library.classes[0].cid, 48000, 64);
    defer close(*plugin);
    assert(plugin_error == "", "%", plugin_error);

    received_bytes :: (e: Vst3.Event) -> [] u8 {
        if e.type != cast(u16) Vst3.Event_EventTypes.kDataEvent || e.data.type != cast(u32) Vst3.DataEvent_DataTypes.kMidiSysEx return .[];
        return .{cast(s64) e.data.size, e.data.bytes};
    }
    send_sysex(plugin, SX_IN, 5);
    send_sysex(plugin, SX_BAD, 7);
    expect(process(plugin, .[], .[], 64));
    expect_equal(plugin.received.count, 1);
    // Read after process has returned: the core's copy, which lasts until the next block.
    if plugin.received.count == 1 {
        expect_equal(plugin.received[0].sampleOffset, 5);
        expect(same_bytes(received_bytes(plugin.received[0]), SX_OUT), tprint("VST3 answer %", received_bytes(plugin.received[0])));
    }
    long, answer := long_sysex();
    send_sysex(plugin, long, 63);
    expect(process(plugin, .[], .[], 64));
    expect(plugin.received.count == 1 && same_bytes(received_bytes(plugin.received[0]), answer));

    bypass_id: u32;
    for plugin.params if it.title == "Bypass" bypass_id = it.id;
    set_param(plugin, bypass_id, 1);
    send_sysex(plugin, SX_THROUGH, 9);
    expect(process(plugin, .[], .[], 64));
    expect(plugin.received.count == 1 && same_bytes(received_bytes(plugin.received[0]), SX_THROUGH) && plugin.received[0].sampleOffset == 9);
}

lv2_sysex :: () {
    library, error := open_lv2(sysex_lv2_path());
    defer close(*library);
    assert(error == "", "%", error);
    plugin, plugin_error := create_lv2_plugin(*library, 48000, 64);
    defer close(*plugin);
    assert(plugin_error == "", "%", plugin_error);

    send_lv2_sysex(plugin, SX_IN, 5);
    send_lv2_sysex(plugin, SX_BAD, 7);
    process(plugin, .[], .[], 64);
    expect_equal(plugin.received.count, 1);
    if plugin.received.count == 1 {
        expect_equal(plugin.received[0].frame, 5);
        expect(same_bytes(plugin.received[0].sysex, SX_OUT), tprint("LV2 answer %", plugin.received[0].sysex));
    }
    long, answer := long_sysex();
    send_lv2_sysex(plugin, long, 63);
    process(plugin, .[], .[], 64);
    expect(plugin.received.count == 1 && same_bytes(plugin.received[0].sysex, answer));

    set_control(plugin, "bypass", 1);
    send_lv2_sysex(plugin, SX_THROUGH, 9);
    process(plugin, .[], .[], 64);
    expect(plugin.received.count == 1 && same_bytes(plugin.received[0].sysex, SX_THROUGH) && plugin.received[0].frame == 9);
}
