// A host's modulation in the core, with no format in between: an offset that's added to what `process` and the `event` hook see, and to nothing
// else. Through CLAP it's tested with the gain (tests/clap.jai) and, by note, with the synth (tests/examples.jai).
#import "Basic";
#import "Math";
#import "String";
#import "Extensions/Testing";
#import "audio-plugin";
#import "audio-plugin/gui";

// Puts its parameters' fields out as sound, and remembers what its hook was told.
Modulated :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.modulated", name = "Modulated", vendor = "jai-libs", audio_inputs = 0, audio_outputs = 2, note_input = true};
    level: float = 0.5;     @Param(min=0,max=1)
    cutoff: float64 = 1000; @Param(min=20,max=20000,scale=log,per_voice)
    fixed: float = 0.5;     @Param(min=0,max=1,no_modulation)
    manual: float = 0.5;    @Param(min=0,max=1,no_automation)
    steps: s32 = 3;         @Param(min=0,max=10)
    on := true;             @Param
    told: [64] Plugin_Event;
    told_count: int;
    resets: int;
    level_at_reset: float;
    level_at_activate: float;

    process :: (using m: *Modulated, b: *Process_Block) {
        for i: 0..b.frames - 1 { b.outputs[0][i] = level; b.outputs[1][i] = cast(float) cutoff; }
    }
    event :: (using m: *Modulated, e: *Plugin_Event) {
        if told_count < told.count { told[told_count] = e.*; told_count += 1; }
    }
    activate :: (using m: *Modulated, rate: float64, frames: int) { level_at_activate = level; }
    reset :: (using m: *Modulated) { resets += 1; level_at_reset = level; }
}
LEVEL :: 0; CUTOFF :: 1; FIXED :: 2; MANUAL :: 3; STEPS :: 4; ON :: 5;

Run :: struct { left: [64] float; right: [64] float; }

// One block of 64 samples with these events.
run_block :: (instance: *Plugin_Instance, events: [] Plugin_Event) -> Run {
    r: Run;
    outputs := (*float).[r.left.data, r.right.data];
    with_audio_context(instance, #code {
        runner := begin_block(instance, 64, .[], outputs);
        for * events { advance(*runner, it.time); deliver(*runner, it); }
        finish_block(*runner);
    });
    return r;
}

all_notes :: Plugin_Note.{-1, -1, -1, -1, 0};
mod :: (index: s32, amount: float64, time: s32 = 0, note := all_notes) -> Plugin_Event { return .{kind = .PARAM_MOD, param_index = index, value = amount, time = time, note = note}; }
set_value :: (index: s32, value: float64, time: s32 = 0) -> Plugin_Event { return .{kind = .PARAM, param_index = index, value = value, time = time}; }

open_modulated :: (class: *Plugin_Class) -> *Plugin_Instance, *Modulated {
    instance := create_instance(class);
    activate(instance, 48000, 64);
    return instance, cast(*Modulated) instance.user;
}

which_parameters_can_be_modulated :: (t: *Test) {
    class := make_plugin_class(Modulated);
    M :: Param_Flags.MODULATABLE;
    for Param_Flags.[M, M | .PER_VOICE, 0, 0, 0, 0] expect(class.params[it_index].flags & (M | .PER_VOICE) == it, tprint("%: %", class.params[it_index].field, class.params[it_index].flags));
    // At run time a plugin says it itself, and the core takes it away where it can't be.
    extra := Param_Info.[
        .{id = 1, name = "Float", kind = .FLOAT32, max = 1, flags = .AUTOMATABLE | .MODULATABLE},
        .{id = 2, name = "Int", kind = .INT, size = 4, signed = true, max = 1, flags = .AUTOMATABLE | .MODULATABLE | .PER_VOICE},
        .{id = 3, name = "Meter", kind = .FLOAT32, max = 1, flags = .READ_ONLY | .MODULATABLE},
        .{id = 4, name = "Plain", kind = .FLOAT32, max = 1, flags = .AUTOMATABLE | .PER_VOICE},
    ];
    joined := join_runtime_params(.[], extra, 64, "test");
    for bool.[true, false, false, false] expect(((joined[it_index].flags & M) != 0) == it && !(joined[it_index].flags & .PER_VOICE), tprint("%: %", joined[it_index].name, joined[it_index].flags));
    // Per voice needs a hook and notes, and there's a most.
    note := Plugin_Info.{name = "t", note_input = true};
    per_voice :: (count: int, info: Plugin_Info, has_event: bool) -> int {
        params := NewArray(count, Param_Info,, temp);
        for * params { it.name = "P"; it.flags = .MODULATABLE | .PER_VOICE; }
        limit_per_voice(params, info, has_event);
        n := 0;
        for params { if it.flags & .PER_VOICE n += 1; expect((it.flags & .MODULATABLE) != 0); }
        return n;
    }
    expect_equal(per_voice(3, note, true), 3);
    expect_equal(per_voice(3, note, false), 0);
    expect_equal(per_voice(3, .{name = "t"}, true), 0);
    expect_equal(per_voice(20, note, true), MAX_VOICE_OFFSETS);
} @test

an_offset_is_added_at_its_sample_and_to_nothing_else :: (t: *Test) {
    class := make_plugin_class(Modulated);
    instance, m := open_modulated(*class);
    defer destroy_instance(instance);
    before: [..] u8;
    before.allocator = temp;
    save_state(instance, *before);

    r := run_block(instance, .[mod(LEVEL, 0.25, 10), set_value(LEVEL, 0.125, 20), mod(LEVEL, -0.0625, 30), set_value(LEVEL, 0.5, 40), mod(LEVEL, 0, 50)]);
    for i: 0..63 {
        want := ifx i < 10 then 0.5 else ifx i < 20 then 0.75 else ifx i < 30 then 0.375 else ifx i < 40 then 0.0625 else ifx i < 50 then 0.4375 else 0.5;
        if !expect(r.left[i] == want, tprint("sample % is %, want %", i, r.left[i], want)) break;       // no NaN: the numbers above
    }
    // The hook is told of the value with the offset, each time, and never of an offset for all.
    wants := float64.[0.75, 0.375, 0.0625, 0.4375, 0.5];
    require(m.told_count == wants.count, tprint("told % times", m.told_count));
    for wants expect(m.told[it_index].kind == .PARAM && m.told[it_index].param_index == LEVEL && m.told[it_index].value == it, tprint("told %", m.told[it_index]));       // no NaN: the numbers above

    // While it's there: the value, the state and what an editor sets know nothing of it.
    run_block(instance, .[mod(LEVEL, 0.25), mod(CUTOFF, 500)]);
    expect(param_value(instance, LEVEL) == 0.5 && param_offset(instance, LEVEL) == 0.25, tprint("% %", param_value(instance, LEVEL), param_offset(instance, LEVEL)));
    during: [..] u8;
    during.allocator = temp;
    save_state(instance, *during);
    expect(cast(string) during == cast(string) before, "the state changed");
    request_param(instance, LEVEL, 0.375);
    expect_equal(param_value(instance, LEVEL), 0.375);
    r = run_block(instance, .[]);
    expect(r.left[0] == 0.625 && r.right[0] == 1500, tprint("% %", r.left[0], r.right[0]));
    expect_equal(m.told[m.told_count - 1].value, 0.625);
    // A state that's loaded while a host modulates: its values, and the offset still on top.
    expect_equal(load_state(instance, before), "");
    r = run_block(instance, .[]);
    expect(r.left[0] == 0.75 && param_value(instance, LEVEL) == 0.5, tprint("% %", r.left[0], param_value(instance, LEVEL)));
} @test

// What an editor has asked for and the audio thread hasn't taken yet isn't taken early by an offset that arrives in between.
an_offset_doesnt_hurry_a_request :: (t: *Test) {
    class := make_plugin_class(Modulated);
    instance, _ := open_modulated(*class);
    defer destroy_instance(instance);
    begin_request_batch(instance);
    request_param(instance, LEVEL, 0.125);
    r := run_block(instance, .[mod(LEVEL, 0.25)]);
    expect(r.left[0] == 0.75, tprint("%: half of a preset is heard", r.left[0]));
    end_request_batch(instance);
    r = run_block(instance, .[]);
    expect_equal(r.left[0], 0.375);
} @test

offsets_that_arent_usable :: (t: *Test) {
    class := make_plugin_class(Modulated);
    instance, m := open_modulated(*class);
    defer destroy_instance(instance);
    zero := 0.0;
    inf := 1 / zero;
    nan := zero / zero;
    Case :: struct { amount: float64; want: float; }
    for Case.[.{0.25, 0.75}, .{nan, 0.75}, .{-nan, 0.75}, .{inf, 1}, .{nan, 1}, .{-inf, 0}, .{1.0e300, 1}, .{-1.0e300, 0}, .{0.6, 1}, .{-0.6, 0}, .{0, 0.5}] {
        r := run_block(instance, .[mod(LEVEL, it.amount)]);
        expect_equal(r.left[63], it.want, tprint("after %", it.amount));
        expect(is_number(param_offset(instance, LEVEL)), tprint("an offset of % is kept", param_offset(instance, LEVEL)));
    }
    // After an infinite one the value still moves as it should: the offset is as large as the range.
    run_block(instance, .[mod(LEVEL, inf), set_value(LEVEL, 0)]);
    expect_equal(run_block(instance, .[]).left[0], 1.0);
    run_block(instance, .[mod(LEVEL, 0)]);
    expect_equal(run_block(instance, .[]).left[0], 0.0);
    // Parameters that can't be modulated, and ones that aren't there, hear nothing.
    told := m.told_count;
    for s32.[FIXED, MANUAL, STEPS, ON, -1, 6, 1000] run_block(instance, .[mod(it, 0.25)]);
    expect(m.fixed == 0.5 && m.manual == 0.5 && m.steps == 3 && m.on && m.told_count == told, tprint("% % % %, told % times", m.fixed, m.manual, m.steps, m.on, m.told_count - told));
    // A parameter that isn't per voice has one offset, whatever notes the event names.
    run_block(instance, .[mod(LEVEL, 0.25, note = .{5, 0, 0, 60, 0})]);
    expect(m.level == 0.25 && m.told[m.told_count - 1].kind == .PARAM, tprint("%", m.level));
} @test

a_stop_takes_offsets_away_and_a_reset_doesnt :: (t: *Test) {
    class := make_plugin_class(Modulated);
    instance, m := open_modulated(*class);
    defer destroy_instance(instance);
    run_block(instance, .[mod(LEVEL, 0.25)]);
    told := m.told_count;
    with_audio_context(instance, #code { reset(instance); });
    expect(m.resets == 1 && m.level_at_reset == 0.75, tprint("the plugin's reset sees %", m.level_at_reset));
    expect(run_block(instance, .[]).left[0] == 0.75 && m.told_count == told, "a reset changed the offset");

    deactivate(instance);
    expect(m.level == 0.5 && param_value(instance, LEVEL) == 0.5 && param_offset(instance, LEVEL) == 0, tprint("stopped: %", m.level));
    activate(instance, 48000, 64);
    expect(m.level_at_activate == 0.5, tprint("activate sees %", m.level_at_activate));
    expect_equal(run_block(instance, .[]).left[0], 0.5);
} @test

an_offset_for_notes_goes_to_the_hook :: (t: *Test) {
    class := make_plugin_class(Modulated);
    instance, m := open_modulated(*class);
    defer destroy_instance(instance);
    zero := 0.0;
    notes := Plugin_Note.[.{7, -1, -1, -1, 0}, .{-1, 0, 3, -1, 0}, .{-1, -1, 3, -1, 0}, .{-1, -1, -1, 60, 0}, .{0, 0, 0, 0, 0}];
    for notes {
        told := m.told_count;
        r := run_block(instance, .[mod(CUTOFF, 100, 5, it)]);
        expect(m.told_count == told + 1, tprint("%: told % times", it, m.told_count - told));
        e := m.told[told];
        expect(e.kind == .PARAM_MOD && e.param_index == CUTOFF && e.value == 100, tprint("told %", e));
        expect(e.note.note_id == it.note_id && e.note.port == it.port && e.note.channel == it.channel && e.note.key == it.key, tprint("% became %", it, e.note));
        expect(r.right[63] == 1000 && param_offset(instance, CUTOFF) == 0, tprint("an offset for % moved the field to %", it, r.right[63]));
    }
    // Every note of port 0 is every note: the plugin has no other port. So notes that start later have it too.
    r := run_block(instance, .[mod(CUTOFF, 100, 0, .{-1, 0, -1, -1, 0})]);
    expect(r.right[0] == 1100 && m.told[m.told_count - 1].kind == .PARAM, tprint("all of port 0: %, and the hook was told %", r.right[0], m.told[m.told_count - 1]));
    run_block(instance, .[mod(CUTOFF, 0)]);
    told := m.told_count;
    run_block(instance, .[mod(CUTOFF, zero / zero, 0, notes[0])]);
    expect_equal(m.told_count, told);
    run_block(instance, .[mod(CUTOFF, 1 / zero, 0, notes[0])]);
    expect(is_number(m.told[m.told_count - 1].value), "an infinite offset reached the plugin");
} @test

a_voices_value :: (t: *Test) {
    class := make_plugin_class(Modulated);
    instance, _ := open_modulated(*class);
    defer destroy_instance(instance);
    block := Process_Block.{instance = instance, sample_rate = 48000};
    own, none: Voice_Modulation;
    value :: (block: *Process_Block, m: *Voice_Modulation) -> float64 { return voice_value(block, m, "cutoff"); }
    expect(value(*block, *own) == 1000 && voice_value(*block, *own, CUTOFF) == 1000, "with no offset it's the value");
    run_block(instance, .[mod(CUTOFF, 500)]);
    expect_equal(value(*block, *own), 1500.0);
    e := mod(CUTOFF, 200, note = .{1, 0, 0, 60, 0});
    set_voice_offset(*own, *e);
    expect(value(*block, *own) == 1200 && value(*block, *none) == 1500, tprint("% %", value(*block, *own), value(*block, *none)));
    e.value = 0;        // none of its own any more, and still not the one for all
    set_voice_offset(*own, *e);
    expect_equal(value(*block, *own), 1000.0);
    run_block(instance, .[set_value(CUTOFF, 3000)]);
    expect(value(*block, *own) == 3000 && value(*block, *none) == 3500, tprint("% %", value(*block, *own), value(*block, *none)));
    for float64.[-3000, 19980] {
        e.value = it;
        set_voice_offset(*own, *e);
        expect_equal(value(*block, *own), ifx it < 0 then 20.0 else 20000.0);
    }
    expect_equal(own.count, 1);
    // Each parameter has its own place, as many as there are, and no more.
    many: Voice_Modulation;
    for 0..MAX_VOICE_OFFSETS + 3 { e = mod(cast(s32) it, it * 0.5); set_voice_offset(*many, *e); }
    expect_equal(cast(int) many.count, MAX_VOICE_OFFSETS);
    for 0..MAX_VOICE_OFFSETS - 1 expect(many.param_index[it] == it && many.offset[it] == it * 0.5);
    expect_equal(voice_value(*block, *own, "no such field"), 0.0);
} @test

// The editor: the knob's pointer and text stay at the value, and an arc outside goes from there to where the offset has it.
an_editor_shows_where_a_parameter_is :: (t: *Test) {
    use_configuration(copy_string(temp_dir(t),, temp));
    class := make_plugin_class(Modulated);
    instance, _ := open_modulated(*class);
    defer destroy_instance(instance);
    host := Editor_Host.{instance, (d: *void, i: int) {}, (d: *void, i: int, v: float64) { request_param(cast(*Plugin_Instance) d, i, v); }, (d: *void, i: int) {}, (d: *void, i: int) -> float64 { return param_value(cast(*Plugin_Instance) d, i); }};
    e := create_editor(instance, host);
    defer destroy_editor(e);
    render(e);
    plain := copy_canvas(e.canvas);
    marks :: (e: *Editor) -> int { n := 0; for e.canvas.pixels if it == e.ui.theme.modulation n += 1; return n; }
    expect(marks(e) == 0 && !values_changed(e), "a mark with no modulation");
    run_block(instance, .[mod(LEVEL, 0.25)]);
    expect(values_changed(e), "the editor doesn't notice");
    render(e);
    up := marks(e);
    expect(up > 20 && !values_changed(e), tprint("% pixels of the mark", up));
    expect(modulated_value(*e.ui, "level") == 0.75 && e.ui.host.value(instance, LEVEL) == 0.5, tprint("%", modulated_value(*e.ui, "level")));
    // Only the mark is new: every other pixel is as before but for its smooth edge.
    changed := 0;
    for e.canvas.pixels if it != plain[it_index] changed += 1;
    expect(changed >= up && changed < up * 5, tprint("% pixels changed, % of them the mark", changed, up));
    run_block(instance, .[mod(LEVEL, -0.5)]);
    render(e);
    expect(marks(e) > up * 3 / 2, tprint("% pixels for twice the way, and % for once", marks(e), up));
    run_block(instance, .[mod(LEVEL, 0)]);
    expect(values_changed(e), "the editor doesn't notice that it's gone");
    render(e);
    same := true;
    for e.canvas.pixels if it != plain[it_index] same = false;
    expect(same, "something of the mark stays");
} @test

#scope_file

copy_canvas :: (c: Canvas) -> [] Color { return array_copy(c.pixels,, temp); }
