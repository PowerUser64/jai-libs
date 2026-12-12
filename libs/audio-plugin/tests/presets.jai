// Factory presets, in the core, the generic editor, and through each format's host calls, against values worked out by
// hand: 10^(-6.0206/20) = 0.49999999501 and 10^(-20/20) = 0.1 (Python); a 450-parameter plugin's ramp is i / 150.
//
// Editor pixels: Presets' generic editor is 420 wide (four cells of 100, padding 10), so its selector runs from x 10 to
// 410 and y 38 to 58: the previous button to x 32, the next from x 388, the name between; list rows start at y 58, 18 tall.
#import "Basic";
#import "Math";
#import "File";
#import "Process";
#import "String";
#import "Thread";
#import "Atomics";
#import "Extensions/Testing";
#import "audio-plugin/host";
#import "audio-plugin/gui";
#import "vst3";

#scope_file
FC :: #import "audio-plugin";

// ---- The core

Tester_Mode :: enum s32 { SOFT; HARD; }
Tester_Band :: struct { level: float = 0.5; @Param(min=0,max=1) }

Tester :: struct {
    INFO :: FC.Plugin_Info.{id = "org.jai-libs.test.presets", name = "Tester", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 1};
    gain_db: float = 0;     @Param(min=-60,max=24,unit=dB)
    mode: Tester_Mode;      @Param
    count: s32 = 4;         @Param(min=0,max=16)
    on := false;            @Param
    bands: [2] Tester_Band; @Param_Group(name=Band)
    meter: float = 0.125;   @Param(readonly,min=0,max=4)
    bypass := false;        @Param(bypass)

    PRESETS :: FC.Plugin_Preset(Tester).[
        .{"Init", .{}},
        .{"Half", .{gain_db = -6.0206, mode = .HARD}},
        .{"Band", .{count = 9, on = true, bands = .[.{level = 0.25}, .{level = 1}]}},
    ];

    amplitude: float = 1;
    heard: int;
    heard_amplitude: float;
    extra: int = 7;     // not a parameter, so no preset has it, and it stays
    scratch: [8] float = ---;   // nothing a preset's check should trip on

    event :: (using p: *Tester, e: *FC.Plugin_Event) {
        if e.kind != .PARAM return;
        heard += 1;
        amplitude = FC.db_to_amplitude(gain_db);
    }
    process :: (using p: *Tester, block: *FC.Process_Block) {
        for i: 0..block.frames - 1 block.outputs[0][i] = block.inputs[0][i] * amplitude;
    }
}

No_Presets :: struct {
    INFO :: FC.Plugin_Info.{id = "org.jai-libs.test.no-presets", name = "None", vendor = "jai-libs"};
    gain: float = 1; @Param(min=0,max=2)
    process :: (p: *No_Presets, block: *FC.Process_Block) {}
}

Tester_Index :: enum s32 { GAIN; MODE; COUNT; ON; BAND_1; BAND_2; METER; BYPASS; }
GAIN :: 0;

// One block of `frames` ones, and its last output sample.
run_block :: (instance: *FC.Plugin_Instance, frames := 16) -> float {
    input: [64] float;
    output: [64] float;
    for 0..frames - 1 input[it] = 1;
    runner := FC.begin_block(instance, frames, *float.[input.data], *float.[output.data]);
    FC.finish_block(*runner);
    return output[frames - 1];
}

#scope_export
presets_become_values_in_parameter_order :: (t: *Test) {
    class := FC.make_plugin_class(Tester);
    expect_equal(class.params.count, 8);
    expect_equal(class.presets.count, 3);
    expect_equal(class.presets[0].name, "Init");
    expect_equal(class.presets[2].name, "Band");
    // Left out: the defaults. Named: their values, an enum by its number, a bool as 0 or 1, a group's by its order.
    expect_values(class.presets[0].values, .[0, 0, 4, 0, 0.5, 0.5, 0.125, 0]);
    half := class.presets[1].values;
    expect(below(abs(half[0] - -6.0206), 1.0e-5), tprint("%", half[0]));
    expect_values(array_view(half, 1, 7), .[1, 4, 0, 0.5, 0.5, 0.125, 0]);
    expect_values(class.presets[2].values, .[0, 0, 9, 1, 0.25, 1, 0.125, 0]);
    expect_equal(FC.find_preset(class.presets, "Band"), 2);
    expect_equal(FC.find_preset(class.presets, "band"), -1);
    // Whole names only.
    expect_equal(FC.find_preset(class.presets, "Ban"), -1);
    expect_equal(FC.find_preset(class.presets, "B"), -1);
    expect_equal(FC.find_preset(class.presets, "Bands"), -1);
    expect_equal(FC.find_preset(class.presets, ""), -1);

    none := FC.make_plugin_class(No_Presets);
    expect_equal(none.presets.count, 0);
} @test
#scope_file

expect_values :: (got: [] float64, want: [] float64, loc := #caller_location) {
    expect_equal(got.count, want.count, loc = loc);
    if got.count != want.count return;
    for got expect(it == want[it_index], tprint("value % is %, want %", it_index, it, want[it_index]), loc = loc);
}

#scope_export
a_loaded_preset_reaches_the_hook_before_the_blocks_first_sample :: (t: *Test) {
    class := FC.make_plugin_class(Tester);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    FC.activate(instance, 48000, 64);
    s := cast(*Tester) instance.user;
    expect_equal(run_block(instance), 1.0);

    expect(FC.load_preset(instance, 1));
    // The main thread reads the new values at once; the struct is the audio thread's, and waits for the block.
    expect(below(abs(FC.param_value(instance, xx Tester_Index.GAIN) - -6.0206), 1.0e-5));
    expect_equal(s.gain_db, 0.0);
    output := run_block(instance);
    expect(below(abs(output - 0.5), 1.0e-5), tprint("the first block after the preset gives %, want 0.5: the hook must have run first", output));
    expect_equal(s.mode, Tester_Mode.HARD);
    // Every parameter it sets is heard of, once: six, not the meter nor the bypass.
    expect_equal(s.heard, 6);
    expect_equal(s.extra, 7);

    // Left out: back to the default, whatever the last preset was.
    expect(FC.load_preset(instance, 2));
    expect_equal(run_block(instance), 1.0);
    expect_equal(s.mode, Tester_Mode.SOFT);
    expect_equal(s.count, 9);
    expect(s.on);
    expect_equal(s.bands[1].level, 1.0);
    // The same state bytes as setting them by hand: no preset number, no format change.
    a: [..] u8;
    a.allocator = temp;
    FC.save_state(instance, *a);
    other := FC.create_instance(*class);
    defer FC.destroy_instance(other);
    FC.request_param(other, xx Tester_Index.COUNT, 9);
    FC.request_param(other, xx Tester_Index.ON, 1);
    FC.request_param(other, xx Tester_Index.BAND_1, 0.25);
    FC.request_param(other, xx Tester_Index.BAND_2, 1);
    b: [..] u8;
    b.allocator = temp;
    FC.save_state(other, *b);
    expect(cast(string) a == cast(string) b, "a preset's state differs from the same values set by hand");

    expect(!FC.load_preset(instance, 3));
    expect(!FC.load_preset(instance, -1));
} @test
#scope_file

#scope_export
a_preset_leaves_meters_and_bypass_alone :: (t: *Test) {
    class := FC.make_plugin_class(Tester);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    FC.activate(instance, 48000, 64);
    s := cast(*Tester) instance.user;
    FC.request_param(instance, xx Tester_Index.BYPASS, 1);
    run_block(instance);
    s.meter = 3;
    expect(FC.load_preset(instance, 1));
    run_block(instance);
    expect(s.bypass, "a preset turned the bypass off");
    expect_equal(s.meter, 3.0);
    expect_equal(FC.param_value(instance, xx Tester_Index.METER), 3.0);
} @test
#scope_file

#scope_export
a_preset_batch_lands_in_one_block :: (t: *Test) {
    class := FC.make_plugin_class(Tester);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    FC.activate(instance, 48000, 64);
    s := cast(*Tester) instance.user;
    FC.begin_request_batch(instance);
    FC.request_param(instance, xx Tester_Index.COUNT, 2);
    run_block(instance);
    expect_equal(s.count, 4);     // a block in the middle of a batch sees none of it
    FC.request_param(instance, xx Tester_Index.ON, 1);
    FC.end_request_batch(instance);
    run_block(instance);
    expect_equal(s.count, 2);
    expect(s.on);
} @test
#scope_file

// With a plugin that's never active, a preset applies at once, and there's no hook, as activate works things out.
#scope_export
an_inactive_instance_takes_a_preset_at_once :: (t: *Test) {
    class := FC.make_plugin_class(Tester);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    expect(FC.load_preset(instance, 2));
    s := cast(*Tester) instance.user;
    expect_equal(s.count, 9);
    expect_equal(s.heard, 0);
} @test
#scope_file

// Two threads, as in a host. Each preset's two parameters are equal, so a block seeing half of one has them differ.
Paired :: struct {
    INFO :: FC.Plugin_Info.{id = "org.jai-libs.test.paired", name = "Paired", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 1};
    a: float = 0.25; @Param(min=0,max=1)
    b: float = 0.25; @Param(min=0,max=1)
    c: float = 0.25; @Param(min=0,max=1)
    PRESETS :: FC.Plugin_Preset(Paired).[
        .{"Low", .{a = 0.25, b = 0.25, c = 0.25}},
        .{"High", .{a = 0.75, b = 0.75, c = 0.75}},
    ];
    torn: s64;
    heard: s64;
    event :: (using p: *Paired, e: *FC.Plugin_Event) { if e.kind == .PARAM heard += 1; }
    process :: (using p: *Paired, block: *FC.Process_Block) { if a != b || b != c torn += 1; }
}

Audio_Run :: struct {
    instance: *FC.Plugin_Instance;
    blocks: s64;
    stop: u32;
}

audio_run_proc :: (thread: *Thread) -> s64 {
    run := cast(*Audio_Run) thread.data;
    FC.with_audio_context(run.instance, #code {
        while !atomic_load(*run.stop) {
            run_block(run.instance, 8);
            atomic_add(*run.blocks, 1);
        }
    });
    return 0;
}

// Loads, at about one a block, while a thread runs blocks: nothing's dropped, nothing's half applied, nothing allocates.
#scope_export
presets_during_processing_arrive_whole :: (t: *Test) {
    FC.audio_allocation_policy = .COUNT;
    defer FC.audio_allocation_policy = .STOP;
    class := FC.make_plugin_class(Paired);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    FC.activate(instance, 48000, 64);
    run: Audio_Run;
    run.instance = instance;
    thread: Thread;
    thread.data = *run;
    thread_init(*thread, audio_run_proc);
    thread_start(*thread);
    LOADS :: 2000;
    for 1..LOADS {
        expect(FC.load_preset(instance, it % 2));
        // A block that began before this load may take part of it, and the next one the rest, if a further load came
        // between them. Two blocks later this one is over.
        seen := atomic_load(*run.blocks);
        while atomic_load(*run.blocks) < seen + 2 { }
    }
    atomic_store(*run.stop, 1);
    while !thread_is_done(*thread) sleep_milliseconds(1);
    thread_deinit(*thread);
    s := cast(*Paired) instance.user;
    expect_equal(s.torn, 0);
    expect_equal(atomic_load(*instance.audio_allocations), 0);
    // Each load changes three, and the hook hears of each.
    expect_equal(s.heard, 3 * LOADS);
    expect_equal(s.a, 0.25);    // LOADS % 2 == 0, so the last was "Low"
    expect_equal(FC.param_value(instance, 1), 0.25);
} @test
#scope_file

#scope_export
a_bad_preset_stops_the_build :: (t: *Test) {
    says :: (name: string, message: string, loc := #caller_location) {
        root := tprint("%..", #filepath);
        path := tprint("tests/features/presets/bad/%.jai", name);
        result, out, err := run_command("jaic", path, "-import_dir", "..", "-import_dir", "../../bindings", working_directory = root, capture_and_return_output = true,, temp);
        expect(result.exit_code != 0, tprint("% must not compile", path), loc = loc);
        expect(contains(tprint("%1%2", out, err), message), tprint("% said:\n%\n%", path, out, err), loc = loc);
    }
    says("typo", "has no member `gain_dbb`");
    says("wrong_type", "loud");
    says("out_of_range", "preset \"Loud\" sets gain_db to 100, outside its range -60 to 24");
    // One float past the end of a range whose end a float can't hold (tests/features/presets/names has a preset at it).
    says("edge_of_range", "preset \"Over\" sets third to 0.333333373, outside its range 0 to 0.333333343");
    // A default, by the same rule: a float parameter's ends are the floats its field can hold.
    says("default_outside", "over starts at 1.30000007, outside its range 0.699999988 to 1.29999995");
    // Ends no float can hold: infinite as floats, which no format can advertise.
    says("huge_max", "x has max 1e+39, which a float can't hold");
    says("huge_min", "x has min -1e+39, which a float can't hold");
    says("infinite_default", "x starts at inf, which isn't a number a parameter can hold");
    // Range messages give 9 significant digits: min=0.3 is 0.300000012 as a float.
    says("skew_message", "centre= strictly between min 0.300000012 and max 1, and centre is 0.3");
    says("tiny_range", "preset \"Under\" sets small to 1.23456772e-07, outside its range 1.23456786e-07 to 0.5");
    says("readonly", "preset \"Meter\" sets meter, which is readonly");
    says("bypass", "preset \"Off\" sets off, the bypass switch");
    says("not_a_param", "preset \"State\" sets sample_length, which isn't a parameter");
    says("nested_not_a_param", "preset \"State\" sets bands[1].note, which isn't a parameter");
    says("same_name", "has two presets named \"Twin\"");
    says("no_name", "preset 1 of Bad has no name");
    says("other_plugin", "PRESETS must be a list of Plugin_Preset(T)");
} @test
#scope_file

// ---- The generic editor, with no window

Edit_Log :: struct {
    instance: *FC.Plugin_Instance;
    begins: [16] int;
    performs: [16] int;
    ends: [16] int;
    open: [16] int;
    chosen := -1;
    chosen_count: int;
    order_ok := true;
}

log_host :: (log: *Edit_Log) -> Editor_Host {
    h: Editor_Host;
    h.data = log;
    h.begin_edit = (data: *void, i: int) { l := cast(*Edit_Log) data; l.begins[i] += 1; l.open[i] += 1; };
    h.perform_edit = (data: *void, i: int, v: float64) {
        l := cast(*Edit_Log) data;
        if !l.open[i] l.order_ok = false;
        l.performs[i] += 1;
        FC.request_param(l.instance, i, v);
    };
    h.end_edit = (data: *void, i: int) { l := cast(*Edit_Log) data; if !l.open[i] l.order_ok = false; l.ends[i] += 1; l.open[i] -= 1; };
    h.value = (data: *void, i: int) -> float64 { return FC.param_value((cast(*Edit_Log) data).instance, i); };
    return h;
}

mouse :: (e: *Editor, kind: Ui_Event_Kind, x: float64, y: float64, wheel := 0.0, time_ms: s64 = 0) {
    event := Ui_Event.{kind = kind, x = x, y = y, wheel = wheel, time_ms = time_ms};
    render(e, *event);
}

click :: (e: *Editor, x: float64, y: float64, time_ms: s64 = 10000) {
    mouse(e, .PRESS, x, y, time_ms = time_ms);
    mouse(e, .RELEASE, x, y, time_ms = time_ms + 1);
    // What a window does next, if the editor asks.
    if e.dirty render(e);
}

// The tester's generic editor has eight visible parameters, all in four columns: 420 wide. See the top of this file.
PREVIOUS_X :: 20.0;
NEXT_X :: 400.0;
NAME_X :: 200.0;
BAR_Y :: 48.0;
list_row_y :: (row: int) -> float64 { return 58 + 18 * row + 9.0; }

Editor_Setup :: struct {
    class: FC.Plugin_Class;
    instance: *FC.Plugin_Instance;
    e: *Editor;
    log: Edit_Log;
}

open_tester_editor :: (using setup: *Editor_Setup, $T: Type) {
    class = FC.make_plugin_class(T);
    instance = FC.create_instance(*class);
    log.instance = instance;
    e = create_editor(instance, log_host(*log));
    e.ui.preset_chosen = (data: *void, index: int) { l := cast(*Edit_Log) data; l.chosen = index; l.chosen_count += 1; };
    render(e);
}

close_tester_editor :: (using setup: *Editor_Setup) {
    destroy_editor(e);
    FC.destroy_instance(instance);
}

current_value :: (s: *Editor_Setup, i: Tester_Index) -> float64 {
    return FC.param_value(s.instance, cast(int) i);
}

#scope_export
the_generic_editor_has_a_selector_only_with_presets :: (t: *Test) {
    with := FC.make_plugin_class(Tester);
    w, h := editor_logical_size(*with);
    expect_equal(w, 420);
    // 34 of header, 26 of selector, 3 rows of knobs at 108 and 2 of group headings at 20... from has_groups' own layout.
    rows, headings := generic_group_layout(*with);
    expect_equal(h, 34 + 26 + rows * 108 + headings * 20 + 10);
    none := FC.make_plugin_class(No_Presets);
    nw, nh := editor_logical_size(*none);
    // One knob, as the editor always had: 100 + 20 wide, 34 + 108 + 10 tall.
    expect_equal(nw, 120);
    expect_equal(nh, 152);
} @test
#scope_file

#scope_export
a_narrow_plugin_widens_for_its_preset_selector :: (t: *Test) {
    class := FC.make_plugin_class(Paired);
    w := editor_logical_size(*class);
    expect_equal(w, 320);
    One :: struct {
        INFO :: FC.Plugin_Info.{id = "org.jai-libs.test.one", name = "One", vendor = "jai-libs"};
        a: float; @Param
        PRESETS :: FC.Plugin_Preset(One).[.{"A", .{a = 1}}];
        process :: (p: *One, block: *FC.Process_Block) {}
    }
    one := FC.make_plugin_class(One);
    w2 := editor_logical_size(*one);
    expect_equal(w2, 220);
} @test
#scope_file

#scope_export
the_preset_arrows_and_wheel_move_through_presets :: (t: *Test) {
    s: Editor_Setup;
    open_tester_editor(*s, Tester);
    defer close_tester_editor(*s);
    // The defaults are "Init".
    expect_equal(current_preset(*s.e.ui), 0);
    click(s.e, NEXT_X, BAR_Y);
    expect_equal(current_preset(*s.e.ui), 1);
    expect(below(abs(current_value(*s, .GAIN) - -6.0206), 1.0e-5));
    expect_equal(s.log.chosen, 1);
    click(s.e, NEXT_X, BAR_Y);
    expect_equal(current_preset(*s.e.ui), 2);
    expect_equal(current_value(*s, .COUNT), 9.0);
    click(s.e, NEXT_X, BAR_Y);
    expect_equal(current_preset(*s.e.ui), 0);       // round to the first
    click(s.e, PREVIOUS_X, BAR_Y);
    expect_equal(current_preset(*s.e.ui), 2);       // and back to the last
    expect_equal(s.log.chosen_count, 4);

    // The wheel, on the name: down is next, up is previous, and it stops at the ends.
    mouse(s.e, .WHEEL, NAME_X, BAR_Y, wheel = 1);
    expect_equal(current_preset(*s.e.ui), 1);
    mouse(s.e, .WHEEL, NAME_X, BAR_Y, wheel = 1);
    expect_equal(current_preset(*s.e.ui), 0);
    mouse(s.e, .WHEEL, NAME_X, BAR_Y, wheel = 1);
    expect_equal(current_preset(*s.e.ui), 0);
    mouse(s.e, .WHEEL, NAME_X, BAR_Y, wheel = -1);
    expect_equal(current_preset(*s.e.ui), 1);
    expect(s.log.order_ok);
} @test
#scope_file

#scope_export
a_preset_from_the_editor_is_whole_gestures_for_what_changes :: (t: *Test) {
    s: Editor_Setup;
    open_tester_editor(*s, Tester);
    defer close_tester_editor(*s);
    // "Init" to "Half" changes Gain and Mode.
    click(s.e, NEXT_X, BAR_Y);
    for 0..7 {
        want := ifx it == cast(int) Tester_Index.GAIN || it == cast(int) Tester_Index.MODE then 1 else 0;
        expect(s.log.begins[it] == want && s.log.performs[it] == want && s.log.ends[it] == want,
            tprint("parameter %: % begins, % performs, % ends; want % of each", it, s.log.begins[it], s.log.performs[it], s.log.ends[it], want));
    }
    expect(s.log.order_ok);
    expect_equal(s.log.open[GAIN], 0);
} @test
#scope_file

#scope_export
a_moved_knob_leaves_the_preset_and_the_arrows_go_on_from_there :: (t: *Test) {
    s: Editor_Setup;
    open_tester_editor(*s, Tester);
    defer close_tester_editor(*s);
    click(s.e, NEXT_X, BAR_Y);
    expect_equal(current_preset(*s.e.ui), 1);
    // Count's knob: the third cell, at x 210 + 22 to 288; y 68 + 14 up.
    mouse(s.e, .PRESS, 250, 110);
    mouse(s.e, .MOVE, 250, 80);
    mouse(s.e, .RELEASE, 250, 80);
    expect_equal(current_preset(*s.e.ui), -1);
    click(s.e, NEXT_X, BAR_Y);
    expect_equal(current_preset(*s.e.ui), 0);
    // A value set by hand to match a preset is that preset again.
    click(s.e, NEXT_X, BAR_Y);
    mouse(s.e, .PRESS, 250, 110);
    mouse(s.e, .MOVE, 250, 80);
    mouse(s.e, .RELEASE, 250, 80);
    FC.request_param(s.instance, xx Tester_Index.COUNT, 4);
    expect_equal(current_preset(*s.e.ui), 1);
} @test
#scope_file

#scope_export
the_preset_list_opens_applies_and_covers_what_is_under_it :: (t: *Test) {
    s: Editor_Setup;
    open_tester_editor(*s, Tester);
    defer close_tester_editor(*s);
    click(s.e, NAME_X, BAR_Y);
    expect(s.e.ui.preset_list.open, "pressing the name opens the list");
    // The press on the name opens it only: nothing is applied.
    expect_equal(s.log.chosen_count, 0);

    // Row 1 is over Gain's knob (x 32 to 88, y 82 to 138). The list takes the press and the knob doesn't.
    gain_before := current_value(*s, .GAIN);
    mouse(s.e, .MOVE, 60, list_row_y(1));
    click(s.e, 60, list_row_y(1));
    expect(!s.e.ui.preset_list.open, "a row closes it");
    expect_equal(s.log.chosen, 1);
    expect_equal(s.e.ui.active, -1);
    expect_equal(s.log.begins[GAIN], 1);    // the preset's gesture, and none from the knob under the row
    expect(below(abs(current_value(*s, .GAIN) - -6.0206), 1.0e-5), "the row applied its preset");
    expect(!(gain_before == current_value(*s, .GAIN)));

    // A press elsewhere closes it, and doesn't reach the knob it's over.
    click(s.e, NAME_X, BAR_Y);
    expect(s.e.ui.preset_list.open);
    mode_before := current_value(*s, .MODE);
    // Below the three rows, which end at y 112, and on Gain's knob.
    gain_begins := s.log.begins[GAIN];
    mouse(s.e, .PRESS, 60, 125);
    expect(!s.e.ui.preset_list.open, "a press outside closes it");
    expect_equal(s.e.ui.active, -1);
    expect_equal(s.log.begins[GAIN], gain_begins);
    mouse(s.e, .RELEASE, 60, 125);
    expect_equal(current_value(*s, .MODE), mode_before);
    expect_equal(s.log.chosen_count, 1);
    expect(s.log.order_ok);
} @test
#scope_file

Long_List :: struct {
    INFO :: FC.Plugin_Info.{id = "org.jai-libs.test.long-list", name = "Long", vendor = "jai-libs"};
    a: s32; @Param(min=0,max=40)
    PRESETS :: #run make();
    make :: () -> [] FC.Plugin_Preset(Long_List) {
        result := NewArray(40, FC.Plugin_Preset(Long_List));
        for * result { it.name = tprint("Preset % with quite a long name to be cut short", it_index); it.values.a = cast(s32) it_index; }
        return result;
    }
    process :: (p: *Long_List, block: *FC.Process_Block) {}
}

#scope_export
a_long_preset_list_scrolls_within_the_window :: (t: *Test) {
    s: Editor_Setup;
    open_tester_editor(*s, Long_List);
    defer close_tester_editor(*s);
    // 220 wide and 34 + 26 + 108 + 10 = 178 tall; the list starts at 58, so (178 - 58 - 2) / 18 = 6 rows fit.
    expect_equal(s.e.height, 178);
    click(s.e, 110, BAR_Y);
    list := *s.e.ui.preset_list;
    expect(list.open);
    expect_equal(list.first, 0);
    mouse(s.e, .WHEEL, 110, list_row_y(0), wheel = -1);
    mouse(s.e, .WHEEL, 110, list_row_y(0), wheel = -1);
    expect_equal(list.first, 2);
    // The second row is now preset 3.
    click(s.e, 110, list_row_y(1));
    expect_equal(FC.param_value(s.instance, 0), 3.0);
    // Opened again, it shows the current preset in the middle: first = 3 - 6 / 2 = 0.
    click(s.e, 110, BAR_Y);
    expect_equal(list.first, 0);
    click(s.e, 5, 170);
    // At the end, it stops at the last that fills the rows: 40 - 6.
    FC.request_param(s.instance, 0, 39);
    click(s.e, 110, BAR_Y);
    expect_equal(list.first, 34);
    mouse(s.e, .WHEEL, 110, list_row_y(0), wheel = -1);
    expect_equal(list.first, 34);
    // Row 5, past the window's end? No: 58 + 6 * 18 = 166, and a press at 170 is outside the rows.
    click(s.e, 110, 170);
    expect(!list.open);
    expect_equal(FC.param_value(s.instance, 0), 39.0);
} @test
#scope_file

// How many pixels of a rectangle, in logical pixels, aren't this colour.
pixels_not :: (e: *Editor, x: int, y: int, w: int, h: int, color: Color) -> int {
    count := 0;
    for row: y..y + h - 1 for col: x..x + w - 1 if e.canvas.pixels[row * e.canvas.width + col] != color count += 1;
    return count;
}

#scope_export
the_preset_selector_is_drawn :: (t: *Test) {
    s: Editor_Setup;
    open_tester_editor(*s, Tester);
    defer close_tester_editor(*s);
    theme := s.e.ui.theme;
    // Each button holds its arrow on the header colour; the name's bar holds text on the knob colour.
    expect(pixels_not(s.e, 10, 38, 22, 20, theme.header) > 0, "no previous arrow");
    expect(pixels_not(s.e, 10, 38, 22, 20, theme.header) < 22 * 20 / 2, "the previous button isn't on the header colour");
    expect(pixels_not(s.e, 388, 38, 22, 20, theme.header) > 0, "no next arrow");
    name_pixels := pixels_not(s.e, 32, 38, 356, 20, theme.knob);
    expect(name_pixels > 0 && name_pixels < 356 * 20 / 2, tprint("the name's bar has % other pixels", name_pixels));
    // With the list open: under row 2 it's the list's colour, not the knobs', and row 0 has "Init" in the accent colour.
    click(s.e, NAME_X, BAR_Y);
    render(s.e);
    expect_equal(s.e.ui.preset_list.open, true);
    row_2 := pixels_not(s.e, 32, 94, 356, 18, theme.header);
    expect(row_2 > 0 && row_2 < 356 * 18 / 2, tprint("row 2 has % other pixels", row_2));
    // Text is blended, so count what's more blue than red, which the theme's plain text and header aren't by much.
    bluish :: (e: *Editor, y: int) -> int {
        count := 0;
        for row: y..y + 17 for x: 32..387 {
            p := e.canvas.pixels[row * e.canvas.width + x];
            if (p & 0xFF) > ((p >> 16) & 0xFF) + 60 count += 1;
        }
        return count;
    }
    expect(bluish(s.e, 58) > 0, "the current preset isn't in the accent colour");
    expect_equal(bluish(s.e, 76), 0, "a row that isn't the current preset is");
    // A row applies its preset at the end of a pass, after the knobs were drawn with the old values, so one more pass is asked for.
    mouse(s.e, .PRESS, NAME_X, list_row_y(2));
    expect(s.e.dirty, "the knobs still show the old values");
    render(s.e);
    expect(!s.e.dirty, "one more pass was enough");
    mouse(s.e, .RELEASE, NAME_X, list_row_y(2));
    expect_equal(current_preset(*s.e.ui), 2);
} @test
#scope_file

// A drag going on when a preset arrives ends there, whoever brought the preset.
#scope_export
applying_a_preset_ends_a_drag :: (t: *Test) {
    s: Editor_Setup;
    open_tester_editor(*s, Tester);
    defer close_tester_editor(*s);
    // Gain's knob. The press opens a gesture.
    mouse(s.e, .PRESS, 60, 110);
    mouse(s.e, .MOVE, 60, 90);
    expect_equal(s.log.open[GAIN], 1);
    apply_preset(*s.e.ui, 1);
    expect_equal(s.log.open[GAIN], 0);
    expect_equal(s.e.ui.active, -1);
    expect(below(abs(current_value(*s, .GAIN) - -6.0206), 1.0e-5));
    // The rest of that drag moves nothing, and its release ends nothing more.
    mouse(s.e, .MOVE, 60, 40);
    expect(below(abs(current_value(*s, .GAIN) - -6.0206), 1.0e-5), "the old drag overwrote the preset");
    mouse(s.e, .RELEASE, 60, 40);
    expect_equal(s.log.begins[GAIN], s.log.ends[GAIN]);
    expect(s.log.order_ok);
} @test
#scope_file

#scope_export
a_preset_the_host_loads_ends_a_drag_at_the_next_pass :: (t: *Test) {
    s: Editor_Setup;
    open_tester_editor(*s, Tester);
    defer close_tester_editor(*s);
    mouse(s.e, .PRESS, 60, 110);
    mouse(s.e, .MOVE, 60, 90);
    expect(FC.load_preset(s.instance, 1));
    expect(values_changed(s.e), "the window must know to draw");
    mouse(s.e, .MOVE, 60, 40);
    expect_equal(s.log.open[GAIN], 0);
    expect(below(abs(current_value(*s, .GAIN) - -6.0206), 1.0e-5), "the drag overwrote the host's preset");
    mouse(s.e, .RELEASE, 60, 40);
    expect_equal(s.log.begins[GAIN], s.log.ends[GAIN]);
    expect(s.log.order_ok);
} @test
#scope_file

// A preset that changes no value must still end the drag, with no move of the mouse to prompt a pass.
#scope_export
a_preset_changing_nothing_still_ends_a_drag :: (t: *Test) {
    s: Editor_Setup;
    open_tester_editor(*s, Tester);
    defer close_tester_editor(*s);
    mouse(s.e, .PRESS, 60, 110);
    expect_equal(s.log.open[GAIN], 1);
    expect(!values_changed(s.e));
    expect(FC.load_preset(s.instance, 0));      // "Init", which they already are
    expect(values_changed(s.e), "the window has no reason to draw, so the gesture stays open");
    render(s.e);
    expect_equal(s.log.open[GAIN], 0);
    expect(!values_changed(s.e));
} @test
#scope_file

#scope_export
no_presets_no_selector :: (t: *Test) {
    s: Editor_Setup;
    open_tester_editor(*s, No_Presets);
    defer close_tester_editor(*s);
    expect_equal(s.e.width, 120);
    expect_equal(s.e.height, 152);
    click(s.e, 60, 48);
    expect(!s.e.ui.preset_list.open);
    expect_equal(current_preset(*s.e.ui), -1);
    apply_preset(*s.e.ui, 0);
    expect_equal(s.log.chosen_count, 0);
    expect_equal(preset_selector(*s.e.ui, 0, 0, 100), false);
} @test
#scope_file

// ---- Through the formats' own calls

plugin_path :: (relative: string) -> string { return tprint("%../%", #filepath, relative); }

PRESET_KIND_FILE: u32 : xx C.clap_preset_discovery_location_kind.FILE;
PRESET_KIND_PLUGIN: u32 : xx C.clap_preset_discovery_location_kind.PLUGIN;

#scope_export
// Alone (@serial): with three plugins to build, it takes the longest, and longer still beside other builds.
presets_through_the_formats :: (t: *Test) {
    push_allocator(temp);
    begin_building(t);
    keep_an_x_connection();     // tests/features.jai
    build("tests/features/presets/build.jai", "tests/features/presets/Presets.clap");
    build("tests/features/presets/many/build.jai", "tests/features/presets/many/Many.clap");
    build("tests/features/presets/names/build.jai", "tests/features/presets/names/Names.clap");
    clap_lists_its_presets_in_the_plugin();
    clap_loads_a_preset_and_tells_the_host();
    clap_refuses_what_it_has_not_got();
    clap_keeps_a_preset_through_state();
    clap_many_parameters_load_whole();
    clap_editor_checks();
    vst3_has_the_editors_selector_and_no_list();
    lv2_lists_presets_in_its_turtle();
    lv2_names_and_values_read_back_as_clap_has_them();
    float_range_ends_hold_in_every_format();
    #if OS == .MACOS au_checks();
} @test @serial
#scope_file

ones :: (n: int) -> [] float {
    r := NewArray(n, float,, temp);
    for * r it.* = 1;
    return r;
}

clap_lists_its_presets_in_the_plugin :: () {
    library, error := open_clap(plugin_path("tests/features/presets/Presets.clap"));
    expect_equal(error, "");
    defer close(*library);
    for factory_id: string.[C.CLAP_PRESET_DISCOVERY_FACTORY_ID, C.CLAP_PRESET_DISCOVERY_FACTORY_ID_COMPAT] {
        listing, found, list_error := list_clap_presets(*library, factory_id);
        expect(found, tprint("no factory %", factory_id));
        expect_equal(list_error, "");
        expect_equal(listing.factory_count, 1);
        expect_equal(listing.location_count, 1);
        expect_equal(listing.location_kind, PRESET_KIND_PLUGIN);
        expect(listing.location_is_null, "a PLUGIN location must be null, the header says");
        expect_equal(listing.location_flags, cast(u32) C.clap_preset_discovery_flags.FACTORY_CONTENT);
        expect_equal(listing.location_name, "Presets");
        expect_equal(listing.filetypes, 0);
        expect_equal(listing.presets.count, 4);
        if listing.presets.count != 4 continue;
        NAMES :: string.["Init", "Half", "Bright Band", "Quiet"];
        for listing.presets {
            expect_equal(it.name, NAMES[it_index]);
            expect_equal(it.load_key, NAMES[it_index]);
            expect_equal(it.plugin_ids.count, 1);
            expect_equal(it.plugin_ids[0], "clap:org.jai-libs.audio-plugin.presets");
            expect_equal(it.creators[0], "jai-libs");
        }
    }
    expect(clap_presets_refuse_location(*library, PRESET_KIND_FILE, "/nowhere".data), "a FILE location isn't this plugin's");
    expect(clap_presets_refuse_location(*library, PRESET_KIND_PLUGIN, "/nowhere".data), "a PLUGIN location with a path isn't this plugin's");

    // A FILE location is refused even with no path, and the receiver hears nothing.
    ok, begun, ids, creators := clap_preset_metadata(*library, PRESET_KIND_FILE, null);
    expect(!ok, "a FILE location with no path isn't this plugin's either");
    expect_equal(begun, 0);
    // Its own: four presets, each with its plugin id and creator. An empty path is taken as the null a host stored.
    ok, begun, ids, creators = clap_preset_metadata(*library, PRESET_KIND_PLUGIN, null);
    expect(ok);
    expect_equal(begun, 4);
    expect_equal(ids, 4);
    expect_equal(creators, 4);
    ok, begun = clap_preset_metadata(*library, PRESET_KIND_PLUGIN, "".data);
    expect(ok);
    expect_equal(begun, 4);
    // A receiver that answers false to the second preset's begin_preset hears no more: nothing about that preset, and
    // no third.
    ok, begun, ids, creators = clap_preset_metadata(*library, PRESET_KIND_PLUGIN, null, stop_after = 2);
    expect(ok, "stopping when the receiver says so isn't an error");
    expect_equal(begun, 2);
    expect_equal(ids, 1);
    expect_equal(creators, 1);

    // The factory makes a provider for its own provider id only.
    expect(clap_preset_provider_made(*library, "org.jai-libs.audio-plugin.presets.presets"));
    expect(!clap_preset_provider_made(*library, "org.jai-libs.audio-plugin.presets"), "the plugin's id isn't its provider's");
    expect(!clap_preset_provider_made(*library, "org.jai-libs.audio-plugin.presets.preset"));
    expect(!clap_preset_provider_made(*library, "org.jai-libs.audio-plugin.presets.presets2"));
    expect(!clap_preset_provider_made(*library, "other.vendor.presets"));
}

clap_loads_a_preset_and_tells_the_host :: () {
    library := open_clap(plugin_path("tests/features/presets/Presets.clap"));
    defer close(*library);
    plugin := create_plugin(*library, library.plugins[0].id, 48000, 64);
    defer close(*plugin);
    input := ones(16);
    left := NewArray(16, float,, temp);
    right := NewArray(16, float,, temp);
    expect(process(plugin, .[input, input], .[left, right]));
    expect_equal(left[15], 1.0);

    gain := plugin.params[find_param(plugin, "Gain")].id;
    mode := plugin.params[find_param(plugin, "Mode")].id;
    expect(load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, "Half"));
    value := param_value(plugin, gain);
    expect(below(abs(value - -6.0206), 1.0e-5), tprint("get_value says %", value));
    expect_equal(param_value(plugin, mode), 1.0);
    expect_equal(plugin.rescans, 1);
    // VALUES, as only values changed: ALL would have a host rescan the parameters' info too, which CLAP allows only
    // while the plugin is deactivated.
    expect_equal(plugin.rescan_flags, cast(u32) C.CLAP_PARAM_RESCAN.VALUES);
    expect_equal(plugin.presets_loaded, 1);
    expect_equal(to_string(plugin.last_preset_key.data), "Half");
    expect_equal(plugin.last_preset_kind, PRESET_KIND_PLUGIN);
    expect(!plugin.last_preset_had_location);

    // The next process, with an automation point in the same block: the preset comes first, at sample 0.
    set_param(plugin, gain, -20, time = 8);
    expect(process(plugin, .[input, input], .[left, right]));
    expect(below(abs(left[0] - 0.5), 1.0e-5), tprint("the preset gives %, want 0.5", left[0]));
    expect(below(abs(left[7] - 0.5), 1.0e-5), tprint("% before the point", left[7]));
    expect(below(abs(left[8] - 0.1), 1.0e-5), tprint("% after the point", left[8]));
    // A host's rescan is how it hears of a load it asked for: the plugin sends no gesture about it.
    expect_equal(plugin.received.count, 0);

    // Left out again: default, whatever came before.
    expect(load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, "Bright Band"));
    expect(process(plugin, .[input, input], .[left, right]));
    expect_equal(param_value(plugin, gain), 0.0);
    expect_equal(left[0], 1.0);
    expect_equal(param_value(plugin, plugin.params[find_param(plugin, "Steps")].id), 9.0);
    expect_equal(param_value(plugin, plugin.params[find_param(plugin, "Band 2 Level")].id), 1.0);
    expect_equal(plugin.preset_errors, 0);

    // While it isn't processing or active too, as a host may load before starting.
    plugin.plugin.stop_processing(plugin.plugin);
    plugin.plugin.deactivate(plugin.plugin);
    expect(load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, "Quiet"));
    expect_equal(param_value(plugin, gain), -20.0);
    plugin.plugin.activate(plugin.plugin, 48000, 1, 64);
    plugin.plugin.start_processing(plugin.plugin);
    expect(process(plugin, .[input, input], .[left, right]));
    expect(below(abs(left[0] - 0.1), 1.0e-5), tprint("after activating: %", left[0]));
}

clap_refuses_what_it_has_not_got :: () {
    library := open_clap(plugin_path("tests/features/presets/Presets.clap"));
    defer close(*library);
    plugin := create_plugin(*library, library.plugins[0].id, 48000, 64);
    defer close(*plugin);
    gain := plugin.params[find_param(plugin, "Gain")].id;
    expect(!load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, "Nothing Like It"));
    expect(!load_clap_preset(plugin, PRESET_KIND_FILE, "/nowhere/Half".data, "Half"));
    expect(!load_clap_preset(plugin, PRESET_KIND_PLUGIN, "/nowhere".data, "Half"));
    // A key is a whole name: not the start of one, nor one with more after it.
    expect(!load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, "Bright"));
    expect(!load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, "Half "));
    expect(!load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, ""));
    // FILE is never this plugin's kind, with or without a path.
    expect(!load_clap_preset(plugin, PRESET_KIND_FILE, null, "Half"));
    expect_equal(plugin.preset_errors, 7);
    expect_equal(plugin.presets_loaded, 0);
    expect_equal(plugin.rescans, 0);
    expect_equal(param_value(plugin, gain), 0.0);
}

clap_keeps_a_preset_through_state :: () {
    library := open_clap(plugin_path("tests/features/presets/Presets.clap"));
    defer close(*library);
    plugin := create_plugin(*library, library.plugins[0].id, 48000, 64);
    defer close(*plugin);
    expect(load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, "Quiet"));
    saved, ok := save_state(plugin);
    expect(ok);
    defer array_free(saved);
    other := create_plugin(*library, library.plugins[0].id, 48000, 64);
    defer close(*other);
    expect(load_state(other, saved));
    for plugin.params {
        a := param_value(plugin, it.id);
        b := param_value(other, it.id);
        expect(a == b, tprint("% is % and came back as %", it.name, a, b));
    }
    expect_equal(param_value(other, plugin.params[find_param(plugin, "Steps")].id), 16.0);
}

// The value `name` of the ramp preset has for trio `i`.
clap_many_parameters_load_whole :: () {
    library := open_clap(plugin_path("tests/features/presets/many/Many.clap"));
    expect_equal(library.plugins.count, 1);
    defer close(*library);
    plugin := create_plugin(*library, library.plugins[0].id, 48000, 64);
    defer close(*plugin);
    expect_equal(plugin.params.count, 450);
    expect(load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, "Ramp"));
    input := ones(16);
    left := NewArray(16, float,, temp);
    right := NewArray(16, float,, temp);
    expect(process(plugin, .[input, input], .[left, right]));
    for trio: 0..149 for part: 0..2 {
        p := plugin.params[trio * 3 + part];
        value := param_value(plugin, p.id);
        want := cast(float32) trio / 150;
        expect(value == want, tprint("%: % want %", p.name, value, want));
    }
    // Trio 0 of the ramp is 0, which the plugin's `a` scales by; "Quarter" gives 1/4 at once.
    expect_equal(left[15], 0.0);
    expect(load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, "Quarter"));
    expect(process(plugin, .[input, input], .[left, right]));
    expect_equal(left[0], 0.25);
}

// The selector, through the window system, as a user. Its pixels are at the top of this file.
clap_editor_checks :: () {
    if OS == .LINUX && !has_display() {
        expect(!running_in_ci(), "no X server in CI: the tests should run under xvfb-run");
        print("presets: skipped the CLAP editor, no X server (DISPLAY isn't set)\n");
        return;
    }
    #if OS == .LINUX resources_display();
    clap_selector_sends_gestures_and_tells_the_host();
    clap_host_load_interrupts_a_drag();
    clap_preset_from_the_editor_while_processing();
    clap_many_parameters_from_the_editor();
}

has_display :: () -> bool {
    #if OS == .LINUX {
        Posix :: #import "POSIX";
        return Posix.getenv("DISPLAY") != null;
    }
    return true;
}

running_in_ci :: () -> bool {
    #if OS != .WINDOWS {
        Posix :: #import "POSIX";
        return Posix.getenv("CI") != null;
    }
    return false;
}

press :: (plugin: Clap_Instance, x: int, y: int, ms: u64 = 1000) {
    send_mouse(plugin, .PRESS, x, y, ms);
    #if OS == .LINUX run_timers(plugin, 1, 0);
}
release :: (plugin: Clap_Instance, x: int, y: int, ms: u64 = 1001) {
    send_mouse(plugin, .RELEASE, x, y, ms);
    #if OS == .LINUX run_timers(plugin, 1, 0);
}

// Counts a host's events by the parameter's place in `plugin.params`.
Host_Heard :: struct {
    begins: [..] int;
    values: [..] int;
    ends: [..] int;
    last: [..] float64;
    out_of_order: int;
}

heard_for :: (plugin: Clap_Instance) -> Host_Heard {
    h: Host_Heard;
    h.begins.allocator, h.values.allocator, h.ends.allocator, h.last.allocator = temp, temp, temp, temp;
    array_resize(*h.begins, plugin.params.count);
    array_resize(*h.values, plugin.params.count);
    array_resize(*h.ends, plugin.params.count);
    array_resize(*h.last, plugin.params.count);
    return h;
}

// Adds what the plugin sent in its last call to `h`.
collect :: (h: *Host_Heard, plugin: Clap_Instance) {
    for plugin.received {
        index := -1;
        for p, i: plugin.params if p.id == it.param_id index = i;
        if index < 0 continue;
        if it.type == xx C.CLAP_EVENT.PARAM_GESTURE_BEGIN h.begins[index] += 1;
        if it.type == xx C.CLAP_EVENT.PARAM_GESTURE_END {
            h.ends[index] += 1;
            if h.ends[index] > h.begins[index] h.out_of_order += 1;
        }
        if it.type == xx C.CLAP_EVENT.PARAM_VALUE {
            h.values[index] += 1;
            h.last[index] = it.value;
            if h.begins[index] == h.ends[index] h.out_of_order += 1;
        }
    }
}

clap_selector_sends_gestures_and_tells_the_host :: () {
    library := open_clap(plugin_path("tests/features/presets/Presets.clap"));
    defer close(*library);
    plugin := create_plugin(*library, library.plugins[0].id, 48000, 64);
    defer close(*plugin);
    expect_equal(open_editor(plugin), "");
    defer close_editor(plugin);
    #if OS == .LINUX run_timers(plugin, 2);

    heard := heard_for(plugin);
    press(plugin, 400, 48);
    release(plugin, 400, 48);
    flush_params(plugin);
    collect(*heard, plugin);
    gain := find_param(plugin, "Gain");
    mode := find_param(plugin, "Mode");
    for plugin.params {
        want := ifx it_index == gain || it_index == mode then 1 else 0;
        expect(heard.begins[it_index] == want && heard.values[it_index] == want && heard.ends[it_index] == want,
            tprint("%: % begins, % values, % ends; want % of each", it.name, heard.begins[it_index], heard.values[it_index], heard.ends[it_index], want));
    }
    expect_equal(heard.out_of_order, 0);
    expect(below(abs(heard.last[gain] - -6.0206), 1.0e-5), tprint("% to the host", heard.last[gain]));
    expect_equal(heard.last[mode], 1.0);
    expect_equal(plugin.presets_loaded, 1);
    expect_equal(to_string(plugin.last_preset_key.data), "Half");
    expect(!plugin.last_preset_had_location);
    expect_equal(plugin.rescans, 0);        // the host heard each value, so it needn't look again

    // And it's heard: the first block after is at half.
    input := ones(16);
    left := NewArray(16, float,, temp);
    right := NewArray(16, float,, temp);
    expect(process(plugin, .[input, input], .[left, right]));
    expect(below(abs(left[0] - 0.5), 1.0e-5), tprint("%", left[0]));

    // The list, through the window: open it, take the fourth row (y 58 + 3 * 18 + 9 = 121), "Quiet".
    press(plugin, 200, 48, 2000);
    release(plugin, 200, 48, 2001);
    press(plugin, 200, 121, 3000);
    release(plugin, 200, 121, 3001);
    #if OS == .LINUX run_timers(plugin, 2, 0);
    expect_equal(to_string(plugin.last_preset_key.data), "Quiet");
    expect_equal(param_value(plugin, plugin.params[gain].id), -20.0);
    expect(process(plugin, .[input, input], .[left, right]));
    expect(below(abs(left[0] - 0.1), 1.0e-5), tprint("%", left[0]));
}

clap_host_load_interrupts_a_drag :: () {
    library := open_clap(plugin_path("tests/features/presets/Presets.clap"));
    defer close(*library);
    plugin := create_plugin(*library, library.plugins[0].id, 48000, 64);
    defer close(*plugin);
    expect_equal(open_editor(plugin), "");
    defer close_editor(plugin);
    #if OS == .LINUX run_timers(plugin, 2);

    heard := heard_for(plugin);
    gain := find_param(plugin, "Gain");
    id := plugin.params[gain].id;
    // Gain's knob: x 32 to 88, and y 68 + 14 to 138, under the selector.
    press(plugin, 60, 110);
    send_mouse(plugin, .MOVE, 60, 90, 1010);
    #if OS == .LINUX run_timers(plugin, 1, 0);
    flush_params(plugin);
    collect(*heard, plugin);
    expect_equal(heard.begins[gain], 1);
    expect_equal(heard.ends[gain], 0);
    expect(heard.values[gain] >= 1, "the drag should have reached the host");

    // The host loads a preset while the mouse is down.
    expect(load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, "Half"));
    expect(below(abs(param_value(plugin, id) - -6.0206), 1.0e-5));
    expect_equal(plugin.rescans, 1);
    #if OS == .LINUX run_timers(plugin, 2, 0);
    #if OS == .WINDOWS run_timers(plugin, 8, 10);
    #if OS == .MACOS run_timers(plugin, 8, 10);
    flush_params(plugin);
    collect(*heard, plugin);
    // Its gesture ends, with the preset's value: nothing hangs open in the host, and it doesn't hold the old drag's value.
    expect_equal(heard.ends[gain], heard.begins[gain]);
    expect(below(abs(heard.last[gain] - -6.0206), 1.0e-5), tprint("the host's last value is %", heard.last[gain]));

    // The rest of the drag does nothing. Release ends nothing more.
    send_mouse(plugin, .MOVE, 60, 40, 1020);
    #if OS == .LINUX run_timers(plugin, 1, 0);
    expect(below(abs(param_value(plugin, id) - -6.0206), 1.0e-5), tprint("the old drag overwrote the preset: %", param_value(plugin, id)));
    release(plugin, 60, 40, 1030);
    flush_params(plugin);
    collect(*heard, plugin);
    expect_equal(heard.ends[gain], heard.begins[gain]);
    expect_equal(heard.out_of_order, 0);
}

clap_preset_from_the_editor_while_processing :: () {
    library := open_clap(plugin_path("tests/features/presets/Presets.clap"));
    defer close(*library);
    plugin := create_plugin(*library, library.plugins[0].id, 48000, 64);
    defer close(*plugin);
    expect_equal(open_editor(plugin), "");
    defer close_editor(plugin);
    #if OS == .LINUX run_timers(plugin, 2);
    input := ones(16);
    left := NewArray(16, float,, temp);
    right := NewArray(16, float,, temp);
    expect(process(plugin, .[input, input], .[left, right]));
    heard := heard_for(plugin);
    press(plugin, 400, 48);
    release(plugin, 400, 48);
    // The host hears through process, as it does while playing, and the same block already plays the preset.
    expect(process(plugin, .[input, input], .[left, right]));
    collect(*heard, plugin);
    gain := find_param(plugin, "Gain");
    expect(heard.begins[gain] == 1 && heard.values[gain] == 1 && heard.ends[gain] == 1, tprint("% % %", heard.begins[gain], heard.values[gain], heard.ends[gain]));
    expect(below(abs(left[0] - 0.5), 1.0e-5), tprint("%", left[0]));
}

clap_many_parameters_from_the_editor :: () {
    library := open_clap(plugin_path("tests/features/presets/many/Many.clap"));
    defer close(*library);
    plugin := create_plugin(*library, library.plugins[0].id, 48000, 64);
    defer close(*plugin);
    expect_equal(open_editor(plugin), "");
    defer close_editor(plugin);
    #if OS == .LINUX run_timers(plugin, 2);

    // A host that takes few events a call: what doesn't fit stays for the next, and nothing's lost or unpaired. The next
    // button is at the right of a four-column editor's selector, as in Presets. Next from the defaults is the first preset.
    plugin.state.out_event_limit = 25;
    press(plugin, 400, 48);
    release(plugin, 400, 48);
    heard := heard_for(plugin);
    calls := 0;
    while calls < 1000 {
        calls += 1;
        plugin.state.out_events_taken = 0;
        flush_params(plugin);
        collect(*heard, plugin);
        if plugin.received.count < 25 break;
    }
    // 450 parameters of 3 events each, 25 a call.
    expect_equal(calls >= 54, true);
    for plugin.params {
        ok := heard.begins[it_index] == 1 && heard.values[it_index] == 1 && heard.ends[it_index] == 1 && heard.last[it_index] == 0.25;
        expect(ok, tprint("%: % begins, % values, % ends, last %", it.name, heard.begins[it_index], heard.values[it_index], heard.ends[it_index], heard.last[it_index]));
        if !ok break;
    }
    expect_equal(heard.out_of_order, 0);
    plugin.state.out_event_limit = 0;
}

// VST3's host list comes with its units, later. Its generic editor is the same one, and the same size.
vst3_has_the_editors_selector_and_no_list :: () {
    library, error := open_vst3(plugin_path("tests/features/presets/Presets.vst3"));
    defer close(*library);
    expect_equal(error, "");
    if error || !library.classes.count return;
    plugin, plugin_error := create_plugin(*library, library.classes[0].cid, 48000, 64);
    defer close(*plugin);
    expect_equal(plugin_error, "");
    if plugin_error return;
    c := plugin.controller;
    view := c.lpVtbl.createView(c, "editor".data);
    expect(view != null);
    if view {
        size: Vst3.ViewRect;
        expect_equal(view.lpVtbl.getSize(view, *size), Vst3.kResultOk);
        expect(size.right - size.left == 420, tprint("VST3 view %", size));
        view.lpVtbl.release(view);
    }
}

// A host reads these and sets the ports itself. What matters is in the text: tests/lv2 and CI's lv2_validate check its form.
lv2_lists_presets_in_its_turtle :: () {
    manifest := read_entire_file(plugin_path("tests/features/presets/Presets.lv2/manifest.ttl"),, temp);
    data := read_entire_file(plugin_path("tests/features/presets/Presets.lv2/Presets.ttl"),, temp);
    expect(contains(manifest, "#preset-Bright%20Band>\n    a pset:Preset ;"), manifest);
    expect(contains(data, "rdfs:label \"Bright Band\" ;\n    lv2:port [ lv2:symbol \"gain_db\" ; pset:value 0.0 ] ,\n        [ lv2:symbol \"mode\" ; pset:value 0.0 ] ,\n        [ lv2:symbol \"steps\" ; pset:value 9.0 ] ,\n        [ lv2:symbol \"bright\" ; pset:value 1.0 ] ,\n        [ lv2:symbol \"bands_0_level\" ; pset:value 0.25 ] ,\n        [ lv2:symbol \"bands_1_level\" ; pset:value 1.0 ] .\n"), data);
    expect(contains(data, "lv2:symbol \"gain_db\" ; pset:value -6.0205998"), "Half's gain");
    // Not the meter or the bypass.
    expect(!contains(data, "\"meter\" ; pset:value"));
    expect(!contains(data, "\"bypass\" ; pset:value"));
}

// tests/features/presets/names: each preset its own URI, whatever its name ("A B" and "A%20B" were one), its label as
// Turtle escapes it, and each value, default and range end reading back as the float CLAP gives (a fixed 9 places after
// the point turned 0.00012345678 into 0.000123457, another float). The URIs and labels are written out by hand from
// RFC 3986 and Turtle's string escapes. CI reads the same bundle with lilv (names/lilv_presets.py).
lv2_names_and_values_read_back_as_clap_has_them :: () {
    URIS :: string.["A%20B", "A%2520B", "Caf%C3%A9%20%E2%9C%93", "Quote%20%22x%22", "Back%5Cslash", "Hash%23tag", "Tab%09here", "New%0Aline", "a%2Fb"];
    LABELS :: string.["\"A B\"", "\"A%20B\"", "\"Café ✓\"", "\"Quote \\\"x\\\"\"", "\"Back\\\\slash\"", "\"Hash#tag\"", "\"Tab\\there\"", "\"New\\nline\"", "\"a/b\""];
    PLUGIN :: "urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.names";
    manifest := replace(read_entire_file(plugin_path("tests/features/presets/names/Names.lv2/manifest.ttl"),, temp), "\r\n", "\n",, temp);
    data := replace(read_entire_file(plugin_path("tests/features/presets/names/Names.lv2/Names.ttl"),, temp), "\r\n", "\n",, temp);
    expect_equal(count_of(manifest, "a pset:Preset"), URIS.count);
    expect_equal(count_of(data, "a pset:Preset"), URIS.count);

    library, error := open_clap(plugin_path("tests/features/presets/names/Names.clap"));
    expect_equal(error, "");
    if error return;
    defer close(*library);
    plugin := create_plugin(*library, library.plugins[0].id, 48000, 64);
    defer close(*plugin);
    expect_equal(plugin.params.count, 7);
    listing := list_clap_presets(*library);
    expect_equal(listing.presets.count, URIS.count);
    if listing.presets.count != URIS.count || plugin.params.count != 7 return;

    // The ports' defaults and ranges, in the order of CLAP's parameters.
    rest := data;
    for plugin.params {
        default, minimum, maximum: float64;
        rest, default = number_after(rest, "lv2:default ");
        rest, minimum = number_after(rest, "lv2:minimum ");
        rest, maximum = number_after(rest, "lv2:maximum ");
        expect_equal(cast(float32) default, cast(float32) it.default_value);
        expect_equal(cast(float32) minimum, cast(float32) it.min);
        expect_equal(cast(float32) maximum, cast(float32) it.max);
    }

    for URIS {
        uri := tprint("<%#preset-%>", PLUGIN, it);
        expect(contains(manifest, tprint("%\n    a pset:Preset ;", uri)), tprint("manifest.ttl has no %", uri));
        found := find_index_from_left(data, tprint("%\n    a pset:Preset ;\n    lv2:appliesTo <%> ;\n    rdfs:label % ;", uri, PLUGIN, LABELS[it_index]));
        // The label, as written, is the name CLAP lists.
        expect(found >= 0, tprint("Names.ttl has no % labelled %", uri, LABELS[it_index]));
        if found < 0 continue;
        name := listing.presets[it_index].name;
        expect(load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, name), name);
        block := slice(data, found, data.count - found);
        block = slice(block, 0, find_index_from_left(block, " .\n") + 1);
        for p: plugin.params {
            value: float64;
            block, value = number_after(block, "pset:value ");
            expect_equal(cast(float32) value, cast(float32) param_value(plugin, p.id), tprint("% in %", p.name, name));
        }
    }
}

// A float parameter's range is the floats its field can hold: Names' low_end (min=0.7, 0.6999999881 as a float) and
// third (max=0.33333334, 0.3333333433), with a preset at each end. A host reads each back at exactly the end CLAP
// advertises, within the range, and VST3 normalizes them to exactly 0 and 1. (LV2's ends, read as floats, are checked
// against CLAP's in lv2_names_and_values_read_back_as_clap_has_them, and with lilv in CI.)
float_range_ends_hold_in_every_format :: () {
    // 0.7 and 0.33333334 as floats; each field starts at its end, too. Written out, as a float32 constant converted to float64 may keep its literal's own value on the official compiler.
    MIN: float64 : 0.699999988079071044921875;
    MAX: float64 : 0.3333333432674407958984375;
    expect(below(MIN, 0.7) && above(MAX, 0.33333334), "both ends must be ones a float can't hold");

    clap, error := open_clap(plugin_path("tests/features/presets/names/Names.clap"));
    expect_equal(error, "");
    if error return;
    defer close(*clap);
    plugin := create_plugin(*clap, clap.plugins[0].id, 48000, 64);
    defer close(*plugin);
    low := plugin.params[find_param(plugin, "Low End")];
    third := plugin.params[find_param(plugin, "Third")];
    expect_equal(low.min, MIN);
    expect_equal(low.max, 1.0);
    expect_equal(third.max, MAX);
    // Their defaults are at those ends too.
    expect_equal(low.default_value, low.min);
    expect_equal(third.default_value, third.max);
    expect(load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, "Hash#tag"));    // the other ends
    expect_equal(param_value(plugin, low.id), 1.0);
    expect_equal(param_value(plugin, third.id), 0.0);

    expect(load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, "a/b"));
    expect_equal(param_value(plugin, low.id), low.min);
    at_min := save_state(plugin);
    expect(load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, "Back\\slash"));
    expect_equal(param_value(plugin, third.id), third.max);
    at_max := save_state(plugin);

    library, vst3_error := open_vst3(plugin_path("tests/features/presets/names/Names.vst3"));
    expect_equal(vst3_error, "");
    if vst3_error return;
    defer close(*library);
    vst3, create_error := create_plugin(*library, library.classes[0].cid, 48000, 64);
    expect_equal(create_error, "");
    if create_error return;
    defer close(*vst3);
    low_id := vst3.params[find_param(vst3, "Low End")].id;
    third_id := vst3.params[find_param(vst3, "Third")].id;
    expect_equal(vst3.params[find_param(vst3, "Low End")].default_normalized, 0.0);
    expect_equal(vst3.params[find_param(vst3, "Third")].default_normalized, 1.0);
    expect_equal(param_normalized(vst3, low_id), 0.0);
    expect_equal(param_normalized(vst3, third_id), 1.0);
    expect_equal(plain_to_normalized(vst3, low_id, MIN), 0.0);
    expect_equal(plain_to_normalized(vst3, third_id, MAX), 1.0);
    expect_equal(normalized_to_plain(vst3, low_id, 0), MIN);
    expect_equal(normalized_to_plain(vst3, third_id, 1), MAX);
    // The same states, as every format's are the same bytes: the controller says 0 and 1.
    expect(load_state(vst3, at_min));
    expect_equal(param_normalized(vst3, low_id), 0.0);
    expect(load_state(vst3, at_max));
    expect_equal(param_normalized(vst3, third_id), 1.0);
}

count_of :: (text: string, part: string) -> int {
    n := 0;
    at := find_index_from_left(text, part);
    while at >= 0 { n += 1; at = find_index_from_left(text, part, at + part.count); }
    return n;
}

// The number after the next `before` in `text`, and the text after it.
number_after :: (text: string, before: string) -> string, float64 {
    at := find_index_from_left(text, before);
    expect(at >= 0, tprint("no %", before));
    if at < 0 return "", 0;
    rest := slice(text, at + before.count, text.count - at - before.count);
    value, ok, after := string_to_float64(rest);
    expect(ok, tprint("% isn't followed by a number: %", before, slice(rest, 0, min(rest.count, 20))));
    return after, value;
}

// Parameter ids, what's said about them, and state bytes, for plugins with no presets, against what trunk's own builds
// said before presets came in. tests/golden/no_presets.txt was written by this same description run on trunk (c691d2b),
// one "# <plugin>" section each. Changed since: floats can be modulated (0x400 in CLAP's flags), and the synth has a cutoff. Run from the tests that build these plugins (PLUGIN_OWNERS in tests/clap.jai), as two
// builds of one plugin at once clash: run as a test of its own, building them too, the linker once couldn't find
// Synth's objects (verify_branch, both toolchains).
#scope_export
NO_PRESETS_PLUGINS :: string.["examples/gain/Gain", "examples/synth/Synth", "tests/features/Features", "tests/probe/Probe"];

a_plugin_with_no_presets_is_as_it_was :: (relative: string) {
    text := describe_plugin_with_no_presets(relative);
    golden := no_presets_golden();
    if golden_section(golden, relative) != text {
        actual := tprint("tests/golden/no_presets.%.actual.txt", path_filename(relative));
        write_entire_file(plugin_path(actual), text);
        expect(false, tprint("no_presets.txt differs for %: see %", relative, actual));
    }
    // Nor does its Turtle say anything of presets.
    expect(!contains(read_entire_file(plugin_path(tprint("%.lv2/manifest.ttl", relative)),, temp), "pset"), relative);
    // It offers nothing about presets.
    library, error := open_clap(plugin_path(tprint("%.clap", relative)));
    expect_equal(error, "");
    defer close(*library);
    _, found := list_clap_presets(*library);
    expect(!found, tprint("% has a preset-discovery factory", relative));
    _, found_compat := list_clap_presets(*library, C.CLAP_PRESET_DISCOVERY_FACTORY_ID_COMPAT);
    expect(!found_compat);
    plugin := create_plugin(*library, library.plugins[0].id, 48000, 64);
    defer close(*plugin);
    expect(plugin.plugin.get_extension(plugin.plugin, C.CLAP_EXT_PRESET_LOAD.data) == null, tprint("% has preset-load", relative));
    expect(plugin.plugin.get_extension(plugin.plugin, C.CLAP_EXT_PRESET_LOAD_COMPAT.data) == null);
    expect(!load_clap_preset(plugin, PRESET_KIND_PLUGIN, null, "Init"));
}

// The golden file has a section for each of NO_PRESETS_PLUGINS and nothing else, so none goes unchecked.
no_presets_golden_has_every_plugin :: () {
    headers: [..] string;
    headers.allocator = temp;
    for split(no_presets_golden(), "\n",, temp) if begins_with(it, "# ") array_add(*headers, slice(it, 2, it.count - 2));
    expect_equal(headers.count, NO_PRESETS_PLUGINS.count);
    if headers.count != NO_PRESETS_PLUGINS.count return;
    for NO_PRESETS_PLUGINS expect_equal(headers[it_index], it);
}
#scope_file

no_presets_golden :: () -> string {
    golden, ok := read_entire_file(plugin_path("tests/golden/no_presets.txt"), log_errors = false,, temp);
    expect(ok, "can't read tests/golden/no_presets.txt");
    return replace(golden, "\r\n", "\n",, temp);
}

// One plugin's section: its "# <relative>" line up to the next line starting "# ", or the end. "" if it has none.
golden_section :: (golden: string, relative: string) -> string {
    header := tprint("# %\n", relative);
    start := ifx begins_with(golden, header) then 0 else find_index_from_left(golden, tprint("\n%", header));
    if start < 0 return "";
    if start > 0 start += 1;
    rest := slice(golden, start + header.count, golden.count - start - header.count);
    end := find_index_from_left(rest, "\n# ");
    if end >= 0 rest = slice(rest, 0, end + 1);
    return tprint("%1%2", header, rest);
}

describe_plugin_with_no_presets :: (relative: string) -> string {
    b: String_Builder;
    b.allocator = temp;
    hex :: (b: *String_Builder, bytes: [] u8) {
        for bytes print_to_builder(b, "%", formatInt(it, base = 16, minimum_digits = 2));
        append(b, "\n");
    }
    {
        print_to_builder(*b, "# %\n", relative);
        {
            library, error := open_clap(plugin_path(tprint("%.clap", relative)));
            assert(error == "", "%", error);
            defer close(*library);
            plugin := create_plugin(*library, library.plugins[0].id, 48000, 64);
            defer close(*plugin);
            print_to_builder(*b, "clap % parameters\n", plugin.params.count);
            for plugin.params print_to_builder(*b, "% % % % % %\n", formatInt(it.id, base = 16), it.name, it.min, it.max, it.default_value, formatInt(it.flags, base = 16));
            saved := save_state(plugin);
            print_to_builder(*b, "clap state ");
            hex(*b, saved);
            array_free(saved);
        }
        {
            library, error := open_vst3(plugin_path(tprint("%.vst3", relative)));
            assert(error == "", "%", error);
            defer close(*library);
            plugin, plugin_error := create_plugin(*library, library.classes[0].cid, 48000, 64);
            assert(plugin_error == "", "%", plugin_error);
            defer close(*plugin);
            print_to_builder(*b, "vst3 % parameters\n", plugin.params.count);
            total: u64;
            for plugin.params total = (total * 31 + it.id) & 0xFFFF_FFFF_FFFF;
            print_to_builder(*b, "vst3 ids hash %\n", total);
            saved := save_state(plugin);
            print_to_builder(*b, "vst3 state ");
            hex(*b, saved);
            array_free(saved);
        }
    }
    return builder_to_string(*b,, temp);
}

#scope_export
#if OS == .MACOS {
// Run from the gain's test, in tests/clap.jai.
au_plugins_with_no_presets_have_no_list :: () {
    unit, error := open_au(plugin_path("examples/gain/Gain.component"), 48000, 64);
    expect_equal(error, "");
    if error return;
    defer close(*unit);
    list, status := factory_presets(unit);
    expect_equal(status, -10879);     // kAudioUnitErr_InvalidProperty
    expect_equal(list.count, 0);
    // The state's bytes, as ever: tests/au.jai has them written out.
    number, name := present_preset(unit);
    expect_equal(number, -1);
    expect_equal(name, "Untitled");
}
}
#scope_file

#if OS == .MACOS {

// Whether AudioComponentRegister worked in this process, or the test fell back to a copy installed in
// ~/Library/Audio/Plug-Ins/Components: printed, and added to .build/au-registration.txt, which CI shows, since a passing
// test's output isn't.
say_how_the_unit_was_found :: (unit: Au_Instance, name: string) {
    line := tprint("%: %\n", name, ifx unit.registered_here then "registered in this process (AudioComponentRegister)" else "AudioComponentRegister failed, so the installed copy was tested");
    print("%", line);
    make_directory_if_it_does_not_exist(plugin_path(".build"));
    path := plugin_path(".build/au-registration.txt");
    before := read_entire_file(path, log_errors = false,, temp);
    write_entire_file(path, join(before, line,, temp));
}

au_checks :: () {
    au_lists_and_loads_presets();
    au_many_parameters_load_whole();
    au_editor_interrupted_by_a_preset();
}

au_lists_and_loads_presets :: () {
    unit, error := open_au(plugin_path("tests/features/presets/Presets.component"), 48000, 64);
    expect_equal(error, "");
    if error return;
    say_how_the_unit_was_found(unit, "Presets.component");
    defer close(*unit);
    list, status := factory_presets(unit);
    expect_equal(status, 0);
    expect_equal(list.count, 4);
    if list.count != 4 return;
    NAMES :: string.["Init", "Half", "Bright Band", "Quiet"];
    for list {
        expect_equal(it.number, cast(s32) it_index);
        expect_equal(it.name, NAMES[it_index]);
    }
    number, name := present_preset(unit);
    expect_equal(number, -1);
    expect_equal(name, "Untitled");

    gain := unit.params[find_param(unit, "Gain")].id;
    input := ones(16);
    left := NewArray(16, float,, temp);
    right := NewArray(16, float,, temp);
    expect_equal(set_present_preset(unit, 1), 0);
    number, name = present_preset(unit);
    expect_equal(number, 1);
    expect_equal(name, "Half");
    expect_equal(class_info_name(unit), "Half");
    value := param_value(unit, gain);
    expect(below(abs(value - -6.0206), 1.0e-4), tprint("%", value));
    expect_equal(process(unit, .[input, input], .[left, right]), 0);
    expect(below(abs(left[0] - 0.5), 1.0e-5), tprint("the first sample after the preset: %", left[0]));

    // Out of range: refused, and nothing moves.
    kAudioUnitErr_InvalidPropertyValue :: -10851;
    expect_equal(set_present_preset(unit, 4), kAudioUnitErr_InvalidPropertyValue);
    number, name = present_preset(unit);
    expect_equal(number, 1);

    // Saved and reloaded, it's the same values, and it's no factory preset number any more.
    saved := save_state(unit);
    defer array_free(saved);
    expect_equal(set_present_preset(unit, 3), 0);
    expect_equal(param_value(unit, unit.params[find_param(unit, "Steps")].id), 16.0);
    expect_equal(load_state(unit, saved), 0);
    expect(below(abs(param_value(unit, gain) - -6.0206), 1.0e-4));
}

au_many_parameters_load_whole :: () {
    unit, error := open_au(plugin_path("tests/features/presets/many/Many.component"), 48000, 64);
    expect_equal(error, "");
    if error return;
    say_how_the_unit_was_found(unit, "Many.component");
    defer close(*unit);
    expect_equal(unit.params.count, 450);
    expect_equal(set_present_preset(unit, 2), 0);
    for trio: 0..149 for part: 0..2 {
        value := param_value(unit, unit.params[trio * 3 + part].id);
        want := cast(float32) trio / 150;
        expect(value == want, tprint("trio % part %: % want %", trio, part, value, want));
    }
}

au_editor_interrupted_by_a_preset :: () {
    unit, error := open_au(plugin_path("tests/features/presets/Presets.component"), 48000, 64);
    expect_equal(error, "");
    if error return;
    say_how_the_unit_was_found(unit, "Presets.component");
    defer close(*unit);
    editor, editor_error := open_au_editor(unit);
    defer close(*editor);
    expect_equal(editor_error, "");
    if editor_error return;
    gain := unit.params[find_param(unit, "Gain")].id;
    // Gain's knob, and a drag.
    send_mouse(editor, .PRESS, 60, 110, 1000);
    send_mouse(editor, .MOVE, 60, 90, 1010);
    expect(param_value(unit, gain) != 0.0, "the drag should have moved it");
    expect_equal(set_present_preset(unit, 1), 0);
    send_mouse(editor, .MOVE, 60, 40, 1020);
    send_mouse(editor, .RELEASE, 60, 40, 1030);
    value := param_value(unit, gain);
    expect(below(abs(value - -6.0206), 1.0e-4), tprint("the old drag overwrote the preset: %", value));

    // The editor's own selector: next is "Bright Band", and the host's present preset follows.
    send_mouse(editor, .PRESS, 400, 48, 2000);
    send_mouse(editor, .RELEASE, 400, 48, 2001);
    number, name := present_preset(unit);
    expect_equal(number, 2);
    expect_equal(name, "Bright Band");
    expect_equal(param_value(unit, unit.params[find_param(unit, "Steps")].id), 9.0);
}

}
