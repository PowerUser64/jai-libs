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
    transports: [8] FC.Plugin_Transport;
    calls: int;
    side: float;
    connected: bool;
    note: [32] u8;
    note_count: int;
    loaded_version: u32;
    hook_beats: [8] float64;
    hook_count: int;
    write_peak: float;
    writes_peak: bool;

    setup :: (using h: *Hooked) { setups += 1; }
    teardown :: (using h: *Hooked) { if teardowns teardowns.* += 1; }
    event :: (using h: *Hooked, e: *FC.Plugin_Event, block: *FC.Process_Block) {
        if e.kind == .PARAM && heard_count < heard.count { heard[heard_count] = gain; heard_count += 1; }
        if hook_count < hook_beats.count { hook_beats[hook_count] = block.transport.beats; hook_count += 1; }
    }
    process :: (using h: *Hooked, block: *FC.Process_Block) {
        if calls < transports.count transports[calls] = block.transport;
        calls += 1;
        connected = block.sidechain_connected;
        if block.sidechain.count && block.frames side = block.sidechain[0][block.frames - 1];
        peak = ifx writes_peak then write_peak else cast(float) calls;
    }
    save_state :: (using h: *Hooked, out: *[..] u8) { array_add(out, ..array_view(note, 0, note_count)); }
    load_state :: (using h: *Hooked, bytes: [] u8, version: u32) -> error: string {
        if bytes.count && bytes[0] == #char "!" return "refused";
        memcpy(note.data, bytes.data, bytes.count);
        note_count = bytes.count;
        loaded_version = version;
        return "";
    }
    migrate_state :: (version: u32, saved: *FC.Plugin_Saved_State) {
        drive, found := FC.saved_value(saved, "drive");
        if found FC.set_saved_value(saved, "gain", drive / 25);
    }
}

run_block :: (instance: *FC.Plugin_Instance, frames := 16, sidechain: [] *float = .[], transport: FC.Plugin_Transport = .{}, events: [] FC.Plugin_Event = .[]) {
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
    n := class.params.count - 1;    // the readonly one isn't saved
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

    // Cut short, or saying more than there is: refused, as a format 1 state would be. One byte too many as well.
    expect(FC.load_state(other, array_view(bytes, 0, bytes.count - 1)) != "");
    expect(FC.load_state(other, array_view(bytes, 0, 16 + 12 * n + 2)) != "");
    longer: [..] u8;
    longer.allocator = temp;
    array_add(*longer, ..bytes);
    array_add(*longer, 0);
    expect(FC.load_state(other, longer) != "", "a state with a byte left over");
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
    // Not in the state: six of the seven parameters, and no extra bytes, are 16 + 6 x 12 + 4 bytes.
    expect_equal(bytes[12], 6);
    expect_equal(bytes.count, 92);
    run_block(instance);    // it's now 2
    expect_equal(FC.load_state(instance, bytes), "");
    expect(FC.param_value(instance, peak) == 2, "loading a state leaves it where the plugin put it");
} @test

// A plugin's bad meter, or one bad value in a state, must not cost someone their saved session.
a_nan_in_a_meter_doesnt_stop_a_state_loading :: (t: *Test) {
    class := FC.make_plugin_class(Hooked);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    FC.activate(instance, 48000, 64);
    h := cast(*Hooked) instance.user;
    peak := -1;
    for class.params if it.field == "peak" peak = it_index;

    zero: float = 0;
    h.writes_peak = true;
    h.write_peak = zero / zero;
    FC.request_param(instance, 0, 3);
    run_block(instance);
    v := FC.param_value(instance, peak);
    expect(v == 0, tprint("a NaN meter shows %, and its default is 0", v));
    // Out of its range, it shows the range's end: the max is 4.
    h.write_peak = 9;
    run_block(instance);
    expect(FC.param_value(instance, peak) == 4);
    h.write_peak = zero / zero;
    run_block(instance);

    bytes: [..] u8;
    bytes.allocator = temp;
    FC.save_state(instance, *bytes);
    FC.request_param(instance, 0, 1);
    expect_equal(FC.load_state(instance, bytes), "");
    expect(FC.param_value(instance, 0) == 3, "the gain came back");
} @test

one_bad_value_costs_only_itself :: (t: *Test) {
    class := FC.make_plugin_class(Hooked);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    FC.request_param(instance, 0, 3);
    FC.request_param(instance, 1, 0.5);
    FC.request_param(instance, 2, 0.75);
    good: [..] u8;
    good.allocator = temp;
    FC.save_state(instance, *good);
    // The three values are at 20, 32 and 44: bytes by hand, for a NaN (0x7FF8...) in the gain and +infinity (0x7FF0...)
    // in `fine`; bands_0_level stays good. A -infinity in the next (0xFFF0...).
    put_double :: (b: [] u8, at: int, top: u8, next: u8) { for 0..5 b[at + it] = 0; b[at + 6] = next; b[at + 7] = top; }
    put_double(good, 20, 0x7F, 0xF8);
    put_double(good, 32, 0x7F, 0xF0);
    put_double(good, 56, 0xFF, 0xF0);
    FC.request_param(instance, 2, 0.1);
    expect_equal(FC.load_state(instance, good), "");
    expect(FC.param_value(instance, 0) == 1, tprint("gain: its default, 1, and is %", FC.param_value(instance, 0)));
    expect(FC.param_value(instance, 1) == -1, tprint("fine: its default, -1, and is %", FC.param_value(instance, 1)));
    expect(FC.param_value(instance, 2) == 0.75, tprint("the good one: 0.75, and is %", FC.param_value(instance, 2)));
    expect(FC.param_value(instance, 3) == 1, "bands[0].on keeps its default, 1, for a -infinity");

    // From a host's route, a NaN is no change (the gain is 1 here), and an infinity is the range's end.
    nan := 0.0; nan = nan / nan;
    inf := 1.0e308; inf *= 10;
    FC.request_param(instance, 0, nan);
    expect(FC.param_value(instance, 0) == 1);
    FC.request_param(instance, 0, inf);
    expect(FC.param_value(instance, 0) == 4);
    FC.request_param(instance, 0, -inf);
    expect(FC.param_value(instance, 0) == 0);
} @test

// ---- A host's NaN. On the official compiler an ordered comparison with a NaN handed on as a value is true, so `expect(x < 1)`
// would pass for one. These compare bits, which is right on both compilers.

NOT_NUMBERS :: u64.[0x7FF8_0000_0000_0000, 0xFFF8_0000_0000_0000, 0x7FF0_0000_0000_0000, 0xFFF0_0000_0000_0000];     // NaN, -NaN, infinity, -infinity

// The `i`th of NOT_NUMBERS, made at run time.
not_a_number :: (i := 0) -> float64 { bits := NOT_NUMBERS[i]; return (cast(*float64) *bits).*; }

same_bits :: (a: float64, b: float64) -> bool {
    x, y := a, b;
    return (cast(*u64) *x).* == (cast(*u64) *y).*;
}

what_counts_as_a_number :: (t: *Test) {
    for 0..NOT_NUMBERS.count - 1 {
        expect(!FC.is_number(not_a_number(it)), tprint("%", it));
        expect(!FC.is_sample_rate(not_a_number(it)), tprint("%", it));
    }
    for float64.[0, -1, 48000, 1.0e308, -1.0e308, 1.0e-320] expect(FC.is_number(it), tprint("%", it));
    for float64.[1, 8000, 48000, 768000, 1.0e7] expect(FC.is_sample_rate(it), tprint("%", it));
    for float64.[0, -48000, 2.0e-320, 0.99, 1.1e7, 1.7e308] expect(!FC.is_sample_rate(it), tprint("%", it));
    for float64.[0, 2.0e-320, 120, 999, 1.0e5] expect(FC.is_tempo(it), tprint("%", it));
    for float64.[-1, 1.1e5, 1.7e308, -1.7e308] expect(!FC.is_tempo(it), tprint("%", it));
    for 0..NOT_NUMBERS.count - 1 expect(!FC.is_tempo(not_a_number(it)), tprint("%", it));
} @test

// The points of an Audio Unit's ramp: its ends are the host's, whatever the other one is.
a_ramp_keeps_the_end_that_is_a_number :: (t: *Test) {
    param := FC.Param_Info.{min = -60, max = 20, default_value = 0};
    value :: (param: FC.Param_Info, start: float64, end: float64, fraction: float64, want: float64, loc := #caller_location) {
        got := FC.ramp_value(param, start, end, fraction);
        expect(same_bits(got, want), tprint("% to %, at %: %, want %", start, end, fraction, got, want), loc = loc);
    }
    value(param, -10, 10, 0, -10);
    value(param, -10, 10, 1, 10);
    value(param, -10, 10, 0.25, -5);
    // An ordinary ramp whose end is missed if the float32 ends are subtracted as float32.
    start: float32 = -29.969976;
    end: float32 = 6.423691;
    rounded := end - start;
    expect(!(start + rounded == end), "these ends show nothing: float32 gets there too");
    value(param, start, end, 1, end);
    value(param, 100, 0, 0.5, 50);              // beyond the range: the ramp keeps its slope, and is clamped later
    inf, minus_inf := not_a_number(2), not_a_number(3);
    value(param, inf, -20, 0, inf);
    value(param, inf, -20, 0.5, 0);             // from 20
    value(param, inf, -20, 1, -20);
    value(param, minus_inf, 20, 0.75, 0);       // from -60
    value(param, 0, inf, 0, 0);
    value(param, 0, inf, 0.5, 10);
    value(param, 0, minus_inf, 0.5, -30);
    value(param, minus_inf, inf, 0.5, -20);
    for 0..1 {
        nan := not_a_number(it);
        value(param, nan, -20, 1, -20);
        value(param, -20, nan, 0, -20);
        between := FC.ramp_value(param, nan, -20, 0.5);
        expect(!(between == between), "a NaN at the start gives a value on the way");
        between = FC.ramp_value(param, -20, nan, 0.5);
        expect(!(between == between), "a NaN at the end gives a value on the way");
    }
} @test

a_nan_fails_the_tests_own_comparisons :: (t: *Test) {
    zero: float64 = 0;
    nan := zero / zero;
    expect(!below(nan, 1) && !below(1, nan) && !above(nan, 1) && !above(1, nan));
    expect(below(1, 2) && !below(2, 2) && above(2, 1) && !above(2, 2));
    expect(!equals(nan, nan) && !equals(nan, 0) && !equals(0, nan) && equals(2, 2) && !equals(1, 2));
    expect(worse(1.0, 2.0) == 2 && worse(2.0, 1.0) == 2);
    // A NaN stays, whatever comes after it.
    worst := worse(worse(zero, nan), 1);
    expect(!(worst == worst));
} @test

Event_Log :: struct {
    INFO :: FC.Plugin_Info.{id = "org.jai-libs.test.event-log", name = "Event Log", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 1};
    gain: float64 = 1;      @Param(min=0,max=4)
    events: [8] FC.Plugin_Event;
    count: int;
    event :: (using l: *Event_Log, e: *FC.Plugin_Event) { if count < events.count { events[count] = e.*; count += 1; } }
    process :: (l: *Event_Log, block: *FC.Process_Block) {}
}

the_event_hook_never_sees_a_nan :: (t: *Test) {
    class := FC.make_plugin_class(Event_Log);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    FC.activate(instance, 48000, 64);
    l := cast(*Event_Log) instance.user;
    for 0..NOT_NUMBERS.count - 1 {
        x := not_a_number(it);
        l.count = 0;
        l.gain = 2;
        on  := FC.Plugin_Event.{kind = .NOTE_ON, note = .{key = 60, velocity = x}};
        off := FC.Plugin_Event.{kind = .NOTE_OFF, note = .{key = 60, velocity = x}};
        bad := FC.Plugin_Event.{kind = .NOTE_EXPRESSION, expression = .PRESSURE, note = .{key = 60}, value = x};
        good := FC.Plugin_Event.{kind = .NOTE_EXPRESSION, expression = .PRESSURE, note = .{key = 60}, value = 0.25};
        param := FC.Plugin_Event.{kind = .PARAM, param_index = 0, value = x};
        run_block(instance, events = .[on, bad, good, param, off]);
        // All but the bad expression, and the parameter if it's a NaN: then its value stays. An infinity is the range's end.
        is_nan := it < 2;
        expect_equal(l.count, ifx is_nan then 3 else 4);
        expect(l.events[0].kind == .NOTE_ON && same_bits(l.events[0].note.velocity, 0), tprint("%", l.events[0]));
        expect(l.events[1].kind == .NOTE_EXPRESSION && same_bits(l.events[1].value, 0.25), tprint("%", l.events[1]));
        wanted := float64.[2, 2, 4, 0];
        if !is_nan expect(l.events[2].kind == .PARAM && same_bits(l.events[2].value, wanted[it]), tprint("%", l.events[2]));
        expect(same_bits(l.gain, wanted[it]), tprint("gain %", l.gain));
        last := l.events[l.count - 1];
        expect(last.kind == .NOTE_OFF && same_bits(last.note.velocity, 0), tprint("%", last));
        // From the main thread too.
        FC.request_param(instance, 0, 3);
        FC.request_param(instance, 0, x);
        wanted[0] = 3; wanted[1] = 3;
        expect(same_bits(FC.param_value(instance, 0), wanted[it]), tprint("requested: %", FC.param_value(instance, 0)));
        run_block(instance);
        expect(same_bits(l.gain, wanted[it]), tprint("gain % after a request", l.gain));
    }
    // Finite, but outside what events.jai says: the range's end.
    for float64.[1.0e300, -1.0e300] {
        high := it_index == 0;
        l.count = 0;
        run_block(instance, events = .[.{kind = .NOTE_ON, note = .{key = 60, velocity = it}}]);
        expect(same_bits(l.events[0].note.velocity, ifx high then 1.0 else 0.0), tprint("%", l.events[0].note.velocity));
        LOWS  :: float64.[0, 0, -120, 0, 0, 0, 0];
        HIGHS :: float64.[4, 1, 120, 1, 1, 1, 1];
        for i: 0..6 {
            l.count = 0;
            run_block(instance, events = .[.{kind = .NOTE_EXPRESSION, expression = cast(FC.Note_Expression) i, note = .{key = 60}, value = it}]);
            expect(l.count == 1 && same_bits(l.events[0].value, ifx high then HIGHS[i] else LOWS[i]), tprint("% %", cast(FC.Note_Expression) i, l.events[0].value));
        }
    }
    l.count = 0;
    run_block(instance, events = .[.{kind = .NOTE_EXPRESSION, expression = .TUNING, note = .{key = 60}, value = -7.5}]);
    expect(same_bits(l.events[0].value, -7.5));
    // What's a number is left as it is.
    l.count = 0;
    run_block(instance, events = .[.{kind = .NOTE_ON, note = .{key = 60, velocity = 0.75}}]);
    expect(same_bits(l.events[0].note.velocity, 0.75));
} @test

Delayed :: struct {
    INFO :: FC.Plugin_Info.{id = "org.jai-libs.test.delayed", name = "Delayed", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 1};
    gain: float = 1;        @Param(min=0,max=2)
    process :: (p: *Delayed, block: *FC.Process_Block) {}
    latency :: (p: *Delayed, sample_rate: float64) -> int { return ifx sample_rate == 48000 then 480 else 7; }
}

// A host may ask for the latency before it activates.
no_latency_is_worked_out_for_an_unusable_rate :: (t: *Test) {
    class := FC.make_plugin_class(Delayed);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    expect_equal(FC.plugin_latency(instance, 48000), 480);
    for 0..NOT_NUMBERS.count - 1 expect_equal(FC.plugin_latency(instance, not_a_number(it)), 0);
    for float64.[0, -48000, 2.0e-320, 1.7e308] expect_equal(FC.plugin_latency(instance, it), 0);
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

// ---- Plugin_Transport, moving with the stretches the block is split into, and a sidechain.

the_transport_moves_with_the_stretches :: (t: *Test) {
    class := FC.make_plugin_class(Hooked);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    FC.activate(instance, 48000, 64);
    h := cast(*Hooked) instance.user;

    transport := FC.Plugin_Transport.{known = true, playing = true, has_tempo = true, has_beats = true, tempo = 120, beats = 8, seconds = 4};
    event := FC.Plugin_Event.{kind = .PARAM, param_index = 0, value = 1, time = 16};
    run_block(instance, 64, transport = transport, events = .[event]);
    expect_equal(h.calls, 2);
    expect(h.transports[0].beats == 8);
    expect(below(abs(h.transports[1].beats - (8 + 1.0 / 1500)), 1.0e-12), tprint("% at sample 16", h.transports[1].beats));
    expect(below(abs(h.transports[1].seconds - (4 + 16.0 / 48000)), 1.0e-12));
    expect(h.transports[1].known && h.transports[1].tempo == 120);

    // The hook is told where the event is, too: a note at 16, then one at 48, 1/500 of a beat in.
    h.hook_count = 0;
    h.calls = 0;
    FC.reset(instance);
    note16 := FC.Plugin_Event.{kind = .NOTE_ON, time = 16};
    note48 := FC.Plugin_Event.{kind = .NOTE_ON, time = 48};
    run_block(instance, 64, transport = transport, events = .[note16, note48]);
    expect_equal(h.hook_count, 2);
    expect(below(abs(h.hook_beats[0] - (8 + 1.0 / 1500)), 1.0e-12), tprint("% at sample 16", h.hook_beats[0]));
    expect(below(abs(h.hook_beats[1] - (8 + 1.0 / 500)), 1.0e-12), tprint("% at sample 48", h.hook_beats[1]));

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
    expect(FC.beat_at(*block, 24000) == 8, "stopped, every sample is at the same beat");
    block.transport.playing = true;
    expect(below(abs(FC.beat_at(*block, 24000) - 9), 1.0e-12));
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

bad_program_says :: (path: string, message: string) {
    root := tprint("%..", #filepath);
    result, out, err := run_command("jaic", path, "-import_dir", "..", "-import_dir", "../../bindings", working_directory = root, capture_and_return_output = true,, temp);
    expect(result.exit_code != 0, tprint("% must not compile", path));
    expect(contains(tprint("%1%2", out, err), message), tprint("the message was:\n%\n%", out, err));
}

fields_with_notes_inside_need_a_group_note :: (t: *Test) {
    bad_program_says("tests/features/bad_nested/bad.jai", "field inner has @Param fields inside it");
} @test

a_sidechain_needs_a_main_input_and_a_sensible_count :: (t: *Test) {
    bad_program_says("tests/features/bad_nested/no_main.jai", "has a sidechain with no main audio input");
    bad_program_says("tests/features/bad_nested/too_many.jai", "has 40 sidechain channels; 0 to 32 are allowed");
} @test

a_run_time_readonly_parameter_isnt_automatable :: (t: *Test) {
    extra := FC.Param_Info.[.{id = 5, name = "Meter", kind = .FLOAT32, min = 0, max = 1, offset = 0, flags = .READ_ONLY | .AUTOMATABLE}];
    fixed: [] FC.Param_Info;
    joined := FC.join_runtime_params(fixed, extra, 64, "test");
    expect_equal(joined.count, 1);
    expect((joined[0].flags & .READ_ONLY) != 0);
    expect(!(joined[0].flags & .AUTOMATABLE));
} @test

// A latency proc asked at activation decides, whatever report_latency said before it.
Moving_Latency :: struct {
    INFO :: FC.Plugin_Info.{id = "org.jai-libs.test.moving", name = "Moving", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 1};
    samples: int = 10;
    latency :: (m: *Moving_Latency, sample_rate: float64) -> int { return m.samples; }
    process :: (m: *Moving_Latency, block: *FC.Process_Block) { FC.report_latency(block, 100); }
}

No_Latency :: struct {
    INFO :: FC.Plugin_Info.{id = "org.jai-libs.test.nolatency", name = "None", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 1};
    process :: (m: *No_Latency, block: *FC.Process_Block) { FC.report_latency(block, 77); }
}

activation_asks_the_latency_afresh :: (t: *Test) {
    class := FC.make_plugin_class(Moving_Latency);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    FC.activate(instance, 48000, 64);
    expect_equal(FC.plugin_latency(instance, 48000), 10);
    run_block(instance);
    expect_equal(FC.plugin_latency(instance, 48000), 100);
    expect(FC.latency_changed(instance));
    (cast(*Moving_Latency) instance.user).samples = 50;
    FC.deactivate(instance);
    FC.activate(instance, 48000, 64);
    expect_equal(FC.plugin_latency(instance, 48000), 50);
    expect(!FC.latency_changed(instance));
} @test

report_latency_does_nothing_with_no_latency_procedure :: (t: *Test) {
    class := FC.make_plugin_class(No_Latency);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    FC.activate(instance, 48000, 64);
    run_block(instance);
    expect(!FC.latency_changed(instance));
    expect_equal(FC.plugin_latency(instance, 48000), 0);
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
    expect(ok && v == 0, "doesn't read back as zero");
    expect(same_bits(v, 0), "reads back as negative zero");
} @test

// ---- The editor: passes that keep coming, a group's headings, and controls of the plugin's own.

Scope :: struct {
    INFO :: FC.Plugin_Info.{id = "org.jai-libs.test.scope", name = "Scope", vendor = "jai-libs"};
    gain: float = 1; @Param(min=0,max=2)
    meter: float = 0; @Param(readonly)
    animating: bool;
    passes: int;
    EDITOR_SIZE :: int.[100, 50];
    process :: (s: *Scope, block: *FC.Process_Block) {}
    editor :: (s: *Scope, ui: *Ui) {
        s.passes += 1;
        clear(ui.canvas, ui.theme.background);
        if s.animating request_redraw(ui);
        if ui.pressed && mouse_in(ui, 10, 10, 20, 20) set_param(ui, "gain", 2);
        if ui.pressed && mouse_in(ui, 60, 10, 20, 20) set_param(ui, "meter", 1);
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
    on_meter := Ui_Event.{kind = .PRESS, x = 65, y = 15, time_ms = 2000};
    render(e, *on_meter);
    expect_equal(log.begins, 0);    // nobody edits a readonly parameter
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

the_editors_size_is_in_the_state :: (t: *Test) {
    class := FC.make_plugin_class(Resizing);
    instance := FC.create_instance(*class);
    defer FC.destroy_instance(instance);
    log: Edit_Log;
    e := create_editor(instance, edit_log_host(*log));
    defer destroy_editor(e);
    set_editor_size(e, 500, 300);
    bytes: [..] u8;
    bytes.allocator = temp;
    FC.save_state(instance, *bytes);
    // One parameter, no extra bytes, and the size: 16 + 12 + 4 + 8, format 2, 500 and 300 little-endian at 32 and 36.
    expect_equal(bytes.count, 40);
    expect_equal(bytes[4], 2);
    expect(bytes[32] == 0xF4 && bytes[33] == 1 && bytes[36] == 44 && bytes[37] == 1, "500 is 0x1F4, and 300 is 0x12C");

    // Another instance opens at it.
    other := FC.create_instance(*class);
    defer FC.destroy_instance(other);
    expect_equal(FC.load_state(other, bytes), "");
    opened := create_editor(other, edit_log_host(*log));
    defer destroy_editor(opened);
    expect(opened.width == 500 && opened.height == 300, tprint("% %", opened.width, opened.height));

    // An open editor follows, at its next pass, and asks the host.
    set_editor_size(opened, 400, 200);
    resized = 0;
    opened.resized = (d: *void) { resized += 1; };
    expect_equal(FC.load_state(other, bytes), "");
    expect(values_changed(opened), "so that a pass comes");
    render(opened);
    expect(opened.width == 500 && opened.canvas.width == 500 && resized == 1, tprint("% % %", opened.width, opened.canvas.width, resized));

    // A saved size outside the limits, by hand: the nearest it can have.
    copy := array_copy(bytes,, temp);
    copy[32] = 0xFF; copy[33] = 0xFF;
    expect_equal(FC.load_state(other, copy), "");
    render(opened);
    expect_equal(opened.width, 600);

    // Older states: format 2 without the field, and format 1, both load and leave the size alone.
    older := array_view(bytes, 0, 32);
    format_1 := array_copy(array_view(bytes, 0, 28),, temp);
    format_1[4] = 1;
    set_editor_size(opened, 400, 200);
    expect_equal(FC.load_state(other, older), "");
    expect_equal(FC.load_state(other, format_1), "");
    render(opened);
    expect(opened.width == 400 && opened.height == 200);
    // And 0 is the plugin's own size.
    copy[32] = 0; copy[33] = 0; copy[36] = 0; copy[37] = 0;
    expect_equal(FC.load_state(other, copy), "");
    render(opened);
    expect(opened.width == 300 && opened.height == 200, tprint("% %", opened.width, opened.height));
} @test
resized: int;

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
    build("tests/features/build.jai", "tests/features/Features.clap");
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
    building_test = t.name;
    keep_an_x_connection();
    clap_path, vst3_path, lv2_path := feature_paths();
    features_in_clap(clap_path);
    features_in_vst3(vst3_path);
    features_in_lv2(lv2_path);
    #if OS == .MACOS au_features_checks(au_beside(clap_path));      // tests/au.jai
    a_plugin_with_no_presets_is_as_it_was("tests/features/Features");   // tests/presets.jai, here as this test builds it
} @test

// Xvfb resets when its last client leaves and refuses connections meanwhile, so an editor closing could fail the next
// one to open (linux-arm64, run 48463360348). One connection kept open for the whole test stops that, as in
// tests/gui_clap.jai. The server may be resetting now, after another test's last client, so this waits up to 2 seconds
// for it; with none by then, the test goes on and opening an editor fails.
keep_an_x_connection :: () {
    #if OS == .LINUX {
        Posix :: #import "POSIX";
        if !Posix.getenv("DISPLAY") return;
        for 1..100 {
            if resources_display() return;
            sleep_milliseconds(20);
        }
    }
}

// Every edit of a preset over 104 parameters arrives, in pairs. 256 used to be the most, for all gestures at once.
a_burst_of_any_size_reaches_a_clap_host_whole :: (t: *Test) {
    building_test = t.name;
    keep_an_x_connection();
    root := tprint("%..", #filepath);
    build("tests/features/storm/build.jai", "tests/features/storm/Storm.clap");
    library, error := open_clap(tprint("%/tests/features/storm/Storm.clap", root));
    expect(!error, error);
    defer close(*library);
    plugin := create_plugin(*library, library.plugins[0].id, 48000, 256);
    defer close(*plugin);
    expect_equal(plugin.params.count, 104);
    expect_equal(open_editor(plugin), "");
    defer close_editor(plugin);
    #if OS == .LINUX run_timers(plugin, 2);

    input: [64] float;
    left, right: [64] float;
    begins, values, ends: [104] int;
    last: [104] float64;
    for 1..3 {
        expect(process(plugin, .[input, input], .[left, right]));
        for plugin.received {
            index := -1;
            for p, i: plugin.params if p.id == it.param_id index = i;
            if index < 0 continue;
            if it.type == xx C.CLAP_EVENT.PARAM_GESTURE_BEGIN begins[index] += 1;
            if it.type == xx C.CLAP_EVENT.PARAM_GESTURE_END ends[index] += 1;
            if it.type == xx C.CLAP_EVENT.PARAM_VALUE { values[index] += 1; last[index] = it.value; }
        }
    }
    // The plugin's editor sets each parameter to 0.25 four times over: the latest value, in one pair, for each.
    for 0..103 {
        expect(begins[it] == 1 && ends[it] == 1 && values[it] == 1, tprint("parameter %: % begins, % values, % ends", it, begins[it], values[it], ends[it]));
        expect(last[it] == 0.25, tprint("parameter %: %", it, last[it]));
    }
} @test

a_parameter_in_the_midi_range_stops_the_factory :: (t: *Test) {
    building_test = t.name;
    root := tprint("%..", #filepath);
    build("tests/features/clash/build.jai", "tests/features/clash/Clash.vst3");
    library, error := open_vst3(tprint("%/tests/features/clash/Clash.vst3", root));
    defer close(*library);
    expect(error != "", "a parameter with the id of a mapped controller must not load");
} @test

resizing_in_the_formats :: (t: *Test) {
    building_test = t.name;
    keep_an_x_connection();
    root := tprint("%..", #filepath);
    build("tests/features/resizing/build.jai", "tests/features/resizing/Resizing.clap");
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
        // A size it can't have: false, and it stays. What adjust_size gives, it takes.
        expect(!g.set_size(plugin.plugin, 5000, 5000), "set_size can't take 5000");
        expect(g.get_size(plugin.plugin, *w, *h));
        expect(w == 400 && h == 250, tprint("stayed at % %", w, h));
        w, h = 5000, 5000;
        expect(g.adjust_size(plugin.plugin, *w, *h));
        expect(g.set_size(plugin.plugin, w, h));
        expect(g.set_size(plugin.plugin, 400, 250));
        #if OS == .LINUX {
            ww, wh := x_window_size(plugin.editor.display, plugin.editor.child);
            expect(ww == 400 && wh == 250, tprint("the window is % %", ww, wh));
        }
        // At scale 2, sizes are pixels and the limits logical: 600 x 400 is the most, at 1200 x 800. (macOS ignores it.)
        #if OS != .MACOS {
            expect(g.set_scale(plugin.plugin, 2));
            for 0..NOT_NUMBERS.count - 1 expect(!g.set_scale(plugin.plugin, not_a_number(it)), tprint("took a scale of %", not_a_number(it)));
            w, h = 5000, 5000;
            expect(g.adjust_size(plugin.plugin, *w, *h));
            expect(w == 1200 && h == 800, tprint("adjusted at scale 2 to % %", w, h));
            expect(g.set_size(plugin.plugin, 800, 500));
            expect(g.get_size(plugin.plugin, *w, *h));
            expect(w == 800 && h == 500, tprint("set at scale 2 to % %", w, h));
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
        // At scale 2, in pixels: 500 x 400 is 250 x 200, within the limits, and 5000 stops at 600, which is 1200.
        #if OS != .MACOS {
            scale: *Vst3.IPlugViewContentScaleSupport;
            view.lpVtbl.queryInterface(view, *Vst3.IPlugViewContentScaleSupport_iid, cast(**void) *scale);
            expect_equal(scale.lpVtbl.setContentScaleFactor(scale, 2), Vst3.kResultOk);
            for 0..NOT_NUMBERS.count - 1 expect_equal(scale.lpVtbl.setContentScaleFactor(scale, cast(float32) not_a_number(it)), Vst3.kInvalidArgument);
            rect = .{0, 0, 500, 400};
            expect_equal(view.lpVtbl.checkSizeConstraint(view, *rect), Vst3.kResultTrue);
            expect(rect.right == 500 && rect.bottom == 400, tprint("at scale 2 %", rect));
            rect = .{0, 0, 5000, 400};
            expect_equal(view.lpVtbl.checkSizeConstraint(view, *rect), Vst3.kResultTrue);
            expect(rect.right == 1200, tprint("at scale 2 %", rect));
            scale.lpVtbl.setContentScaleFactor(scale, 1);
            scale.lpVtbl.release(scale);
        }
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
            // A size it can't have: the nearest, and it says so.
            rect = .{0, 0, 5000, 320};
            expect_equal(view.lpVtbl.onSize(view, *rect), Vst3.kResultFalse);
            rect = .{0, 0, 450, 320};
            expect_equal(view.lpVtbl.onSize(view, *rect), Vst3.kResultOk);
            // At scale 2, the host's onSize is in pixels.
            scaler: *Vst3.IPlugViewContentScaleSupport;
            view.lpVtbl.queryInterface(view, *Vst3.IPlugViewContentScaleSupport_iid, cast(**void) *scaler);
            scaler.lpVtbl.setContentScaleFactor(scaler, 2);
            rect = .{0, 0, 1000, 640};
            expect_equal(view.lpVtbl.onSize(view, *rect), Vst3.kResultOk);
            ww, wh = x_window_size(window.display, child);
            expect(ww == 1000 && wh == 640, tprint("at scale 2 the window is % %", ww, wh));
            scaler.lpVtbl.setContentScaleFactor(scaler, 1);
            scaler.lpVtbl.release(scaler);
            rect = .{0, 0, 450, 320};
            view.lpVtbl.onSize(view, *rect);
            size: Vst3.ViewRect;
            view.lpVtbl.getSize(view, *size);
            expect(size.right == 450 && size.bottom == 320, tprint("getSize %", size));
        }
    }
    #if OS == .MACOS au_resizing_checks(tprint("%/tests/features/resizing/Resizing.component", root));     // tests/au.jai
} @test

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
    expect(below(abs(right[4] - 12.65), 1.0e-5), tprint("beat_at %", right[4]));
    expect(right[5] == 12 && right[6] == 16, tprint("bar start %, loop end %", right[5], right[6]));
    set_param(plugin, show_id, 0);
    expect(process(plugin, .[input, input], .[left, right]));

    // readonly parameters aren't listed for a CLAP host: CLAP's get_value must be the current value, and clap-validator
    // fails one that moves with nobody asking. Thirteen, less the five readonly ones.
    expect_equal(plugin.params.count, 8);
    for plugin.params expect(it.name != "Peak" && (it.flags & cast(u32) C.CLAP_PARAM.IS_READONLY) == 0, it.name);
    _, peak_ok := param_value(plugin, 0xB71F9B12);     // FNV-1a of "peak", from Python
    expect(!peak_ok, "get_value refuses an id it doesn't list");

    // A change of transport within a block, from its own sample: with Show at 2, output 1 shows each stretch's beats.
    set_param(plugin, show_id, 2);
    plain := Host_Transport.{playing = true, tempo = 120, beats = 0, numerator = 4, denominator = 4};
    moved := Host_Transport.{playing = true, tempo = 120, beats = 100, numerator = 4, denominator = 4};
    set_transport(plugin, plain);
    send_transport(plugin, moved, 30);
    send_note(plugin, 60, 0.5, time = 45);
    expect(process(plugin, .[input, input], .[left, right]));
    expect(right[0] == 0, tprint("before it %", right[0]));
    expect(right[30] == 100, tprint("at its sample %", right[30]));
    // 15 samples at 120 bpm and 48 kHz are 15 / 24000 of a beat.
    expect(below(abs(right[45] - (100 + 15.0 / 24000)), 1.0e-4), tprint("15 samples on %", right[45]));
    set_param(plugin, show_id, 0);
    set_transport(plugin, feature_transport);
    expect(process(plugin, .[input, input], .[left, right]));

    // A tempo that isn't a number is no tempo, and beat_at stays at the block's beat; a note's velocity becomes 0.
    for 0..NOT_NUMBERS.count - 1 {
        bad := feature_transport;
        bad.tempo = not_a_number(it);
        set_transport(plugin, bad);
        set_param(plugin, show_id, 1);
        send_note(plugin, 60, not_a_number(it), time = 30);
        expect(process(plugin, .[input, input], .[left, right]));
        expect(same_bits(right[0], 12.5) && same_bits(right[1], 0) && same_bits(right[4], 12.5), tprint("beats %, tempo %, beat_at %", right[0], right[1], right[4]));
        expect_equal(plugin.received.count, 1);
        expect(plugin.received[0].key == 67 && same_bits(plugin.received[0].velocity, 0), tprint("%", plugin.received[0]));
        // Nor does it start at such a rate.
        refused, refusal := create_plugin(*library, library.plugins[0].id, not_a_number(it), 256);
        close(*refused);
        expect(contains(refusal, "failed to activate"), tprint("a sample rate of %: \"%\"", not_a_number(it), refusal));
    }
    // Nor a denormal rate, or a tempo that would make the beats infinite, though they're numbers.
    {
        refused, refusal := create_plugin(*library, library.plugins[0].id, 2.0e-320, 256);
        close(*refused);
        expect(contains(refusal, "failed to activate"), refusal);
        fast := feature_transport;
        fast.tempo = 1.7e308;
        set_transport(plugin, fast);
        expect(process(plugin, .[input, input], .[left, right]));
        expect(same_bits(right[0], 12.5) && same_bits(right[1], 0) && same_bits(right[4], 12.5), tprint("beats %, tempo %, beat_at %", right[0], right[1], right[4]));
    }
    // A NaN for the gain leaves it at 2 and an input of 0.5 at 1.
    set_param(plugin, gain_id, 2);
    expect(process(plugin, .[input, input], .[left, right]));
    set_param(plugin, gain_id, not_a_number());
    expect(process(plugin, .[input, input], .[left, right]));
    expect(same_bits(left[0], 1) && same_bits(left[63], 1), tprint("% and %", left[0], left[63]));
    kept := param_value(plugin, gain_id);
    expect(same_bits(kept, 2), tprint("the host reads %", kept));
    set_param(plugin, show_id, 0);
    set_transport(plugin, feature_transport);
    expect(process(plugin, .[input, input], .[left, right]));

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
    expect_equal(plugin.latency_changes, 1);     // told, while activating
    expect_equal(plugin.latency_changes_elsewhere, 0);
    expect(process(plugin, .[input, input], .[left, right]));
    expect_equal(plugin.restart_requests, 1);

    // A restart with no new latency says nothing; and a second change asks again.
    restart(plugin);
    expect_equal(plugin.latency_changes, 1);
    set_param(plugin, find_named(plugin.params, "Lookahead"), 200);
    expect(process(plugin, .[input, input], .[left, right]));
    expect_equal(plugin.restart_requests, 2);
    restart(plugin);
    expect_equal(plugin.latency_changes, 2);

    // A drag across several process calls is one gesture, with each value between. The Gain knob's first, at (32, 56).
    expect_equal(open_editor(plugin), "");
    drag_events :: (plugin: Clap_Instance, id: u32, begins: *int, values: *int, ends: *int) {
        for plugin.received if it.param_id == id {
            if it.type == xx C.CLAP_EVENT.PARAM_GESTURE_BEGIN begins.* += 1;
            if it.type == xx C.CLAP_EVENT.PARAM_VALUE values.* += 1;
            if it.type == xx C.CLAP_EVENT.PARAM_GESTURE_END ends.* += 1;
        }
    }
    begins, values, ends := 0;
    y := 84;
    send_mouse(plugin, .PRESS, 60, y, 5000);
    for 1..3 {
        y -= 5;
        send_mouse(plugin, .MOVE, 60, y, 5000);
        #if OS == .LINUX run_timers(plugin, 1);
        expect(process(plugin, .[input, input], .[left, right]));
        drag_events(plugin, gain_id, *begins, *values, *ends);
    }
    send_mouse(plugin, .RELEASE, 60, y, 5000);
    #if OS == .LINUX run_timers(plugin, 1);
    expect(process(plugin, .[input, input], .[left, right]));
    drag_events(plugin, gain_id, *begins, *values, *ends);
    expect(begins == 1 && ends == 1 && values == 3, tprint("% begins, % values, % ends", begins, values, ends));
    close_editor(plugin);
    set_param(plugin, gain_id, 1);
    set_param(plugin, find_named(plugin.params, "Lookahead"), 16);
    expect(process(plugin, .[input, input], .[left, right]));
    restart(plugin);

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
    expect(below(abs(plain(plugin, "Beats") - 12.5), 1.0e-9), tprint("beats %", plain(plugin, "Beats")));
    expect(below(abs(plain(plugin, "Tempo") - 90), 1.0e-9));
    expect(below(abs(plain(plugin, "Numerator") - 6), 1.0e-9));
    expect(plain(plugin, "Playing") == 1);
    expect(below(abs(plain(plugin, "Peak") - 0.5), 1.0e-9), "and what the plugin wrote to a readonly parameter shows");
    show := find_named(plugin.params, "Show");
    set_param(plugin, show, plain_to_normalized(plugin, show, 1));
    expect(process(plugin, .[input, input], .[left, right]));
    expect(right[0] == 12.5 && right[1] == 90 && right[3] == 1 && right[5] == 12 && right[6] == 16, tprint("% % % % %", right[0], right[1], right[3], right[5], right[6]));
    // With the bar and the cycle marked as not valid, their fields aren't read, whatever they hold.
    unmarked := feature_transport;
    unmarked.no_bar = true;
    unmarked.no_cycle = true;
    set_transport(plugin, unmarked);
    expect(process(plugin, .[input, input], .[left, right]));
    expect(right[5] == 0 && right[6] == 0, tprint("bar % and loop end %", right[5], right[6]));
    set_transport(plugin, feature_transport);
    set_param(plugin, show, 0);
    expect(process(plugin, .[input, input], .[left, right]));

    // Each time that isn't a number counts as not given, and the others stay: beats, tempo, beat_at, bar start, loop end.
    set_param(plugin, show, plain_to_normalized(plugin, show, 1));
    for 0..NOT_NUMBERS.count - 1 {
        x := not_a_number(it);
        for field: 0..4 {
            bad := feature_transport;
            wanted := float64.[12.5, 90, 12, 16];
            if field == {
                case 0; bad.beats = x;      wanted[0] = 0;
                case 1; bad.tempo = x;      wanted[1] = 0;
                case 2; bad.bar_start = x;  wanted[2] = 0;
                case 3; bad.loop_start = x; wanted[3] = 0;
                case 4; bad.loop_end = x;   wanted[3] = 0;
            }
            set_transport(plugin, bad);
            expect(process(plugin, .[input, input], .[left, right]));
            expect(same_bits(right[0], wanted[0]) && same_bits(right[1], wanted[1]) && same_bits(right[5], wanted[2]) && same_bits(right[6], wanted[3]),
                tprint("field % as %: % % % %", field, x, right[0], right[1], right[5], right[6]));
        }
        refused, refusal := create_plugin(*library, library.classes[0].cid, x, 256);
        close(*refused);
        expect(contains(refusal, "setupProcessing failed"), tprint("a sample rate of %: \"%\"", x, refusal));
    }
    // The context has a sample rate of its own, which only the seconds come from.
    set_transport(plugin, feature_transport);
    expect(process(plugin, .[input, input], .[left, right]));
    expect(below(abs(right[7] - feature_transport.seconds), 1.0e-4), tprint("seconds %", right[7]));
    for float64.[not_a_number(0), not_a_number(1), not_a_number(2), not_a_number(3), 2.0e-320, -48000] {
        bad := feature_transport;
        bad.context_rate = it;
        set_transport(plugin, bad);
        expect(process(plugin, .[input, input], .[left, right]));
        expect(same_bits(right[7], -1), tprint("seconds % at a context's rate of %", right[7], it));
    }
    fast := feature_transport;
    fast.tempo = 1.7e308;
    set_transport(plugin, fast);
    expect(process(plugin, .[input, input], .[left, right]));
    expect(same_bits(right[0], 12.5) && same_bits(right[1], 0) && same_bits(right[4], 12.5), tprint("beats %, tempo %, beat_at %", right[0], right[1], right[4]));
    // A NaN for the gain is no change, in automation or on the controller: 2 stays 2, so an input of 0.5 gives 1.
    nan_gain := find_named(plugin.params, "Gain");
    set_param(plugin, nan_gain, 0.5);
    expect(process(plugin, .[input, input], .[left, right]));
    set_param(plugin, nan_gain, not_a_number(), time = 20);
    expect(process(plugin, .[input, input], .[left, right]));
    expect(same_bits(left[0], 1) && same_bits(left[63], 1), tprint("% and %", left[0], left[63]));
    expect_equal(plugin.controller.lpVtbl.setParamNormalized(plugin.controller, nan_gain, not_a_number()), Vst3.kInvalidArgument);
    expect(process(plugin, .[input, input], .[left, right]));
    expect(same_bits(left[0], 1) && same_bits(param_normalized(plugin, nan_gain), 0.5), tprint("% and %", left[0], param_normalized(plugin, nan_gain)));
    set_param(plugin, nan_gain, 0.25);
    expect(process(plugin, .[input, input], .[left, right]));
    set_transport(plugin, feature_transport);
    set_param(plugin, show, 0);
    expect(process(plugin, .[input, input], .[left, right]));

    // The aux bus's arrangement: its own channel count, and no other.
    main_stereo := Vst3.SpeakerArr_kStereo;
    good_in := Vst3.SpeakerArrangement.[Vst3.SpeakerArr_kStereo, Vst3.SpeakerArr_kMono];
    bad_in := Vst3.SpeakerArrangement.[Vst3.SpeakerArr_kStereo, Vst3.SpeakerArr_kStereo];
    expect_equal(plugin.processor.lpVtbl.setBusArrangements(plugin.processor, good_in.data, 2, *main_stereo, 1), Vst3.kResultTrue);
    expect_equal(plugin.processor.lpVtbl.setBusArrangements(plugin.processor, bad_in.data, 2, *main_stereo, 1), Vst3.kResultFalse);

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
    plugin.controller.lpVtbl.setParamNormalized(plugin.controller, cc1, 0.75);
    expect(param_normalized(plugin, cc1) == 0.75, "and what the host sets on the controller");
    // A point that isn't a number sends nothing and isn't remembered, and neither is one set on the controller. A note's
    // velocity becomes 0.
    for 0..NOT_NUMBERS.count - 1 {
        x := not_a_number(it);
        set_param(plugin, cc1, x, time = 5);
        send_note(plugin, 60, x, time = 30);
        expect(process(plugin, .[input, input], .[left, right]));
        expect_equal(plugin.received.count, 1);
        note := plugin.received[0];
        expect(note.type == cast(u16) Vst3.Event_EventTypes.kNoteOnEvent && same_bits(note.noteOn.velocity, 0), tprint("%", note.noteOn));
        expect_equal(plugin.controller.lpVtbl.setParamNormalized(plugin.controller, cc1, x), Vst3.kInvalidArgument);
        expect(same_bits(param_normalized(plugin, cc1), 0.75), tprint("%", param_normalized(plugin, cc1)));
    }
    // Text for a mapped controller: a number is kept within 0 to 1, and what isn't one is refused.
    typed, typed_ok := text_to_value(plugin, cc1, "0.25");
    expect(typed_ok && same_bits(typed, 0.25), tprint("%", typed));
    for string.["nan", "-nan", "inf", "-inf", "NaN", "1e999", "much"] {
        typed, typed_ok = text_to_value(plugin, cc1, it);
        expect(!typed_ok, tprint("\"%\" gives %", it, typed));
    }
    // Pitch bend's ends: 1 is 16383, LSB and MSB both 127, and 0 is 0.
    set_param(plugin, bend, 1, time = 1);
    set_param(plugin, bend, 0, time = 2);
    expect(process(plugin, .[input, input], .[left, right]));
    expect_equal(plugin.received.count, 2);
    top := plugin.received[0].midiCCOut;
    bottom := plugin.received[1].midiCCOut;
    expect(top.value == 127 && top.value2 == 127, tprint("%", top));
    expect(bottom.value == 0 && bottom.value2 == 0, tprint("%", bottom));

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
    // After the host restarts it, a second change tells again.
    restart(plugin);
    set_param(plugin, lookahead, plain_to_normalized(plugin, lookahead, 300));
    expect(process(plugin, .[input, input], .[left, right]));
    plugin.controller.lpVtbl.setParamNormalized(plugin.controller, gain_id, param_normalized(plugin, gain_id));
    expect_equal(plugin.restarts.count, restarts_before + 2);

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

    for 0..NOT_NUMBERS.count - 1 {
        refused, refusal := create_lv2_plugin(*library, not_a_number(it), 256);
        close(*refused);
        expect(refusal == "instantiate returned null", tprint("a sample rate of %: \"%\"", not_a_number(it), refusal));
    }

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
