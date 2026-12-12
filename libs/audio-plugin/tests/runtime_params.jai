// Parameters known only at run time (`runtime_params`, join_runtime_params in params.jai), in this program, with no
// adapter: the bad ones are left out, the good ones come after the @Param ones, start at their defaults, and are read,
// written, split at their samples and saved like fields.
#import "Basic";
#import "Extensions/Testing";
#import "audio-plugin";

Runtime :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.runtime", name = "Runtime", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 1};

    gain: float = 1;    @Param(min=0,max=2)
    slots: [4] float64;     // where the run-time parameters point
    switch_slot: bool;

    process :: (using r: *Runtime, block: *Process_Block) {
        level := ifx switch_slot then slots[0] else 0;
        for i: 0..block.frames - 1  block.outputs[0][i] = block.inputs[0][i] * gain * cast(float) level;
    }

    runtime_params :: () -> [] Param_Info {
        SLOTS :: #run start_of(type_info(Runtime), "slots");
        SWITCH :: #run start_of(type_info(Runtime), "switch_slot");
        runtime_list[0] = .{id = 10, name = "Level", kind = .FLOAT64, offset = SLOTS, min = 0, max = 4, default_value = 0.5, flags = .AUTOMATABLE};
        runtime_list[1] = .{id = RUNTIME_GAIN_ID, name = "Taken", kind = .FLOAT64, offset = SLOTS + 8, min = 0, max = 1};    // gain's id
        runtime_list[2] = .{id = 12, name = "Outside", kind = .FLOAT64, offset = size_of(Runtime) - 4, min = 0, max = 1};
        runtime_list[3] = .{id = 13, name = "Empty", kind = .FLOAT64, offset = SLOTS + 16, min = 1, max = 1, default_value = 1};
        runtime_list[4] = .{id = 14, name = "Switch", kind = .BOOL, offset = SWITCH, min = 0, max = 1, default_value = 1, flags = .AUTOMATABLE};
        runtime_list[5] = .{id = 15, name = "", kind = .FLOAT64, offset = SLOTS + 24, min = 0, max = 1};
        return runtime_list;
    }
}

runtime_list: [6] Param_Info;
RUNTIME_GAIN_ID :: 0x1B54_26FE;     // FNV-1a of "gain", from Python

runtime_params_are_checked_and_joined :: (t: *Test) {
    class := make_plugin_class(Runtime);
    expect_equal(class.params.count, 3);
    if class.params.count != 3 return;
    expect(class.params[0].name == "Gain" && class.params[0].id == RUNTIME_GAIN_ID, tprint("%", class.params[0]));
    expect(class.params[1].name == "Level" && class.params[1].id == 10 && class.params[1].size == 8);
    expect(class.params[2].name == "Switch" && class.params[2].id == 14);
    expect_equal(class.params[2].flags, Param_Flags.AUTOMATABLE | .STEPPED);
    expect_equal(param_id("gain"), cast(u32) RUNTIME_GAIN_ID);
} @test

runtime_params_act_like_fields :: (t: *Test) {
    class := make_plugin_class(Runtime);
    if class.params.count != 3 return;
    instance := create_instance(*class);
    defer destroy_instance(instance);
    r := cast(*Runtime) instance.user;
    // A field starts at its initializer; a run-time parameter's place is set to its default when the instance is made.
    expect(r.slots[0] == 0.5 && r.switch_slot, tprint("% %", r.slots[0], r.switch_slot));
    expect_equal(param_value(instance, 1), 0.5);
    activate(instance, 48000, 16);

    input: [16] float;
    output: [16] float;
    for * input it.* = 1;
    request_param(instance, 1, 3);
    {
        runner := begin_block(instance, 16, *float.[input.data], *float.[output.data]);
        advance(*runner, 8);
        e := Plugin_Event.{kind = .PARAM, param_index = 2, value = 0};     // Switch off at sample 8
        deliver(*runner, *e);
        finish_block(*runner);
    }
    expect(output[0] == 3 && output[7] == 3 && output[8] == 0 && output[15] == 0, tprint("%", output));
    expect_equal(param_value(instance, 2), 0.0);

    bytes: [..] u8;
    defer array_free(bytes);
    save_state(instance, *bytes);
    // Header, then gain (id 0x1B5426FE) 1.0, Level (10) 3.0, Switch (14) 0.0, little-endian.
    want := u8.[
        0x4A, 0x41, 0x50, 0x53,  1, 0, 0, 0,  1, 0, 0, 0,  3, 0, 0, 0,
        0xFE, 0x26, 0x54, 0x1B,  0, 0, 0, 0, 0, 0, 0xF0, 0x3F,
        10, 0, 0, 0,             0, 0, 0, 0, 0, 0, 0x08, 0x40,
        14, 0, 0, 0,             0, 0, 0, 0, 0, 0, 0, 0,
    ];
    expect(bytes.count == want.count && memcmp(bytes.data, want.data, want.count) == 0, tprint("%", bytes));

    other := create_instance(*class);
    defer destroy_instance(other);
    expect_equal(load_state(other, bytes), "");
    o := cast(*Runtime) other.user;
    expect(o.slots[0] == 3 && !o.switch_slot, tprint("% %", o.slots[0], o.switch_slot));
} @test

// A float run-time parameter's range and default are the floats its place holds, as a field's are: min=0.7 and
// max=1.3 are 0.6999999881 and 1.2999999523, and a default of 1.3, which as a double is above that max, is its max.
a_float_runtime_param_takes_the_floats_its_place_holds :: (t: *Test) {
    edge := Param_Info.{id = 20, name = "Edge", kind = .FLOAT32, offset = 0, min = 0.7, max = 1.3, default_value = 1.3};
    joined := join_runtime_params(.[], .[edge], size_of(Runtime), "Runtime");
    expect_equal(joined.count, 1, "a default at the end of its range is in it");
    if joined.count != 1 return;
    // Written out, as a float32 constant converted to float64 may keep its literal's own value on the official compiler.
    MIN: float64 : 0.699999988079071044921875;
    MAX: float64 : 1.2999999523162841796875;
    expect_equal(joined[0].min, MIN);
    expect_equal(joined[0].max, MAX);
    expect_equal(joined[0].default_value, joined[0].max);
    low, high := joined[0].min, joined[0].max;
    expect(low == low && low < 0.7, "the low end is one a float holds");
    expect(high == high && high < 1.3, "the high end is one a float holds");
} @test

// One whose ends or default no float can hold is left out, at run time, as a note's would stop the build: 1e39 is
// infinite as a float. The same numbers in a float64's place are kept.
a_float_runtime_param_beyond_a_float_is_left_out :: (t: *Test) {
    INF :: 1.0e39;
    bad := Param_Info.[
        .{id = 21, name = "Huge Max", kind = .FLOAT32, offset = 0, min = 0, max = INF},
        .{id = 22, name = "Huge Min", kind = .FLOAT32, offset = 0, min = -INF, max = 1},
        .{id = 23, name = "Huge Both", kind = .FLOAT32, offset = 0, min = -INF, max = INF},
    ];
    for bad {
        joined := join_runtime_params(.[], .[it], size_of(Runtime), "Runtime");
        expect_equal(joined.count, 0, it.name);
    }
    wide := Param_Info.{id = 24, name = "Wide", kind = .FLOAT64, offset = 0, min = -INF, max = INF};
    joined := join_runtime_params(.[], .[wide], size_of(Runtime), "Runtime");
    expect_equal(joined.count, 1, "a float64 holds 1e39");
} @test

// Where a struct's member starts. The official compiler has no offset_of.
start_of :: (info: *Type_Info_Struct, field: string) -> int {
    for info.members if it.name == field return it.offset_in_bytes;
    assert(false, "% has no member %", info.name, field);
    return 0;
}
