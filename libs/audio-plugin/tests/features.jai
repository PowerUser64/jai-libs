// What real plugins ask of a framework beyond audio and parameters. Each section names what it stands for; the known
// values are worked out by hand or in Python, never by the code under test.
//
// - FNV-1a, from Python: "gain" 0x1B5426FE, "fine" 0xBEF086ED, "bands_0_level" 0xA0551135, "bands_1_on" 0xF45CAD0D,
//   "drive" 0x1FAEE677.
// - At 120 beats a minute and 48 kHz a beat is 24000 samples, so 16 samples are 1/1500 of a beat.
// - VST3's mapped MIDI: 0.5 of a controller is round(63.5) = 64; 0.5 of pitch bend is round(0.5 x 16383) = 8192, which
//   is LSB 0 and MSB 64 (8192 = 64 x 128).
#import "Basic";
#import "Math";
#import "Process";
#import "String";
#import "Extensions/Testing";
#import "vst3";
#import "audio-plugin/host";
#import "audio-plugin/gui";
FC :: #import "audio-plugin";

// ---- The event hook hears of every change, whoever made it (a filter caches coefficients there).

Hook_Band :: struct {
    level: float = 0.25; @Param(min=0,max=1)
    on := true;          @Param
}

Hooked :: struct {
    INFO :: FC.Plugin_Info.{id = "org.jai-libs.test.hooked", name = "Hooked", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 1, sidechain_inputs = 1, state_version = 3};
    gain: float = 1;        @Param(min=0,max=4,unit=dB)
    fine: float = -1;       @Param(min=-1,max=1,group=Trim,digits=3)
    bands: [2] Hook_Band;   @Param_Group(name=Band)
    peak: float = 0;        @Param(readonly,min=0,max=4)

    heard: [8] float;
    heard_count: int;
    setups: int;
    teardowns: *int;
    transports: [8] FC.Transport;
    calls: int;
    side: float;
    connected: bool;
    note: [32] u8;
    note_count: int;
    loaded_version: u32;

    setup :: (using h: *Hooked) { setups += 1; }
    teardown :: (using h: *Hooked) { if teardowns teardowns.* += 1; }
    event :: (using h: *Hooked, e: *FC.Event) {
        if e.kind == .PARAM && heard_count < heard.count { heard[heard_count] = gain; heard_count += 1; }
    }
    process :: (using h: *Hooked, block: *FC.Process_Block) {
        if calls < transports.count transports[calls] = block.transport;
        calls += 1;
        connected = block.sidechain_connected;
        if block.sidechain.count && block.frames side = block.sidechain[0][block.frames - 1];
        peak = cast(float) calls;
    }
    save_state :: (using h: *Hooked, out: *[..] u8) { array_add(out, ..array_view(note, 0, note_count)); }
    load_state :: (using h: *Hooked, bytes: [] u8, version: u32) -> error: string {
        if bytes.count && bytes[0] == #char "!" return "refused";
        memcpy(note.data, bytes.data, bytes.count);
        note_count = bytes.count;
        loaded_version = version;
        return "";
    }
    migrate_state :: (version: u32, saved: *FC.Saved_State) {
        drive, found := FC.saved_value(saved, "drive");
        if found FC.set_saved_value(saved, "gain", drive / 25);
    }
}

run_block :: (instance: *FC.Plugin_Instance, frames := 16, sidechain: [] *float = .[], transport: FC.Transport = .{}, events: [] FC.Event = .[]) {
    input: [64] float;
    output: [64] float;
    runner := FC.begin_block(instance, frames, *float.[input.data], *float.[output.data], null, -1, sidechain, transport);
    for e: events {
        FC.advance(*runner, e.time);
        copy := e;
        FC.deliver(*runner, *copy);
    }
    FC.finish_block(*runner);
}

the_event_hook_hears_the_editor_and_a_loaded_state :: (t: *Test) {
    class := FC.make_plugin_class(Hooked);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    FC.activate(instance, 48000, 64);
    h := cast(*Hooked) instance.user;

    run_block(instance);
    expect_equal(h.heard_count, 0);              // nothing changed, so nothing heard

    FC.request_param(instance, 0, 2);            // what an editor's drag does
    run_block(instance);
    expect_equal(h.heard_count, 1);
    expect(h.heard[0] == 2, "the field had its new value before the hook");

    bytes: [..] u8;
    bytes.allocator = temp;
    FC.request_param(instance, 0, 3);
    FC.save_state(instance, *bytes);
    FC.request_param(instance, 0, 1);
    run_block(instance);
    h.heard_count = 0;
    expect_equal(FC.load_state(instance, bytes), "");
    run_block(instance);
    // Every parameter of the state is requested, so the hook hears each, the gain first and with the state's value.
    expect(h.heard_count >= 1 && h.heard[0] == 3, tprint("the hook heard % first", h.heard[0]));
} @test

what_a_plugin_writes_to_a_readonly_parameter_shows :: (t: *Test) {
    class := FC.make_plugin_class(Hooked);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    FC.activate(instance, 48000, 64);
    index := -1;
    for class.params if it.field == "peak" index = it_index;
    expect(index >= 0);
    expect(FC.param_value(instance, index) == 0);
    run_block(instance);
    expect(FC.param_value(instance, index) == 1, "after one process call the field is 1");
    run_block(instance);
    expect(FC.param_value(instance, index) == 2, "and after two, 2");
} @test

// ---- A plugin's own life: setup and teardown, for what lasts across activations.

setup_and_teardown_bracket_an_instance :: (t: *Test) {
    class := FC.make_plugin_class(Hooked);
    instance := FC.create_instance(*class);
    h := cast(*Hooked) instance.user;
    expect_equal(h.setups, 1);
    teardowns := 0;
    h.teardowns = *teardowns;
    FC.activate(instance, 48000, 64);
    FC.deactivate(instance);
    expect_equal(h.setups, 1);
    expect_equal(teardowns, 0);
    FC.destroy_instance(instance);
    expect_equal(teardowns, 1);
} @test

// ---- State: what a state holds besides parameters, and states from older versions.

put_u32_le :: (out: *[..] u8, v: u32) { for 0..3 array_add(out, cast(u8) ((v >> (8 * it)) & 0xFF)); }

extra_bytes_follow_the_values_in_format_2 :: (t: *Test) {
    class := FC.make_plugin_class(Hooked);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    h := cast(*Hooked) instance.user;
    memcpy(h.note.data, "abc".data, 3);
    h.note_count = 3;
    bytes: [..] u8;
    bytes.allocator = temp;
    FC.save_state(instance, *bytes);
    n := class.params.count;
    expect_equal(bytes.count, 16 + 12 * n + 4 + 3);
    expect(cast(string) array_view(bytes, 0, 4) == "JAPS");
    expect_equal(bytes[4], 2);                               // format 2
    expect_equal(bytes[8], 3);                               // state_version
    expect_equal(bytes[16 + 12 * n], 3);                     // three extra bytes
    expect(cast(string) array_view(bytes, 20 + 12 * n, 3) == "abc");

    other := FC.create_instance(*class);
    defer FC.destroy_instance(other);
    expect_equal(FC.load_state(other, bytes), "");
    o := cast(*Hooked) other.user;
    expect(o.note_count == 3 && cast(string) array_view(o.note, 0, 3) == "abc");

    // Cut short, or saying more than there is: refused, as a format 1 state would be.
    expect(FC.load_state(other, array_view(bytes, 0, bytes.count - 1)) != "");
    expect(FC.load_state(other, array_view(bytes, 0, 16 + 12 * n + 2)) != "");
} @test

a_refused_extra_leaves_the_parameters_alone :: (t: *Test) {
    class := FC.make_plugin_class(Hooked);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    h := cast(*Hooked) instance.user;
    h.note[0] = #char "!";
    h.note_count = 1;
    bytes: [..] u8;
    bytes.allocator = temp;
    FC.request_param(instance, 0, 3);
    FC.save_state(instance, *bytes);
    FC.request_param(instance, 0, 1);
    expect_equal(FC.load_state(instance, bytes), "refused");
    expect(FC.param_value(instance, 0) == 1, "the gain stays");
} @test

an_older_state_is_migrated_before_it_loads :: (t: *Test) {
    class := FC.make_plugin_class(Hooked);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    h := cast(*Hooked) instance.user;

    // A format 1 state from version 1, by hand: `drive` (0x1FAEE677), which this version doesn't have, at 50.0.
    v1: [..] u8;
    v1.allocator = temp;
    for "JAPS" array_add(*v1, it);
    put_u32_le(*v1, 1);
    put_u32_le(*v1, 1);
    put_u32_le(*v1, 1);
    put_u32_le(*v1, 0x1FAEE677);
    for u8.[0, 0, 0, 0, 0, 0, 0x49, 0x40] array_add(*v1, it);    // struct.pack('<d', 50.0)
    expect_equal(FC.load_state(instance, v1), "");
    expect(FC.param_value(instance, 0) == 2, tprint("gain is %, and 50 / 25 is 2", FC.param_value(instance, 0)));
    expect_equal(h.loaded_version, 1);
    expect_equal(h.note_count, 0);      // no extra bytes in a format 1 state

    // Clamped after the hook: 500 / 25 is 20, and the gain stops at 4.
    bits: float64 = 500;
    b := cast(*u8) *bits;
    for 0..7 v1[20 + it] = b[it];
    expect_equal(FC.load_state(instance, v1), "");
    expect(FC.param_value(instance, 0) == 4);

    // Saved by this version, it isn't migrated: its own gain stands.
    now: [..] u8;
    now.allocator = temp;
    FC.request_param(instance, 0, 1.5);
    FC.save_state(instance, *now);
    FC.request_param(instance, 0, 0);
    expect_equal(FC.load_state(instance, now), "");
    expect(FC.param_value(instance, 0) == 1.5);
} @test

Plain_State :: struct {
    INFO :: FC.Plugin_Info.{id = "org.jai-libs.test.plain", name = "Plain", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 1};
    gain: float = 1; @Param(min=0,max=2)
    process :: (p: *Plain_State, block: *FC.Process_Block) {}
}

a_readonly_parameter_isnt_loaded_or_automatable :: (t: *Test) {
    class := FC.make_plugin_class(Hooked);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    FC.activate(instance, 48000, 64);
    run_block(instance);
    peak := -1;
    for class.params if it.field == "peak" peak = it_index;
    expect(!(class.params[peak].flags & .AUTOMATABLE));
    bytes: [..] u8;
    bytes.allocator = temp;
    FC.save_state(instance, *bytes);
    // Its bytes stay in the state, as the layout says, with the others: 16 + 7 x 12 + 4 bytes.
    expect_equal(bytes[12], 7);
    expect_equal(bytes.count, 104);
    run_block(instance);    // it's now 2, and the state says 1
    expect_equal(FC.load_state(instance, bytes), "");
    expect(FC.param_value(instance, peak) == 2, "loading a state leaves it where the plugin put it");
} @test

a_plugin_with_no_hooks_keeps_format_1 :: (t: *Test) {
    class := FC.make_plugin_class(Plain_State);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    bytes: [..] u8;
    bytes.allocator = temp;
    FC.save_state(instance, *bytes);
    expect_equal(bytes[4], 1);
    expect_equal(bytes.count, 16 + 12);
} @test

// ---- Transport, moving with the stretches the block is split into, and a sidechain.

the_transport_moves_with_the_stretches :: (t: *Test) {
    class := FC.make_plugin_class(Hooked);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    FC.activate(instance, 48000, 64);
    h := cast(*Hooked) instance.user;

    transport := FC.Transport.{known = true, playing = true, has_tempo = true, has_beats = true, tempo = 120, beats = 8, seconds = 4};
    event := FC.Event.{kind = .PARAM, param_index = 0, value = 1, time = 16};
    run_block(instance, 64, transport = transport, events = .[event]);
    expect_equal(h.calls, 2);
    expect(h.transports[0].beats == 8);
    expect(abs(h.transports[1].beats - (8 + 1.0 / 1500)) < 1.0e-12, tprint("% at sample 16", h.transports[1].beats));
    expect(abs(h.transports[1].seconds - (4 + 16.0 / 48000)) < 1.0e-12);
    expect(h.transports[1].known && h.transports[1].tempo == 120);

    // Stopped, the position stays where it is.
    h.calls = 0;
    transport.playing = false;
    run_block(instance, 64, transport = transport, events = .[event]);
    expect(h.transports[1].beats == 8);

    // A host that says nothing.
    h.calls = 0;
    run_block(instance, 64);
    expect(!h.transports[0].known && h.transports[0].tempo == 0);

    // beat_at: the place of a sample within a stretch.
    block: FC.Process_Block;
    block.sample_rate = 48000;
    block.transport = transport;
    block.transport.playing = true;
    expect(abs(FC.beat_at(*block, 24000) - 9) < 1.0e-12);
} @test

the_sidechain_is_silent_until_connected :: (t: *Test) {
    class := FC.make_plugin_class(Hooked);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    FC.activate(instance, 48000, 64);
    h := cast(*Hooked) instance.user;
    h.side = 9;
    run_block(instance);
    expect(!h.connected);
    expect(h.side == 0, "an unconnected sidechain reads as silence");
    key: [64] float;
    for * key it.* = 0.75;
    run_block(instance, sidechain = *float.[key.data]);
    expect(h.connected);
    expect(h.side == 0.75);
} @test

// ---- Nested parameters and text.

structs_and_arrays_of_parameters_are_groups :: (t: *Test) {
    class := FC.make_plugin_class(Hooked);
    p := class.params;
    expect_equal(p.count, 7);
    expect(p[1].group == "Trim" && p[1].id == 0xBEF086ED);
    expect(p[2].field == "bands_0_level" && p[2].id == 0xA0551135 && p[2].name == "Band 1 Level" && p[2].group == "Band 1", tprint("% % % %", p[2].field, p[2].id, p[2].name, p[2].group));
    expect(p[5].field == "bands_1_on" && p[5].id == 0xF45CAD0D && p[5].name == "Band 2 On" && p[5].group == "Band 2", tprint("% % % %", p[5].field, p[5].id, p[5].name, p[5].group));
    expect(p[2].default_value == 0.25);
    expect(p[5].default_value == 1);

    // Each element is its own place in the struct.
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    h := cast(*Hooked) instance.user;
    FC.request_param(instance, 4, 0.5);     // bands[1].level
    FC.request_param(instance, 5, 0);       // bands[1].on
    expect(h.bands[0].level == 0.25 && h.bands[0].on);
    expect(h.bands[1].level == 0.5 && !h.bands[1].on);
} @test

fields_with_notes_inside_need_a_group_note :: (t: *Test) {
    root := tprint("%..", #filepath);
    result, out, err := run_command("jaic", "tests/features/bad_nested/bad.jai", "-import_dir", "..", "-import_dir", "../../bindings", working_directory = root, capture_and_return_output = true,, temp);
    expect(result.exit_code != 0, "it must not compile");
    expect(contains(tprint("%1%2", out, err), "field inner has @Param fields inside it"), tprint("the message was:\n%\n%", out, err));
} @test

a_small_negative_value_has_no_minus_sign :: (t: *Test) {
    p: FC.Param_Info;
    p.min = -60;
    p.max = 24;
    p.unit = "dB";
    p.digits = 2;
    expect(FC.param_to_text(p, -0.001) == "0.00 dB", FC.param_to_text(p, -0.001));
    expect(FC.param_to_text(p, -0.004) == "0.00 dB");
    expect(FC.param_to_text(p, -0.006) == "-0.01 dB", FC.param_to_text(p, -0.006));
    expect(FC.param_to_text(p, -6.0206) == "-6.02 dB");
    expect(FC.param_to_text(p, 0.001) == "0.00 dB");
    v, ok := FC.text_to_param(p, FC.param_to_text(p, -0.001));
    expect(ok && v == 0 && 1 / v > 0, "reads back as positive zero");
} @test

// ---- The editor: passes that keep coming, a group's headings, and controls of the plugin's own.

Scope :: struct {
    INFO :: FC.Plugin_Info.{id = "org.jai-libs.test.scope", name = "Scope", vendor = "jai-libs"};
    gain: float = 1; @Param(min=0,max=2)
    animating: bool;
    passes: int;
    EDITOR_SIZE :: int.[100, 50];
    process :: (s: *Scope, block: *FC.Process_Block) {}
    editor :: (s: *Scope, ui: *Ui) {
        s.passes += 1;
        clear(ui.canvas, ui.theme.background);
        if s.animating request_redraw(ui);
        if ui.pressed && mouse_in(ui, 10, 10, 20, 20) set_param(ui, "gain", 2);
    }
}

Edit_Log :: struct {
    begins, ends: int;
    last_value: float64 = -1;
    value: float64 = 1;
}

edit_log_host :: (log: *Edit_Log) -> Editor_Host {
    return .{log,
        (d: *void, i: int) { (cast(*Edit_Log) d).begins += 1; },
        (d: *void, i: int, v: float64) { l := cast(*Edit_Log) d; l.last_value = v; l.value = v; },
        (d: *void, i: int) { (cast(*Edit_Log) d).ends += 1; },
        (d: *void, i: int) -> float64 { return (cast(*Edit_Log) d).value; }};
}

an_editor_can_ask_for_another_pass :: (t: *Test) {
    class := FC.make_plugin_class(Scope);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    log: Edit_Log;
    e := create_editor(instance, edit_log_host(*log));
    defer destroy_editor(e);
    s := cast(*Scope) instance.user;
    render(e);
    expect(!e.dirty, "with nothing moving, no other pass");
    s.animating = true;
    render(e);
    expect(e.dirty, "asked for one");
    s.animating = false;
    render(e);
    expect(!e.dirty, "stopped asking");
} @test

a_control_of_the_plugins_own_sets_a_parameter_as_one_gesture :: (t: *Test) {
    class := FC.make_plugin_class(Scope);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    log: Edit_Log;
    e := create_editor(instance, edit_log_host(*log));
    defer destroy_editor(e);
    press := Ui_Event.{kind = .PRESS, x = 15, y = 15};
    render(e, *press);
    expect(log.begins == 1 && log.ends == 1 && log.last_value == 2, tprint("% % %", log.begins, log.ends, log.last_value));
    outside := Ui_Event.{kind = .PRESS, x = 50, y = 15, time_ms = 1000};
    log.begins = 0;
    render(e, *outside);
    expect_equal(log.begins, 0);
} @test

the_generic_editor_heads_each_group :: (t: *Test) {
    class := FC.make_plugin_class(Hooked);
    w, h := editor_logical_size(*class);
    // gain; Trim: offset; Band 1: two; Band 2: two; peak: rows 1 + 1 + 1 + 1 + 1 = 5, and three headings. 34 of header,
    // 108 a row, 10 of padding and 20 a heading: 34 + 540 + 10 + 60 = 644. Five parameters' width: four columns.
    expect_equal(w, 420);
    expect_equal(h, 644);
    plain := FC.make_plugin_class(Plain_State);
    w, h = editor_logical_size(*plain);
    expect_equal(w, 120);
    expect_equal(h, 152);       // what it was before groups
} @test

// ---- A host resizing an editor, within the limits a layout of its own gives.

Resizing :: struct {
    INFO :: FC.Plugin_Info.{id = "org.jai-libs.test.resizing", name = "Resizing", vendor = "jai-libs"};
    gain: float = 1; @Param(min=0,max=2)
    EDITOR_SIZE :: int.[300, 200];
    EDITOR_LIMITS :: int.[200, 100, 600, 400];
    seen_w, seen_h: int;
    process :: (s: *Resizing, block: *FC.Process_Block) {}
    editor :: (s: *Resizing, ui: *Ui) {
        s.seen_w, s.seen_h = ui.width, ui.height;
        clear(ui.canvas, ui.theme.background);
        // The rightmost column and the bottom row, so a canvas of the wrong size fails.
        fill_rect_l(ui, cast(float64) ui.width - 1, 0, 1, cast(float64) ui.height, rgb(255, 0, 0));
    }
}

an_editor_takes_the_size_a_host_gives_within_its_limits :: (t: *Test) {
    class := FC.make_plugin_class(Resizing);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    log: Edit_Log;
    e := create_editor(instance, edit_log_host(*log), 2);
    s := cast(*Resizing) instance.user;
    expect(editor_can_resize(*class));
    render(e);
    expect_equal(s.seen_w, 300);
    expect_equal(e.canvas.width, 600);

    set_editor_size(e, 500, 300);
    expect(s.seen_w == 500 && s.seen_h == 300, tprint("% %", s.seen_w, s.seen_h));
    expect(e.canvas.width == 1000 && e.canvas.height == 600);
    expect(e.canvas.pixels[1000 * 10 + 999] == rgb(255, 0, 0), "drawn to the new right edge");
    w, h := physical_size(e);
    expect(w == 1000 && h == 600);

    // Outside the limits: the nearest it can have.
    set_editor_size(e, 10000, 50);
    expect(e.width == 600 && e.height == 100, tprint("% %", e.width, e.height));

    // A scale change keeps the size; closing and opening keep it too.
    set_editor_scale(e, 1);
    expect(e.width == 600 && e.height == 100 && e.canvas.width == 600);
    destroy_editor(e);
    again := create_editor(instance, edit_log_host(*log));
    defer destroy_editor(again);
    expect(again.width == 600 && again.height == 100, tprint("% %", again.width, again.height));
} @test

a_layout_without_limits_keeps_its_size :: (t: *Test) {
    class := FC.make_plugin_class(Scope);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    log: Edit_Log;
    e := create_editor(instance, edit_log_host(*log));
    defer destroy_editor(e);
    expect(!editor_can_resize(*class));
    set_editor_size(e, 500, 300);
    expect(e.width == 100 && e.height == 50);
} @test

// ---- The same through the formats, on tests/features.

feature_paths :: () -> clap: string, vst3: string, lv2: string {
    root := tprint("%..", #filepath);
    result, out, err := run_command("jaic", "tests/features/build.jai", "-import_dir", "..", working_directory = root, capture_and_return_output = true,, temp);
    assert(result.exit_code == 0, "building the features plugin failed:\n%\n%", out, err);
    base := tprint("%/tests/features/Features", root);
    return tprint("%.clap", base), tprint("%.vst3", base), tprint("%.lv2", base);
}

find_named :: (params: [] $T, name: string) -> u32 {
    for params {
        #if T == Host_Param { if it.name == name return it.id; }
        else { if it.title == name return it.id; }
    }
    assert(false, "no parameter %", name);
    return 0;
}

feature_transport :: Host_Transport.{playing = true, looping = true, tempo = 90, beats = 12.5, seconds = 8.3333, bar_start = 12, loop_start = 8, loop_end = 16, numerator = 6, denominator = 8};

features_through_the_formats :: (t: *Test) {
    clap_path, vst3_path, lv2_path := feature_paths();
    features_in_clap(clap_path);
    features_in_vst3(vst3_path);
    features_in_lv2(lv2_path);
    resizing_in_the_formats();
} @test

resizing_in_the_formats :: () {
    root := tprint("%..", #filepath);
    result, out, err := run_command("jaic", "tests/features/resizing/build.jai", "-import_dir", "..", working_directory = root, capture_and_return_output = true,, temp);
    assert(result.exit_code == 0, "building the resizing plugin failed:\n%\n%", out, err);
    {
        library, error := open_clap(tprint("%/tests/features/resizing/Resizing.clap", root));
        expect(!error, error);
        defer close(*library);
        plugin := create_plugin(*library, library.plugins[0].id, 48000, 256);
        defer close(*plugin);
        expect_equal(open_editor(plugin), "");
        defer close_editor(plugin);
        g := gui_extension(plugin);
        expect(g.can_resize(plugin.plugin));
        hints: C.clap_gui_resize_hints;
        expect(g.get_resize_hints(plugin.plugin, *hints));
        expect(hints.can_resize_horizontally && hints.can_resize_vertically && !hints.preserve_aspect_ratio);
        w: u32 = 5000;
        h: u32 = 150;
        expect(g.adjust_size(plugin.plugin, *w, *h));
        expect(w == 600 && h == 150, tprint("adjusted to % %", w, h));
        expect(g.set_size(plugin.plugin, 400, 250));
        expect(g.get_size(plugin.plugin, *w, *h));
        expect(w == 400 && h == 250, tprint("set to % %", w, h));
        #if OS == .LINUX {
            ww, wh := x_window_size(plugin.editor.display, plugin.editor.child);
            expect(ww == 400 && wh == 250, tprint("the window is % %", ww, wh));
        }
    }
    {
        library, error := open_vst3(tprint("%/tests/features/resizing/Resizing.vst3", root));
        expect(!error, error);
        defer close(*library);
        plugin := create_plugin(*library, library.classes[0].cid, 48000, 256);
        defer close(*plugin);
        c := plugin.controller;
        view := c.lpVtbl.createView(c, "editor".data);
        expect(view != null);
        defer view.lpVtbl.release(view);
        expect_equal(view.lpVtbl.canResize(view), Vst3.kResultTrue);
        rect := Vst3.ViewRect.{0, 0, 5000, 150};
        expect_equal(view.lpVtbl.checkSizeConstraint(view, *rect), Vst3.kResultTrue);
        expect(rect.right == 600 && rect.bottom == 150, tprint("constrained to %", rect));
        #if OS == .LINUX {
            window, window_error := open_host_window(300, 200);
            expect_equal(window_error, "");
            defer close_host_window(*window);
            expect_equal(view.lpVtbl.attached(view, cast(*void) window.parent, "X11EmbedWindowID".data), Vst3.kResultOk);
            defer view.lpVtbl.removed(view);
            child := find_editor_child(*window);
            rect = .{0, 0, 450, 320};
            expect_equal(view.lpVtbl.onSize(view, *rect), Vst3.kResultOk);
            ww, wh := x_window_size(window.display, child);
            expect(ww == 450 && wh == 320, tprint("the window is % %", ww, wh));
            size: Vst3.ViewRect;
            view.lpVtbl.getSize(view, *size);
            expect(size.right == 450 && size.bottom == 320, tprint("getSize %", size));
        }
    }
}

features_in_clap :: (path: string) {
    library, error := open_clap(path);
    expect(!error, error);
    defer close(*library);
    plugin := create_plugin(*library, library.plugins[0].id, 48000, 256);
    defer close(*plugin);

    // Groups as CLAP's module paths.
    for plugin.params {
        if it.name == "Fine" expect(it.module == "Trim", it.module);
        if it.name == "Gain" expect(it.module == "", it.module);
        if it.name == "Band 2 Level" expect(it.module == "Band 2", it.module);
    }

    // The sidechain is a second input port, not main, and has its own channel count.
    ports := plugin.audio_ports_extension;
    expect_equal(ports.count(plugin.plugin, true), 2);
    expect_equal(ports.count(plugin.plugin, false), 1);
    info: C.clap_audio_port_info;
    expect(ports.get(plugin.plugin, 1, true, *info));
    expect_equal(info.channel_count, 1);
    expect((info.flags & cast(u32) C.CLAP_AUDIO_PORT.IS_MAIN) == 0);
    expect(to_string(info.name.data) == "Sidechain");

    input: [64] float;
    left, right: [64] float;
    for * input it.* = 0.5;
    key: [64] float;
    for * key it.* = cast(float) it_index / 100;

    expect(process(plugin, .[input, input], .[left, right]));
    expect(right[10] == -1, "no sidechain, so -1");
    expect(process(plugin, .[input, input], .[left, right], sidechain = .[key]));
    expect(right[10] == 0.1, tprint("the key at sample 10 is 0.1, and is %", right[10]));

    // The event hook hears a host's change: gain 2 from sample 0.
    gain_id := find_named(plugin.params, "Gain");
    set_param(plugin, gain_id, 2);
    expect(process(plugin, .[input, input], .[left, right]));
    expect(left[0] == 1);

    // A loaded state reaches it too.
    bytes, saved := save_state(plugin);
    defer array_free(bytes);
    expect(saved);
    set_param(plugin, gain_id, 1);
    expect(process(plugin, .[input, input], .[left, right]));
    expect(left[0] == 0.5);
    expect(load_state(plugin, bytes));
    expect(process(plugin, .[input, input], .[left, right]));
    expect(left[0] == 1, tprint("after loading, gain 2 gives %", left[0]));

    // The transport, through CLAP's fixed-point times: 12.5 beats, 90 a minute, so 4800 samples at 48 kHz are 0.15 of a
    // beat later. The first samples of output 1 show it.
    set_transport(plugin, feature_transport);
    show_id := find_named(plugin.params, "Show");
    set_param(plugin, show_id, 1);
    expect(process(plugin, .[input, input], .[left, right]));
    expect(right[0] == 12.5, tprint("beats %", right[0]));
    expect(right[1] == 90 && right[2] == 6 && right[3] == 1, tprint("% % %", right[1], right[2], right[3]));
    expect(abs(right[4] - 12.65) < 1.0e-5, tprint("beat_at %", right[4]));
    expect(right[5] == 12 && right[6] == 16, tprint("bar start %, loop end %", right[5], right[6]));
    set_param(plugin, show_id, 0);
    expect(process(plugin, .[input, input], .[left, right]));

    // A readonly parameter stays at its default for a CLAP host, so a moving meter isn't an unasked-for change.
    peak_value, peak_ok := param_value(plugin, find_named(plugin.params, "Peak"));
    expect(peak_ok && peak_value == 0, tprint("peak %", peak_value));

    // A new latency asks for a restart, once; the host restarts, and hears the new one.
    lat, has_lat := latency(plugin);
    expect(has_lat);
    expect_equal(lat, 16);
    expect_equal(plugin.restart_requests, 0);
    set_param(plugin, find_named(plugin.params, "Lookahead"), 100);
    expect(process(plugin, .[input, input], .[left, right]));
    expect_equal(plugin.restart_requests, 1);
    expect(process(plugin, .[input, input], .[left, right]));
    expect_equal(plugin.restart_requests, 1);
    restart(plugin);
    lat, has_lat = latency(plugin);
    expect_equal(lat, 100);
    expect(process(plugin, .[input, input], .[left, right]));
    expect_equal(plugin.restart_requests, 1);

    // A note answered from the hook, a fifth up, at its own sample; MIDI too.
    send_note(plugin, 60, 0.75, time = 30);
    send_midi(plugin, .[0xB2, 7, 100], 40);
    expect(process(plugin, .[input, input], .[left, right]));
    expect_equal(plugin.received.count, 2);
    expect(plugin.received[0].type == xx C.CLAP_EVENT.NOTE_ON && plugin.received[0].time == 30 && plugin.received[0].key == 67, tprint("%", plugin.received[0]));
    expect(plugin.received[1].type == xx C.CLAP_EVENT.MIDI && plugin.received[1].time == 40 && plugin.received[1].midi[1] == 7);
}

features_in_vst3 :: (path: string) {
    library, error := open_vst3(path);
    expect(!error, error);
    defer close(*library);
    plugin := create_plugin(*library, library.classes[0].cid, 48000, 256);
    defer close(*plugin);

    input: [64] float;
    left, right: [64] float;
    for * input it.* = 0.5;
    key: [64] float;
    for * key it.* = 0.25;

    // The sidechain bus: its channel count, off until the host turns it on.
    expect_equal(plugin.sidechain_channels, 1);
    expect(process(plugin, .[input, input], .[left, right], sidechain = .[key]));
    expect(right[10] == -1, "the bus is off");
    expect(activate_sidechain(plugin));
    expect(process(plugin, .[input, input], .[left, right], sidechain = .[key]));
    expect(right[10] == 0.25, tprint("the key is %", right[10]));

    // The transport, through the process context.
    set_transport(plugin, feature_transport);
    expect(process(plugin, .[input, input], .[left, right]));
    plain :: (plugin: Vst3_Instance, name: string) -> float64 {
        id := find_named(plugin.params, name);
        return normalized_to_plain(plugin, id, param_normalized(plugin, id));
    }
    expect(abs(plain(plugin, "Beats") - 12.5) < 1.0e-9, tprint("beats %", plain(plugin, "Beats")));
    expect(abs(plain(plugin, "Tempo") - 90) < 1.0e-9);
    expect(abs(plain(plugin, "Numerator") - 6) < 1.0e-9);
    expect(plain(plugin, "Playing") == 1);
    expect(abs(plain(plugin, "Peak") - 0.5) < 1.0e-9, "and what the plugin wrote to a readonly parameter shows");
    show := find_named(plugin.params, "Show");
    set_param(plugin, show, 1);
    expect(process(plugin, .[input, input], .[left, right]));
    expect(right[0] == 12.5 && right[1] == 90 && right[3] == 1 && right[5] == 12 && right[6] == 16, tprint("% % % % %", right[0], right[1], right[3], right[5], right[6]));
    set_param(plugin, show, 0);
    expect(process(plugin, .[input, input], .[left, right]));

    // Controllers, pressure and pitch bend through IMidiMapping: hidden parameters, 16 channels of 130.
    expect_equal(plugin.params.count, 13 + 2080);
    expect(plugin.params[13].flags & cast(s32) Vst3.ParameterInfo_ParameterFlags.kIsHidden != 0);
    cc1, ok1 := midi_assignment(plugin, 3, 1);
    expect(ok1);
    bend, ok2 := midi_assignment(plugin, 0, cast(int) Vst3.ControllerNumbers.kPitchBend);
    expect(ok2);
    pressure, ok3 := midi_assignment(plugin, 1, cast(int) Vst3.ControllerNumbers.kAfterTouch);
    expect(ok3);
    _, no_channel := midi_assignment(plugin, 16, 1);
    expect(!no_channel);
    _, no_controller := midi_assignment(plugin, 0, cast(int) Vst3.ControllerNumbers.kCountCtrlNumber);
    expect(!no_controller);
    expect(param_normalized(plugin, bend) == 0.5, "pitch bend rests at the middle");
    set_param(plugin, cc1, 0.5, time = 5);
    set_param(plugin, bend, 0.5, time = 9);
    set_param(plugin, pressure, 1, time = 12);
    expect(process(plugin, .[input, input], .[left, right]));
    // The hook sends MIDI back: VST3's legacy events, which say the controller and its value.
    expect_equal(plugin.received.count, 3);
    F :: Vst3.ControllerNumbers;
    for plugin.received expect(it.type == cast(u16) Vst3.Event_EventTypes.kLegacyMIDICCOutEvent);
    a := plugin.received[0];
    expect(a.sampleOffset == 5 && a.midiCCOut.channel == 3 && a.midiCCOut.controlNumber == 1 && a.midiCCOut.value == 64, tprint("%", a.midiCCOut));
    b := plugin.received[1];
    expect(b.sampleOffset == 9 && b.midiCCOut.channel == 0 && b.midiCCOut.controlNumber == cast(u8) F.kPitchBend && b.midiCCOut.value == 0 && b.midiCCOut.value2 == 64, tprint("%", b.midiCCOut));
    c := plugin.received[2];
    expect(c.sampleOffset == 12 && c.midiCCOut.channel == 1 && c.midiCCOut.controlNumber == cast(u8) F.kAfterTouch && c.midiCCOut.value == 127, tprint("%", c.midiCCOut));
    expect(param_normalized(plugin, cc1) == 0.5, "it remembers what it was set to");

    // A new latency: VST3 wants restartComponent on the main thread, which the next call there makes, once.
    expect_equal(latency(plugin), 16);
    restarts_before := plugin.restarts.count;
    lookahead := find_named(plugin.params, "Lookahead");
    set_param(plugin, lookahead, plain_to_normalized(plugin, lookahead, 200));
    expect(process(plugin, .[input, input], .[left, right]));
    expect_equal(plugin.restarts.count, restarts_before);    // not from the audio thread
    expect_equal(latency(plugin), 200);
    gain_id := find_named(plugin.params, "Gain");
    plugin.controller.lpVtbl.setParamNormalized(plugin.controller, gain_id, param_normalized(plugin, gain_id));
    expect_equal(plugin.restarts.count, restarts_before + 1);
    expect(plugin.restarts[restarts_before] & cast(s32) Vst3.RestartFlags.kLatencyChanged != 0);
    plugin.controller.lpVtbl.setParamNormalized(plugin.controller, gain_id, param_normalized(plugin, gain_id));
    expect_equal(plugin.restarts.count, restarts_before + 1);

    // The same state bytes hold in VST3, with the migration: a version 1 state with drive 50 gives gain 2.
    v1: [..] u8;
    v1.allocator = temp;
    for "JAPS" array_add(*v1, it);
    put_u32_le(*v1, 1);
    put_u32_le(*v1, 1);
    put_u32_le(*v1, 1);
    put_u32_le(*v1, 0x1FAEE677);
    for u8.[0, 0, 0, 0, 0, 0, 0x49, 0x40] array_add(*v1, it);
    expect(load_state(plugin, v1));
    expect(process(plugin, .[input, input], .[left, right]));
    expect(left[0] == 1, tprint("gain 2 gives %", left[0]));
}

features_in_lv2 :: (path: string) {
    library, error := open_lv2(path);
    expect(!error, error);
    defer close(*library);
    plugin, plugin_error := create_lv2_plugin(*library, 48000, 256);
    expect(!plugin_error, plugin_error);
    defer close(*plugin);

    side := find_port(*library, "sidechain_1");
    expect(side != null);
    expect(side.audio && side.input);
    expect(contains(side.properties, "lv2:isSideChain"));
    expect(contains(side.properties, "lv2:connectionOptional"));

    input: [64] float;
    left, right: [64] float;
    for * input it.* = 0.5;
    key: [64] float;
    for * key it.* = 0.125;
    process(plugin, .[input, input], .[left, right]);
    expect(right[10] == -1, "not connected");
    process(plugin, .[input, input], .[left, right], sidechain = .[key]);
    expect(right[10] == 0.125, tprint("the key is %", right[10]));
    expect(find_port(*library, "bands_1_level") != null);

    // The latency port follows report_latency, at once.
    expect(control(plugin, "latency") == 16, tprint("latency %", control(plugin, "latency")));
    set_control(plugin, "lookahead", 300);
    process(plugin, .[input, input], .[left, right]);
    expect(control(plugin, "latency") == 300, tprint("latency %", control(plugin, "latency")));

    // A readonly parameter is a control output that shows what the plugin wrote.
    expect(control(plugin, "peak") == 0.5, tprint("peak %", control(plugin, "peak")));
    // A control input's change reaches the event hook.
    set_control(plugin, "gain", 2);
    process(plugin, .[input, input], .[left, right]);
    expect(left[0] == 1, tprint("gain 2 gives %", left[0]));
}
