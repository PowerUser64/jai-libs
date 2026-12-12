// The gain plugin in this program, with no format, no shared library and no window: its parameter, read from the note, and sound through
// the procedures that every format's adapter calls.
#import "Basic";
#import "Math";
#import "audio-plugin";
#import "Extensions/Testing";
#load "../gain_struct.jai";

HALF :: 0.49999999501;      // 10^(-6.0206/20)

the_note_becomes_a_parameter :: (t: *Test) {
    class := make_plugin_class(Gain);
    expect_equal(class.info.name, "Jai Gain");
    expect_equal(class.params.count, 1);
    if class.params.count != 1 return;
    p := class.params[0];
    expect_equal(p.name, "Gain");
    expect_equal(p.field, "gain_db");
    expect_equal(p.unit, "dB");
    expect_equal(p.id, 0x046C1BF5);     // FNV-1a of "gain_db"
    expect_equal(p.min, -60.0);
    expect_equal(p.max, 24.0);
    expect_equal(p.default_value, 0.0);
    expect_equal(param_to_text(p, -6.0206), "-6.02 dB");
} @test

samples_go_through_the_core :: (t: *Test) {
    class := make_plugin_class(Gain);
    instance := create_instance(*class);
    activate(instance, 48000, 256);
    request_param(instance, 0, -6.0206);
    input, output: [256] float;
    for * input it.* = (it_index + 1) / 256.0;
    inputs, outputs: [2] *float;
    for * inputs it.* = input.data;
    for * outputs it.* = output.data;
    runner := begin_block(instance, 256, inputs, outputs);
    event := Plugin_Event.{kind = .PARAM, param_index = 0, value = 0};
    advance(*runner, 100);
    deliver(*runner, *event);
    finish_block(*runner);
    worst: float64 = 0;
    for output {
        factor := ifx it_index < 100 then HALF else cast(float64) 1;
        worst = max(worst, abs(cast(float64) it - cast(float64) input[it_index] * factor));
    }
    expect(worst < 1.0e-6, tprint("off by %", worst));
    destroy_instance(instance);
} @test

// What each call from a host runs in: a context of its own, with temporary storage on the stack.
contexts_for_a_host_call :: (t: *Test) {
    from_c :: (count: s32) -> s32 #c_call {
        length: s32;
        with_main_context(#code {
            text := "";
            for 1..count text = tprint("%-%", text, it);    // more than the page on the stack holds
            length = cast(s32) text.count;
        });
        return length;
    }
    expect_equal(from_c(9), 18);
    expect_equal(from_c(200), 692);     // 200 dashes, and 9 + 90*2 + 101*3 digits
} @test

// Reads the CPU's floating-point mode, and changes it for a moment.
denormals_flush_and_the_mode_comes_back :: (t: *Test) {
    expect(AUDIO_FLOAT_FLAGS != 0, "this CPU has no flags");
    before := float_mode();
    expect_equal(before & AUDIO_FLOAT_FLAGS, 0);
    set_float_mode(before | AUDIO_FLOAT_FLAGS);
    during := float_mode();
    set_float_mode(before);
    expect_equal(during & AUDIO_FLOAT_FLAGS, AUDIO_FLOAT_FLAGS);
    expect_equal(float_mode(), before);
} @test
