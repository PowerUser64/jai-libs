// The format-neutral core, in this program, with no adapter in between: parameters from notes, text, state bytes,
// splitting blocks at events, the main thread's requests, and the audio thread's allocator.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "audio-plugin";

Shape :: enum u8 { SINE; SQUARE; SAW_TOOTH; }

Tester :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.tester", name = "Tester", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 1, state_version = 3};

    drive: float = 0.25;        @Param(name=Drive_Amount,min=0,max=2,unit=x,digits=1)
    fine: float64 = -0.5;       @Param(min=-1,max=1)
    shape := Shape.SQUARE;      @Param
    voices: u8 = 4;             @Param(min=1,max=16,id=77)
    bypass := false;            @Param(bypass)
    meter: float;               @Param(readonly,hidden)
    not_a_param: int = 9;

    // What process saw, for the tests to read.
    calls: [16] struct { offset: int; frames: int; drive: float; };
    call_count: int;
    events_seen: [16] Plugin_Event_Kind;
    event_count: int;
    allocate: bool;
    float_mode_seen: u64;

    process :: (using t: *Tester, block: *Process_Block) {
        if call_count < calls.count {
            calls[call_count] = .{block.offset, block.frames, drive};
            call_count += 1;
        }
        for i: 0..block.frames - 1  block.outputs[0][i] = block.inputs[0][i] * drive;
        if allocate { p := alloc(100); free(p); }
        float_mode_seen = float_mode();
    }

    event :: (using t: *Tester, e: *Plugin_Event) {
        if event_count < events_seen.count { events_seen[event_count] = e.kind; event_count += 1; }
    }
}

PARAMS :: #run collect_params(Tester);

params_come_from_the_notes :: (t: *Test) {
    expect_equal(PARAMS.count, 6);
    if PARAMS.count != 6 return;
    drive := PARAMS[0];
    expect_equal(drive.name, "Drive Amount");
    expect_equal(drive.field, "drive");
    expect_equal(drive.unit, "x");
    expect(drive.min == 0 && drive.max == 2 && drive.default_value == 0.25 && drive.digits == 1);
    expect_equal(drive.kind, Param_Kind.FLOAT32);
    expect_equal(drive.flags, Param_Flags.AUTOMATABLE | .MODULATABLE);
    expect_equal(drive.id, 0x1FAE_E677);   // FNV-1a of "drive", from Python

    fine := PARAMS[1];
    expect(fine.name == "Fine" && fine.kind == .FLOAT64 && fine.min == -1 && fine.max == 1 && fine.default_value == -0.5);

    shape := PARAMS[2];
    expect(shape.kind == .ENUM && shape.min == 0 && shape.max == 2 && shape.default_value == 1);
    expect_equal(shape.flags, Param_Flags.AUTOMATABLE | .STEPPED | .ENUM);
    expect(shape.enum_names.count == 3 && shape.enum_names[2] == "Saw Tooth");

    voices := PARAMS[3];
    expect(voices.id == 77 && voices.kind == .INT && voices.size == 1 && !voices.signed && voices.default_value == 4);

    expect_equal(PARAMS[4].flags, Param_Flags.AUTOMATABLE | .STEPPED | .BYPASS);
    // Not AUTOMATABLE: clap-validator 0.4.1 fails a parameter that's both ("marked as automatable or modulatable. This
    // is likely a bug."), and the plugin writes it, so there's nothing to automate.
    expect_equal(PARAMS[5].flags, Param_Flags.READ_ONLY | .HIDDEN);
} @test

values_are_clamped_rounded_and_printed :: (t: *Test) {
    drive := PARAMS[0];
    voices := PARAMS[3];
    shape := PARAMS[2];
    expect_equal(clamp_param(drive, 5), 2.0);
    expect_equal(clamp_param(drive, -1), 0.0);
    zero := 0.0;
    nan := zero / zero;
    expect_equal(clamp_param(drive, nan), 0.25);
    expect_equal(clamp_param(voices, 3.5), 4.0);
    expect_equal(clamp_param(voices, 3.49), 3.0);

    expect_equal(param_to_text(drive, 1.26), "1.3 x");
    expect_equal(param_to_text(drive, 1.24), "1.2 x");   // not 1.25: the compilers' formatFloat differ for an exact tie, and either text is right
    expect_equal(param_to_text(drive, 1.0), "1.0 x");
    expect_equal(param_to_text(voices, 12), "12");
    expect_equal(param_to_text(shape, 0), "Sine");
    expect_equal(param_to_text(PARAMS[4], 1), "On");

    v, ok := text_to_param(drive, "1.5 x");
    expect(ok && v == 1.5);
    v, ok = text_to_param(shape, "Saw Tooth");
    expect(ok && v == 2);
    v, ok = text_to_param(shape, "1");
    expect(ok && v == 1);
    _, ok = text_to_param(shape, "Triangle");
    expect(!ok);
    v, ok = text_to_param(PARAMS[4], "Off");
    expect(ok && v == 0);
    for string.["nan", "-nan", "NaN", "nan x"] { _, ok = text_to_param(drive, it); expect(!ok, it); }
    // An infinity is the range's end, as a number and as text.
    infinity := 1 / zero;
    expect_equal(clamp_param(drive, infinity), drive.max);
    expect_equal(clamp_param(drive, -infinity), drive.min);
    for string.["inf", "+inf", "Inf", "INFINITY", "inf x", " inf "] {
        v, ok = text_to_param(drive, it);
        expect(ok && v == drive.max, tprint("\"%\" gives % %", it, v, ok));
    }
    for string.["-inf", "-Infinity", "-inf x"] {
        v, ok = text_to_param(drive, it);
        expect(ok && v == drive.min, tprint("\"%\" gives % %", it, v, ok));
    }
    for string.["", "-", "+", "--inf", "- inf", "infinit", "info", "x", "-x"] { _, ok = text_to_param(drive, it); expect(!ok, tprint("\"%\" was read", it)); }
    // What's left to the standard library.
    for string.["1.5", "1.5 x", " 1.5x"] { v, ok = text_to_param(drive, it); expect(ok && v == 1.5, tprint("\"%\" gives % %", it, v, ok)); }
    v, ok = text_to_param(drive, "-1");
    expect(ok && v == drive.min, tprint("\"-1\" gives % %", v, ok));
    _, ok = text_to_param(drive, "1.5 x and more");
    expect(!ok);
} @test

fields_are_read_and_written_by_kind :: (t: *Test) {
    tester: Tester;
    expect_equal(read_param(*tester, PARAMS[2]), 1.0);
    write_param(*tester, PARAMS[2], 2);
    expect_equal(tester.shape, Shape.SAW_TOOTH);
    write_param(*tester, PARAMS[3], 200);
    expect_equal(tester.voices, 16);
    write_param(*tester, PARAMS[4], 0.7);
    expect_equal(tester.bypass, true);
    write_param(*tester, PARAMS[1], -0.125);
    expect_equal(tester.fine, -0.125);
    expect_equal(tester.not_a_param, 9);
} @test

state_bytes_follow_the_documented_layout :: (t: *Test) {
    class := make_plugin_class(Tester);
    values := float64.[0.5, -1, 2, 16, 0, 0];
    bytes: [..] u8;
    defer array_free(bytes);
    encode_state(*class, values, *bytes);
    // Written out by hand from state.jai's table: the header, then five ids and float64s (the readonly `meter` isn't
    // saved: a NaN there once made a project's own state unloadable), little-endian. The ids are
    // FNV-1a of the field names and the doubles' bytes are from Python's struct.pack('<Id').
    EXPECTED :: u8.[
        0x4A, 0x41, 0x50, 0x53,  1, 0, 0, 0,  3, 0, 0, 0,  5, 0, 0, 0,
        0x77, 0xE6, 0xAE, 0x1F,  0, 0, 0, 0, 0, 0, 0xE0, 0x3F,     // drive 0.5
        0xED, 0x86, 0xF0, 0xBE,  0, 0, 0, 0, 0, 0, 0xF0, 0xBF,     // fine -1
        0x26, 0xD9, 0xC3, 0x9D,  0, 0, 0, 0, 0, 0, 0x00, 0x40,     // shape 2
        77, 0, 0, 0,             0, 0, 0, 0, 0, 0, 0x30, 0x40,     // voices 16, with its own id
        0xAD, 0x1C, 0xCB, 0x5D,  0, 0, 0, 0, 0, 0, 0, 0,           // bypass 0
    ];
    expect_equal(bytes.count, EXPECTED.count);
    if bytes.count == EXPECTED.count for EXPECTED if bytes[it_index] != it { expect(false, tprint("byte % is %, want %", it_index, bytes[it_index], it)); break; }

    read: [6] float64;
    expect_equal(decode_state(*class, bytes, read), "");
    for read expect_equal(it, values[it_index]);
} @test

older_and_partial_states_load :: (t: *Test) {
    class := make_plugin_class(Tester);
    // Version 1, with only "voices" (id 77) = 9, and an id this plugin doesn't have.
    old := u8.[
        0x4A, 0x41, 0x50, 0x53,  1, 0, 0, 0,  1, 0, 0, 0,  2, 0, 0, 0,
        77, 0, 0, 0,             0, 0, 0, 0, 0, 0, 0x22, 0x40,     // 9.0
        1, 2, 3, 4,              0, 0, 0, 0, 0, 0, 0xF0, 0x3F,     // unknown id: skipped
    ];
    values := float64.[0.25, -0.5, 1, 4, 0, 0];
    expect_equal(decode_state(*class, old, values), "");
    expect_equal(values[3], 9.0);
    expect_equal(values[0], 0.25);   // not in the state, so unchanged

    newer := old;
    newer[8] = 4;
    expect(decode_state(*class, newer, values) != "");
    bad_magic := old;
    bad_magic[0] = 0;
    expect(decode_state(*class, bad_magic, values) != "");
    expect(decode_state(*class, array_view(old, 0, old.count - 1), values) != "");
    expect(decode_state(*class, .[], values) != "");
} @test

events_split_the_block_at_their_samples :: (t: *Test) {
    class := make_plugin_class(Tester);
    instance := create_instance(*class);
    defer destroy_instance(instance);
    activate(instance, 44100, 64);
    tester := cast(*Tester) instance.user;

    input: [64] float;
    output: [64] float;
    for * input it.* = 1;
    ins := *float.[input.data];
    outs := *float.[output.data];

    runner: Block_Runner;
    with_audio_context(instance, #code {
        runner = begin_block(instance, 64, ins, outs);
        e := Plugin_Event.{kind = .PARAM, param_index = 0, value = 1.5};
        advance(*runner, 10);
        deliver(*runner, *e);
        note := Plugin_Event.{kind = .NOTE_ON};
        advance(*runner, 10);      // a second event at the same sample adds no empty stretch
        deliver(*runner, *note);
        e.value = 0.5;
        advance(*runner, 40);
        deliver(*runner, *e);
        finish_block(*runner);
    });
    expect_equal(tester.call_count, 3);
    expect(tester.calls[0].offset == 0 && tester.calls[0].frames == 10 && tester.calls[0].drive == 0.25);
    expect(tester.calls[1].offset == 10 && tester.calls[1].frames == 30 && tester.calls[1].drive == 1.5);
    expect(tester.calls[2].offset == 40 && tester.calls[2].frames == 24 && tester.calls[2].drive == 0.5);
    expect(output[9] == 0.25 && output[10] == 1.5 && output[39] == 1.5 && output[40] == 0.5 && output[63] == 0.5);
    expect_equal(tester.event_count, 3);
    expect(tester.events_seen[0] == .PARAM && tester.events_seen[1] == .NOTE_ON && tester.events_seen[2] == .PARAM);
    expect_equal(param_value(instance, 0), 0.5);
} @test

main_thread_requests_reach_the_audio_thread :: (t: *Test) {
    class := make_plugin_class(Tester);
    instance := create_instance(*class);
    defer destroy_instance(instance);
    tester := cast(*Tester) instance.user;

    request_param(instance, 0, 0.75);        // inactive: applied at once
    expect_equal(tester.drive, 0.75);
    activate(instance, 48000, 16);
    request_param(instance, 0, 1.25);        // active: waits for the audio thread
    expect_equal(tester.drive, 0.75);
    expect_equal(param_value(instance, 0), 1.25);
    input, output: [16] float;
    with_audio_context(instance, #code {
        runner := begin_block(instance, 16, *float.[input.data], *float.[output.data]);
        finish_block(*runner);
    });
    expect_equal(tester.drive, 1.25);

    bytes: [..] u8;
    defer array_free(bytes);
    save_state(instance, *bytes);
    other := create_instance(*class);
    defer destroy_instance(other);
    expect_equal(load_state(other, bytes), "");
    expect_equal((cast(*Tester) other.user).drive, 1.25);
    expect(load_state(other, .[1, 2, 3]) != "");
} @test

the_audio_allocator_counts_allocations :: (t: *Test) {
    class := make_plugin_class(Tester);
    instance := create_instance(*class);
    defer destroy_instance(instance);
    activate(instance, 48000, 16);
    old := audio_allocation_policy;
    audio_allocation_policy = .COUNT;
    defer audio_allocation_policy = old;
    input, output: [16] float;
    run :: (instance: *Plugin_Instance, input: *[16] float, output: *[16] float) {
        with_audio_context(instance, #code {
            runner := begin_block(instance, 16, *float.[input.data], *float.[output.data]);
            finish_block(*runner);
        });
    }
    run(instance, *input, *output);
    expect_equal(instance.audio_allocations, 0);
    (cast(*Tester) instance.user).allocate = true;
    run(instance, *input, *output);
    expect_equal(instance.audio_allocations, 2);   // the alloc and the free
} @test

decibels :: (t: *Test) {
    // `x == x &&` for a NaN, as in helper/near.jai. The official compiler's trial kit compiles this file by itself, without that one.
    half := db_to_amplitude(-6.0206);
    expect(half == half && abs(half - 0.5) < 1.0e-6);
    expect_equal(db_to_amplitude(0), 1.0);
    ten := db_to_amplitude(20);
    expect(ten == ten && abs(ten - 10) < 1.0e-5);
    minus_six := amplitude_to_db(0.5);
    expect(minus_six == minus_six && abs(minus_six - -6.0206) < 1.0e-4);
} @test

denormals_flush_inside_process_only :: (t: *Test) {
    class := make_plugin_class(Tester);
    instance := create_instance(*class);
    defer destroy_instance(instance);
    activate(instance, 48000, 16);
    before := float_mode();
    expect_equal(before & AUDIO_FLOAT_FLAGS, 0, "the test should start with denormals on");
    input, output: [16] float;
    // The smallest normal float32, 2^-126, times 0.5 gives a denormal unless they flush to zero.
    for * input it.* = 1.1754944e-38;
    tester := cast(*Tester) instance.user;
    request_param(instance, 0, 0.5);
    with_audio_context(instance, #code {
        runner := begin_block(instance, 16, *float.[input.data], *float.[output.data]);
        finish_block(*runner);
    });
    expect(AUDIO_FLOAT_FLAGS != 0, "this CPU has no flush-to-zero mode here");
    expect_equal(tester.float_mode_seen & AUDIO_FLOAT_FLAGS, AUDIO_FLOAT_FLAGS);
    expect_equal(output[0], 0.0);
    after := float_mode();
    expect_equal(after & AUDIO_FLOAT_FLAGS, 0);
    // Outside, a denormal stays one.
    product := input[0] * tester.drive;
    expect(product == product && product > 0, "denormals were left flushing after the block");
} @test
