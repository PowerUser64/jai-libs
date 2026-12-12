// au/parts.jai, the parts of the Audio Unit adapter that call nothing of Apple's: a host's transport callbacks, where an input's audio
// comes from, and the size of an editor's view. With hosts made up here, so it runs on every platform. tests/au.jai runs the same through
// real Audio Units, on macOS only.
//
// Expected values are worked out by hand: at 48 kHz, sample 400,000 is 8 1/3 seconds.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "audio-plugin/gui";
Parts :: #import,file "../au/parts.jai";
Parts_C :: #import "audio-unit/c";
Parts_Core :: #import "audio-plugin";

// A host's answers, and how it was asked.
Made_Up_Host :: struct {
    beat: float64 = 12.5;
    tempo: float64 = 90;
    numerator: float32 = 6;
    denominator: u32 = 8;
    bar: float64 = 12;
    playing, recording, looping: u8;
    sample: float64 = 400000;
    loop_start: float64 = 8;
    loop_end: float64 = 16;
    status: [4] s32;    // what each procedure returns: beat and tempo, musical time, transport state and the second form
    calls: [4] int;
}

made_up_callbacks :: (host: *Made_Up_Host) -> Parts_C.HostCallbackInfo {
    return .{
        host,
        (data: *void, beat: *float64, tempo: *float64) -> s32 #c_call {
            h := cast(*Made_Up_Host) data;
            h.calls[0] += 1;
            beat.*, tempo.* = h.beat, h.tempo;
            return h.status[0];
        },
        (data: *void, next: *u32, numerator: *float32, denominator: *u32, bar: *float64) -> s32 #c_call {
            h := cast(*Made_Up_Host) data;
            h.calls[1] += 1;
            next.*, numerator.*, denominator.*, bar.* = 100, h.numerator, h.denominator, h.bar;
            return h.status[1];
        },
        (data: *void, playing: *u8, changed: *u8, sample: *float64, looping: *u8, start: *float64, end: *float64) -> s32 #c_call {
            h := cast(*Made_Up_Host) data;
            h.calls[2] += 1;
            playing.*, changed.*, sample.*, looping.*, start.*, end.* = h.playing, 1, h.sample, h.looping, h.loop_start, h.loop_end;
            return h.status[2];
        },
        (data: *void, playing: *u8, recording: *u8, changed: *u8, sample: *float64, looping: *u8, start: *float64, end: *float64) -> s32 #c_call {
            h := cast(*Made_Up_Host) data;
            h.calls[3] += 1;
            playing.*, recording.*, changed.*, sample.*, looping.*, start.*, end.* = h.playing, h.recording, 1, h.sample, h.looping, h.loop_start, h.loop_end;
            return h.status[3];
        },
    };
}

au_transport_is_what_the_host_answers :: (t: *Test) {
    host := Made_Up_Host.{playing = 1, recording = 1, looping = 1};
    callbacks := made_up_callbacks(*host);
    r := Parts.transport_from_host(*callbacks, 48000);
    expect(r.known && r.playing && r.recording && r.looping);
    expect(r.has_tempo && r.has_beats && r.has_bar && r.has_loop && r.has_seconds && r.has_time_signature);
    expect(r.tempo == 90 && r.beats == 12.5 && r.bar_start == 12 && r.loop_start == 8 && r.loop_end == 16, tprint("%", r));
    expect(r.numerator == 6 && r.denominator == 8, tprint("% / %", r.numerator, r.denominator));
    expect(within(r.seconds, 8 + 1.0 / 3, 1.0e-12), tprint("% seconds", r.seconds));
    expect(host.calls[0] == 1 && host.calls[1] == 1 && host.calls[2] == 0 && host.calls[3] == 1, "the second form replaces the first");

    // Stopped, and not looping: the loop's ends aren't known, whatever the host wrote.
    host = .{};
    r = Parts.transport_from_host(*callbacks, 48000);
    expect(r.known && !r.playing && !r.recording && !r.looping && !r.has_loop && r.loop_end == 0);
} @test

au_transport_without_some_of_the_answers :: (t: *Test) {
    // No callbacks at all.
    none: Parts_C.HostCallbackInfo;
    r := Parts.transport_from_host(*none, 48000);
    expect(!r.known && !r.has_tempo && !r.has_seconds);

    // Each alone: only its part is known.
    host := Made_Up_Host.{playing = 1, recording = 1, looping = 1};
    all := made_up_callbacks(*host);
    one: Parts_C.HostCallbackInfo;
    one.hostUserData = *host;
    one.beatAndTempoProc = all.beatAndTempoProc;
    r = Parts.transport_from_host(*one, 48000);
    expect(r.known && r.has_tempo && r.has_beats && !r.has_bar && !r.has_time_signature && !r.has_seconds && !r.playing);
    one.beatAndTempoProc = null;
    one.musicalTimeLocationProc = all.musicalTimeLocationProc;
    r = Parts.transport_from_host(*one, 48000);
    expect(r.known && !r.has_tempo && !r.has_beats && r.has_bar && r.has_time_signature && !r.has_seconds);
    one.musicalTimeLocationProc = null;
    one.transportStateProc = all.transportStateProc;
    r = Parts.transport_from_host(*one, 48000);
    expect(r.known && !r.has_tempo && !r.has_bar && r.has_seconds && r.playing && r.has_loop && !r.recording, "the first form doesn't say it's recording");

    // An error means no answer, with what it wrote ignored. The first form stands in for the second.
    host.status = .[-1, -1, 0, -1];
    r = Parts.transport_from_host(*all, 48000);
    expect(r.known && !r.has_tempo && r.tempo == 0 && !r.has_beats && r.beats == 0 && !r.has_bar && !r.has_time_signature && r.numerator == 0);
    expect(r.playing && r.has_seconds && !r.recording);
    host.status = .[-1, -1, -1, -1];
    r = Parts.transport_from_host(*all, 48000);
    expect(!r.known && !r.playing && !r.has_seconds);
} @test

au_transport_takes_only_numbers :: (t: *Test) {
    bits: u64 = 0x7FF8_0000_0000_0000;
    nan := (cast(*float64) *bits).*;
    bits = 0x7FF0_0000_0000_0000;
    inf := (cast(*float64) *bits).*;
    for x: float64.[nan, inf, -inf] {
        for field: 0..5 {
            host := Made_Up_Host.{playing = 1, looping = 1};
            callbacks := made_up_callbacks(*host);
            if field == {
                case 0; host.beat = x;
                case 1; host.tempo = x;
                case 2; host.bar = x;
                case 3; host.numerator = cast(float32) x;
                case 4; host.sample = x;
                case 5; host.loop_end = x;
            }
            r := Parts.transport_from_host(*callbacks, 48000);
            expect(r.known && r.playing);
            expect(r.has_beats == (field != 0) && r.has_tempo == (field != 1) && r.has_bar == (field != 2) && r.has_time_signature == (field != 3) && r.has_seconds == (field != 4) && r.has_loop == (field != 5),
                tprint("field % as %: %", field, x, r));
            // A NaN isn't equal to itself, and an infinity less itself isn't 0.
            for float64.[r.beats, r.tempo, r.bar_start, r.seconds, r.loop_start, r.loop_end] expect(it - it == 0, tprint("field % as %: %", field, x, r));
        }
    }
    // A tempo below 0, a time signature of nothing, and a sample rate that gives no seconds.
    host := Made_Up_Host.{tempo = -1, numerator = 0};
    callbacks := made_up_callbacks(*host);
    r := Parts.transport_from_host(*callbacks, 0);
    expect(!r.has_tempo && !r.has_time_signature && !r.has_seconds);
    host = .{denominator = 0};
    r = Parts.transport_from_host(*callbacks, 48000);
    expect(r.has_tempo && !r.has_time_signature);
} @test

au_host_callbacks_of_any_length :: (t: *Test) {
    host: Made_Up_Host;
    all := made_up_callbacks(*host);
    expect_equal(size_of(Parts_C.HostCallbackInfo), 40);
    whole := Parts.read_host_callbacks(*all, 40);
    expect(whole.hostUserData == *host && whole.transportStateProc == all.transportStateProc && whole.transportStateProc2 == all.transportStateProc2);
    longer := Parts.read_host_callbacks(*all, 4000);
    expect(longer.transportStateProc2 == all.transportStateProc2, "a later macOS may have more");
    // 32 bytes end before the last procedure, and half a pointer isn't one.
    for 32..39 {
        short := Parts.read_host_callbacks(*all, it);
        expect(short.transportStateProc == all.transportStateProc && !short.transportStateProc2, tprint("% bytes", it));
    }
    for 0..7 expect(Parts.read_host_callbacks(*all, it).hostUserData == null, tprint("% bytes", it));
    cleared := Parts.read_host_callbacks(null, 40);
    expect(!cleared.hostUserData && !cleared.beatAndTempoProc);
} @test

au_inputs_of_a_plugin :: (t: *Test) {
    for int.[0, 1, 2, 3] {
        info: Parts_Core.Plugin_Info;
        info.audio_inputs = xx (ifx it == 0 then 0 else 2);
        info.sidechain_inputs = xx (ifx it == 3 then 6 else ifx it == 2 then 1 else 0);
        count, channels := Parts.input_elements(info);
        expect(count == int.[0, 1, 2, 2][it] && channels[0] == u32.[0, 2, 2, 2][it] && channels[1] == u32.[0, 0, 1, 6][it], tprint("case %: % %", it, count, channels));
    }
} @test

// What a source of audio was asked, and what it does: writes channel + 1 everywhere, or puts buffers of its own in the list.
Made_Up_Source :: struct {
    bus: u32 = 99;
    frames: u32;
    buffers: u32;
    bytes: u32;
    status: s32;
    own: *float;
}

source_gives :: (s: *Made_Up_Source, bus: u32, frames: u32, io: *Parts_C.AudioBufferList) -> s32 #no_context {
    s.bus, s.frames, s.buffers, s.bytes = bus, frames, io.mNumberBuffers, io.mBuffers[0].mDataByteSize;
    buffers := io.mBuffers.data;
    for c: 0..cast(int) io.mNumberBuffers - 1 {
        if s.own {
            buffers[c].mData = s.own + c;
        } else {
            samples := cast(*float) buffers[c].mData;
            for i: 0..cast(int) frames - 1 samples[i] = cast(float) (c + 1);
        }
    }
    return s.status;
}

source_callback :: (ref: *void, flags: *u32, time: *Parts_C.AudioTimeStamp, bus: u32, frames: u32, io: *Parts_C.AudioBufferList) -> s32 #c_call {
    return source_gives(cast(*Made_Up_Source) ref, bus, frames, io);
}

// In place of AudioUnitRender: the unit is a Made_Up_Source.
source_render :: (unit: *void, flags: *u32, time: *Parts_C.AudioTimeStamp, bus: u32, frames: u32, io: *Parts_C.AudioBufferList) -> s32 #c_call {
    return source_gives(cast(*Made_Up_Source) unit, bus + 1000, frames, io);
}

au_input_comes_from_what_was_connected_last :: (t: *Test) {
    memory: [2 * 64] float;
    input := Parts.Au_Input.{channels = 2, storage = memory};
    pointers: [4] *float;
    pull :: (input: *Parts.Au_Input, pointers: [] *float) -> s32 {
        time: Parts_C.AudioTimeStamp;
        return Parts.pull_input(input, 1, *time, 16, 64, pointers, source_render);
    }

    expect_equal(pull(*input, pointers), Parts_C.kAudioUnitErr_NoConnection);
    expect(!pointers[0] && !pointers[1]);

    callback_source: Made_Up_Source;
    callback := Parts_C.AURenderCallbackStruct.{source_callback, *callback_source};
    Parts.set_callback(*input, *callback);
    expect_equal(pull(*input, pointers), 0);
    s := callback_source;
    expect(s.bus == 1 && s.frames == 16 && s.buffers == 2 && s.bytes == 64, tprint("%", s));
    // Each channel has max_frames of its own.
    expect(pointers[0] == memory.data && pointers[1] == memory.data + 64 && !pointers[2]);
    expect(memory[15] == 1 && memory[16] == 0 && memory[64] == 2 && memory[79] == 2 && memory[80] == 0);

    // A unit connected afterwards takes over, asked for the output that the connection names.
    unit_source: Made_Up_Source;
    connection := Parts_C.AudioUnitConnection.{*unit_source, 3, 1};
    callback_source = .{};
    Parts.set_connection(*input, *connection);
    expect_equal(pull(*input, pointers), 0);
    expect(unit_source.bus == 1003 && callback_source.bus == 99, tprint("% %", unit_source.bus, callback_source.bus));
    // And a callback after that.
    unit_source = .{};
    Parts.set_callback(*input, *callback);
    expect_equal(pull(*input, pointers), 0);
    expect(unit_source.bus == 99 && callback_source.bus == 1);

    // The host's own buffers, rather than ours.
    samples: [2] float;
    callback_source.own = samples.data;
    expect_equal(pull(*input, pointers), 0);
    expect(pointers[0] == samples.data && pointers[1] == samples.data + 1);

    // An error: handed on, and no pointers.
    pointers[0], pointers[1] = null, null;
    callback_source.status = -10863;
    expect_equal(pull(*input, pointers), -10863);
    expect(!pointers[0] && !pointers[1]);

    // Disconnected while a render is under way, the procedure and its data are still there together.
    Parts.set_callback(*input, null);
    expect(input.source == .NOTHING && input.callback.inputProc == callback.inputProc && input.callback.inputProcRefCon == *callback_source);

    // Either kind of nothing disconnects it, whatever it had.
    nothing := Parts_C.AudioUnitConnection.{null, 0, 1};
    callback_source.status = 0;
    Parts.set_connection(*input, *nothing);
    expect_equal(pull(*input, pointers), Parts_C.kAudioUnitErr_NoConnection);
    Parts.set_connection(*input, *connection);
    Parts.set_callback(*input, null);
    expect_equal(pull(*input, pointers), Parts_C.kAudioUnitErr_NoConnection);
    no_callback: Parts_C.AURenderCallbackStruct;
    Parts.set_callback(*input, *callback);
    Parts.set_callback(*input, *no_callback);
    expect_equal(pull(*input, pointers), Parts_C.kAudioUnitErr_NoConnection);
    Parts.set_connection(*input, *connection);
    Parts.set_connection(*input, null);
    expect_equal(pull(*input, pointers), Parts_C.kAudioUnitErr_NoConnection);
} @test

// tests/features.jai's Resizing: 300 x 200, from 200 x 100 to 600 x 400.
a_view_takes_the_nearest_size_and_comes_back :: (t: *Test) {
    class := Parts_Core.make_plugin_class(Au_Resizing);
    instance := Parts_Core.create_instance(*class);
    defer Parts_Core.destroy_instance(instance);
    nothing := (data: *void, index: int) {};
    e := create_editor(instance, .{null, nothing, (data: *void, index: int, value: float64) {}, nothing, (data: *void, index: int) -> float64 { return 0; }}, 2);
    defer destroy_editor(e);
    takes :: (e: *Editor, gw: float64, gh: float64, w: float64, h: float64, following := false) {
        tw, th := take_view_size(e, gw, gh, following);
        expect(tw == w && th == h && e.width == cast(int) w && e.height == cast(int) h && e.canvas.width == 2 * cast(int) w, tprint("% x % gives % x %, want % x %", gw, gh, tw, th, w, h));
    }
    // The view it's in goes from one size to another.
    follows :: (e: *Editor, old_w: float64, old_h: float64, new_w: float64, new_h: float64, w: float64, h: float64) {
        aw, ah := view_size_after(e, old_w, old_h, new_w, new_h);
        takes(e, aw, ah, w, h, following = true);
    }
    saved :: (e: *Editor, w: int, h: int) { expect(e.instance.editor_width == w && e.instance.editor_height == h, tprint("saved % x %, want % x %", e.instance.editor_width, e.instance.editor_height, w, h)); }

    // While the host sets its window up, in both orders: the view keeps its size, or takes what the host gives it, and nothing is saved, also
    // after the next passes.
    saved(e, 0, 0);
    follows(e, 0, 0, 300, 200, 300, 200);       // an empty container that gets the view's size
    follows(e, 800, 600, 300, 200, 300, 200);   // a large one that shrinks to it
    takes(e, 350, 250, 350, 250);
    follows(e, 800, 600, 350, 250, 350, 250);
    expect(!values_changed(e));
    render(e);
    expect(e.width == 350 && e.height == 250, "a pass took the size back");
    saved(e, 0, 0);
    // It's done, which changes nothing by itself. An empty container may still come later.
    e.settled = true;
    follows(e, 0, 0, 350, 250, 350, 250);
    saved(e, 0, 0);
    // The user's. The host knows the size it gave, so it isn't asked for it, as it is for one that a state brings.
    e.resized = (data: *void) { times_asked += 1; };
    times_asked = 0;
    takes(e, 300, 200, 300, 200);
    render(e);
    saved(e, 300, 200);
    expect(times_asked == 0, "the host's own size was asked for again");

    follows(e, 300, 200, 310, 190, 310, 190);
    takes(e, 500, 350, 500, 350);
    saved(e, 500, 350);
    takes(e, 5000, 50, 600, 100);
    follows(e, 600, 100, 500, 200, 500, 200);   // what it took counts when the host itself set it
    takes(e, 300.4, 200.5, 300, 201);
    follows(e, 300.4, 200.5, 400.4, 300.5, 400, 301);
    takes(e, 300, 200, 300, 200);
    follows(e, 300, 200, 400, 300, 400, 300);
    follows(e, 400, 300, 900, 900, 600, 400);   // past the largest, and back
    follows(e, 900, 900, 400, 300, 400, 300);
    follows(e, 400, 300, 50, 20, 200, 100);     // past the smallest, and back
    follows(e, 50, 20, 400, 300, 400, 300);
    follows(e, 400, 300, 0, 0, 400, 300);       // no room at all isn't a size, and neither is coming back from it
    follows(e, 0, 0, 400, 300, 400, 300);
    saved(e, 400, 300);

    // Sizes that aren't numbers, or that no integer holds.
    bits: u64 = 0x7FF8_0000_0000_0000;
    nan := (cast(*float64) *bits).*;
    takes(e, nan, 200, 400, 300);
    takes(e, 300, nan, 400, 300);
    takes(e, 1.0e300, -1.0e300, 600, 100);

    // A state with another size: the editor takes it at its next pass, and follows from there.
    instance.editor_width, instance.editor_height = 350, 250;
    expect(values_changed(e));
    render(e);
    expect(times_asked == 1, tprint("a state's size was asked for % times", times_asked));
    follows(e, 1000, 1000, 1010, 1010, 360, 260);
    // A host that sets up another window with a size of its own leaves the saved one.
    e.settled = false;
    takes(e, 500, 300, 500, 300);
    saved(e, 360, 260);
} @test

// The size in points and the scale are two things: a change of one leaves the other, and what's remembered of it, alone.
a_scale_leaves_the_size_alone :: (t: *Test) {
    nothing := (data: *void, index: int) {};
    host := Editor_Host.{null, nothing, (data: *void, index: int, value: float64) {}, nothing, (data: *void, index: int) -> float64 { return 0; }};
    {
        class := Parts_Core.make_plugin_class(Au_Resizing);
        instance := Parts_Core.create_instance(*class);
        defer Parts_Core.destroy_instance(instance);
        e := create_editor(instance, host, 1);
        defer destroy_editor(e);
        e.resized = (data: *void) { times_asked += 1; };
        times_asked = 0;
        take_view_size(e, 350, 250);                // while the host sets its window up
        set_editor_scale(e, 1.5);
        render(e);
        expect(e.width == 350 && e.height == 250 && e.canvas.width == 525 && e.canvas.height == 375, tprint("% x %, canvas % x %", e.width, e.height, e.canvas.width, e.canvas.height));
        expect(instance.editor_width == 0 && instance.editor_height == 0, "a change of scale saved the size");
        e.settled = true;
        w, h := view_size_after(e, 400, 300, 500, 350);
        expect(w == 450 && h == 300, tprint("follows to % x %", w, h));
        expect(times_asked == 0, tprint("the size was asked for % times", times_asked));
    }
    #if OS != .MACOS {
        // An editor with no limits scales with its window, in pixels. That's no new size in points.
        class := Parts_Core.make_plugin_class(Au_One_Size);
        instance := Parts_Core.create_instance(*class);
        defer Parts_Core.destroy_instance(instance);
        e := create_editor(instance, host, 1);
        defer destroy_editor(e);
        e.resized = (data: *void) { times_asked += 1; };
        times_asked = 0;
        render(e);
        expect(take_window_size(e, 600, 400), "twice its size is a size that it can have");
        expect(e.scale == 2 && e.width == 300 && e.height == 200 && e.canvas.width == 600, tprint("scale %, % x %, canvas %", e.scale, e.width, e.height, e.canvas.width));
        expect(!values_changed(e) && instance.editor_width == 0 && times_asked == 0, tprint("saved %, asked % times", instance.editor_width, times_asked));
    }
} @test

Au_One_Size :: struct {
    INFO :: Parts_Core.Plugin_Info.{id = "org.jai-libs.test.au-one-size", name = "One size", vendor = "jai-libs"};
    EDITOR_SIZE :: int.[300, 200];
    process :: (s: *Au_One_Size, block: *Parts_Core.Process_Block) {}
    editor :: (s: *Au_One_Size, ui: *Ui) { clear(ui.canvas, ui.theme.background); }
}

times_asked: int;

Au_Resizing :: struct {
    INFO :: Parts_Core.Plugin_Info.{id = "org.jai-libs.test.au-resizing", name = "Resizing", vendor = "jai-libs"};
    EDITOR_SIZE :: int.[300, 200];
    EDITOR_LIMITS :: int.[200, 100, 600, 400];
    process :: (s: *Au_Resizing, block: *Parts_Core.Process_Block) {}
    editor :: (s: *Au_Resizing, ui: *Ui) { clear(ui.canvas, ui.theme.background); }
}

#scope_file
within :: (x: float64, want: float64, limit: float64) -> bool {
    if abs(x - want) < limit return true;
    return false;
}
