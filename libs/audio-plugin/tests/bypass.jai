// The core's bypass, offline rendering and the host's name: in the core alone, and through the test host's CLAP, VST3
// and LV2 sides on tests/bypass/bypass.jai.
//
// What the outputs must be is worked out here from the rule in GUIDE.md, not from the core's code: bypassed, each output
// is its input as late as the latency; switching, the two are mixed linearly, the input's share k/N at the k-th sample
// after the switch (k from 1), with N = round(rate * 0.01) (480 at 48 kHz, 10 at 1 kHz); the plugin isn't called while
// the mix stays at all input; when it comes back after that, it's reset, and the input alone goes on for as many samples
// as its latency before the fade back begins, so a plugin that only delays is bypassed without a trace either way.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "vst3";
#import "audio-plugin/host";
Bc :: #import "audio-plugin";

// ---- The core alone

// Half the input, LAG samples late, which it reports. Counts its calls and resets.
Halver :: struct {
    INFO :: Bc.Plugin_Info.{id = "org.jai-libs.test.halver", name = "Halver", vendor = "jai-libs"};
    LAG :: 5;

    bypass := false;    @Param(bypass)

    line: [2][LAG] float;
    at: int;
    calls: int;
    resets: int;

    latency :: (h: *Halver, sample_rate: float64) -> int { return LAG; }
    reset :: (using h: *Halver) {
        memset(line.data, 0, size_of(type_of(line)));
        at = 0;
        resets += 1;
    }
    process :: (using h: *Halver, block: *Bc.Process_Block) {
        calls += 1;
        for i: 0..block.frames - 1 {
            for ch: 0..1 {
                x := block.inputs[ch][i];
                block.outputs[ch][i] = 0.5 * line[ch][at];
                line[ch][at] = x;
            }
            at = (at + 1) % LAG;
        }
    }
}

// The input at sample n of the whole run: n + 1 on the left, and -(n + 1) on the right, so neither is ever 0 or the other.
input_at :: (n: int, ch: int) -> float { return cast(float) ifx ch == 0 then n + 1 else -(n + 1); }

// Runs one block of `frames` samples from sample `first` of the whole run, with a bypass event at `switch_at` of it
// (-1 for none). In place when `in_place`.
run_halver_block :: (instance: *Bc.Plugin_Instance, first: int, frames: int, switch_at := -1, value := 0.0, in_place := false) -> [2] [] float {
    inputs, outputs: [2] [] float;
    for ch: 0..1 {
        inputs[ch] = NewArray(frames, float,, temp);
        for i: 0..frames - 1 inputs[ch][i] = input_at(first + i, ch);
        outputs[ch] = ifx in_place then inputs[ch] else NewArray(frames, float,, temp);
    }
    ins := *float.[inputs[0].data, inputs[1].data];
    outs := *float.[outputs[0].data, outputs[1].data];
    Bc.with_audio_context(instance, #code {
        runner := Bc.begin_block(instance, frames, ins, outs);
        if switch_at >= 0 {
            e := Bc.Plugin_Event.{kind = .PARAM, param_index = 0, value = value};
            Bc.advance(*runner, switch_at);
            Bc.deliver(*runner, *e);
        }
        Bc.finish_block(*runner);
    });
    return outputs;
}

// The fade's share of the input at sample n, for a switch at `on` (to the input) and, if `off` >= 0, back at `off`,
// after `warm` samples of the input alone.
input_share :: (n: int, on: int, off: int, fade: int, warm := 0) -> float {
    if n < on return 0;
    up := min(n - on + 1, fade);
    if off < 0 || n < off return cast(float) up / cast(float) fade;
    // Back down from where it had got to at the switch back.
    at_off := min(off - on, fade);
    if n < off + warm return cast(float) at_off / cast(float) fade;
    return cast(float) max(at_off - (n - off - warm + 1), 0) / cast(float) fade;
}

near :: (got: float, want: float) -> bool {
    return abs(got - want) <= 1.0e-5 * max(1.0, abs(want));
}

the_core_bypasses_late_by_the_latency_with_a_fade :: (t: *Test) {
    class := Bc.make_plugin_class(Halver);
    instance := Bc.create_instance(*class);
    defer Bc.destroy_instance(instance);
    Bc.activate(instance, 1000, 64);      // a fade of 10 samples
    h := cast(*Halver) instance.user;
    LAG :: Halver.LAG;
    FADE :: 10;
    ON :: 20;           // in the first block
    OFF :: 138;         // sample 10 of the third

    // What each sample must be. The plugin's own sound before it's reset is half the input, LAG late; after it comes
    // back at OFF, it starts from silence, as the reset left it.
    wet :: (n: int, ch: int) -> float {
        start := ifx n >= OFF then OFF else 0;
        if n - start < LAG return 0;
        return 0.5 * input_at(n - LAG, ch);
    }
    dry :: (n: int, ch: int) -> float { return ifx n < LAG then 0.0 else input_at(n - LAG, ch); }

    wrong :: (outputs: [2] [] float, first: int) -> int {
        failures := 0;
        for ch: 0..1 for i: 0..outputs[ch].count - 1 {
            n := first + i;
            share := input_share(n, ON, OFF, FADE, LAG);
            want := wet(n, ch) * (1 - share) + dry(n, ch) * share;
            if !near(outputs[ch][i], want) {
                if failures < 5 print("sample % of channel %: % and not %\n", n, ch, outputs[ch][i], want);
                failures += 1;
            }
        }
        return failures;
    }
    expect_equal(wrong(run_halver_block(instance, 0, 64, ON, 1), 0), 0);
    expect_equal(h.calls, 2);           // before the switch and after it, to the block's end
    expect_equal(wrong(run_halver_block(instance, 64, 64), 64), 0);
    expect_equal(h.calls, 2);           // bypassed: not called
    expect_equal(h.resets, 0);
    expect_equal(wrong(run_halver_block(instance, 128, 64, OFF - 128, 0), 128), 0);
    expect_equal(h.calls, 3);
    expect_equal(h.resets, 1);          // when it came back
} @test

// In place, with no latency, mono to stereo, bypassed from the start: the input as it is, on both outputs, and the
// plugin never called.
Mono :: struct {
    INFO :: Bc.Plugin_Info.{id = "org.jai-libs.test.mono", name = "Mono", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 2};
    bypass := false;    @Param(bypass)
    calls: int;
    process :: (m: *Mono, block: *Bc.Process_Block) {
        m.calls += 1;
        for out: block.outputs for * out it.* = 9;
    }
}

// An instrument: nothing to pass, so bypassed it's silent.
Silent :: struct {
    INFO :: Bc.Plugin_Info.{id = "org.jai-libs.test.silent", name = "Silent", vendor = "jai-libs", kind = .INSTRUMENT, audio_inputs = 0};
    bypass := false;    @Param(bypass)
    process :: (s: *Silent, block: *Bc.Process_Block) { for out: block.outputs for * out it.* = 9; }
}

a_bypassed_start_passes_the_input_at_once :: (t: *Test) {
    class := Bc.make_plugin_class(Mono);
    instance := Bc.create_instance(*class);
    defer Bc.destroy_instance(instance);
    Bc.request_param(instance, 0, 1);       // inactive: at once
    Bc.activate(instance, 48000, 32);
    m := cast(*Mono) instance.user;
    buffer, right: [32] float;
    for * buffer it.* = cast(float) it_index * 0.25 - 3;
    want := buffer;
    Bc.with_audio_context(instance, #code {
        runner := Bc.begin_block(instance, 32, *float.[buffer.data], *float.[buffer.data, right.data]);
        Bc.finish_block(*runner);
    });
    expect_equal(m.calls, 0);
    for 0..31 expect(buffer[it] == want[it] && right[it] == want[it], tprint("sample %: % and %, not %", it, buffer[it], right[it], want[it]));

    s_class := Bc.make_plugin_class(Silent);
    silent := Bc.create_instance(*s_class);
    defer Bc.destroy_instance(silent);
    Bc.request_param(silent, 0, 1);
    Bc.activate(silent, 48000, 32);
    left: [32] float;
    for * left it.* = 5;
    Bc.with_audio_context(silent, #code {
        runner := Bc.begin_block(silent, 32, .[], *float.[left.data, right.data]);
        Bc.finish_block(*runner);
    });
    for 0..31 expect(left[it] == 0 && right[it] == 0);
} @test

// A plugin that bypasses itself: called as always, told by the block, and what it writes is what comes out.
Own :: struct {
    INFO :: Bc.Plugin_Info.{id = "org.jai-libs.test.own", name = "Own", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 1};
    HANDLES_BYPASS :: true;
    bypass := false;    @Param(bypass)
    process :: (o: *Own, block: *Bc.Process_Block) {
        for * block.outputs[0] it.* = ifx block.bypassed then 7.0 else 3.0;
    }
}

handles_bypass_leaves_it_to_the_plugin :: (t: *Test) {
    class := Bc.make_plugin_class(Own);
    expect(class.handles_bypass);
    instance := Bc.create_instance(*class);
    defer Bc.destroy_instance(instance);
    Bc.activate(instance, 48000, 16);
    input, output: [16] float;
    Bc.with_audio_context(instance, #code {
        runner := Bc.begin_block(instance, 16, *float.[input.data], *float.[output.data]);
        e := Bc.Plugin_Event.{kind = .PARAM, param_index = 0, value = 1};
        Bc.advance(*runner, 4);
        Bc.deliver(*runner, *e);
        Bc.finish_block(*runner);
    });
    for 0..15 expect_equal(output[it], ifx it < 4 then 3.0 else 7.0);
} @test

// A note effect that answers a fifth higher. Bypassed, a note goes out as it came, and the hook doesn't hear it.
Fifth :: struct {
    INFO :: Bc.Plugin_Info.{id = "org.jai-libs.test.fifth", name = "Fifth", vendor = "jai-libs", kind = .NOTE_EFFECT, audio_inputs = 0, audio_outputs = 0};
    bypass := false;    @Param(bypass)
    heard: int;
    event :: (f: *Fifth, e: *Bc.Plugin_Event, block: *Bc.Process_Block) {
        if e.kind != .NOTE_ON return;
        f.heard += 1;
        up := e.*;
        up.note.key += 7;
        Bc.send_event(block, up);
    }
    process :: (f: *Fifth, block: *Bc.Process_Block) {}
}

notes_pass_through_a_bypassed_note_effect :: (t: *Test) {
    class := Bc.make_plugin_class(Fifth);
    instance := Bc.create_instance(*class);
    defer Bc.destroy_instance(instance);
    Bc.activate(instance, 48000, 16);
    f := cast(*Fifth) instance.user;
    sent: [..] Bc.Plugin_Event;
    sent.allocator = context.allocator;     // the heap: the audio thread's temporary storage is gone after each block
    defer array_free(sent);
    output: Bc.Event_Output;
    output.data = *sent;
    output.push = (data: *void, e: *Bc.Plugin_Event) -> bool { array_add(cast(*[..] Bc.Plugin_Event) data, e.*); return true; };
    play :: (key: s16) #expand {
        Bc.with_audio_context(`instance, #code {
            runner := Bc.begin_block(`instance, 16, .[], .[], *`output);
            e := Bc.Plugin_Event.{kind = .NOTE_ON, note = .{key = key, velocity = 1}};
            Bc.advance(*runner, 3);
            Bc.deliver(*runner, *e);
            Bc.finish_block(*runner);
        });
    }
    play(60);
    Bc.request_param(instance, 0, 1);
    play(62);       // the request comes at the block's start: bypassed, and with no sound to fade, at once
    Bc.request_param(instance, 0, 0);
    play(64);
    // 67 ends where the bypass begins, at the block's start, since the plugin can't end it while it isn't called.
    expect_equal(sent.count, 4);
    if sent.count == 4 {
        expect(sent[0].note.key == 67 && sent[1].note.key == 67 && sent[2].note.key == 62 && sent[3].note.key == 71, tprint("keys %, %, % and %", sent[0].note.key, sent[1].note.key, sent[2].note.key, sent[3].note.key));
        expect(sent[1].kind == .NOTE_OFF && sent[1].time == 0);
        expect(sent[0].time == 3 && sent[2].time == 3 && sent[3].time == 3);
    }
    expect_equal(f.heard, 2);
} @test

// Allocates in process, which stops the program in real time (the policy is STOP, as by default) and not offline.
Hungry :: struct {
    INFO :: Bc.Plugin_Info.{id = "org.jai-libs.test.hungry", name = "Hungry", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 1};
    offline_seen: bool;
    host_seen: string;
    format_seen: string;
    process :: (h: *Hungry, block: *Bc.Process_Block) {
        h.offline_seen = block.offline;
        h.host_seen = block.host.name;
        h.format_seen = block.host.format;
        if block.offline {
            scratch := NewArray(8, float);
            array_free(scratch);
        }
    }
}

offline_blocks_say_so_and_may_allocate :: (t: *Test) {
    expect(Bc.audio_allocation_policy == .STOP, "the policy isn't STOP, so this shows nothing");
    class := Bc.make_plugin_class(Hungry);
    instance := Bc.create_instance(*class);
    defer Bc.destroy_instance(instance);
    Bc.activate(instance, 48000, 16);
    h := cast(*Hungry) instance.user;
    block :: () #expand {
        input, output: [16] float;
        Bc.with_audio_context(`instance, #code {
            runner := Bc.begin_block(`instance, 16, *float.[input.data], *float.[output.data]);
            Bc.finish_block(*runner);
        });
    }
    block();
    expect(!h.offline_seen);
    expect_equal(h.host_seen, "");      // nobody said
    Bc.set_offline(instance, true);
    block();
    expect(h.offline_seen);
    expect_equal(instance.audio_allocations, 2);     // counted all the same: the array and its freeing
    Bc.set_offline(instance, false);
    block();
    expect(!h.offline_seen);
    expect_equal(instance.audio_allocations, 2);

    Bc.set_host(instance, "CLAP", "Some Host", "2.1");
    block();
    expect_equal(h.host_seen, "Some Host");
    expect_equal(h.format_seen, "CLAP");
    expect_equal(instance.host.version, "2.1");
} @test

// A plugin that only delays, by `lag` samples, which it reports: bypassed or not, the output is the input `lag` late, so
// bypassing it and bringing it back must leave no trace. (The reproduction of an independent check, which found a gap
// after the return when the plugin was reset at the end of the fade and came back silent for its latency.)
Unity :: struct {
    INFO :: Bc.Plugin_Info.{id = "org.jai-libs.test.unity", name = "Unity", vendor = "jai-libs"};
    bypass := false;    @Param(bypass)
    line: [2][4096] float;
    lag: int;
    at: int;
    latency :: (u: *Unity, sample_rate: float64) -> int { return u.lag; }
    reset :: (using u: *Unity) { memset(line.data, 0, size_of(type_of(line))); at = 0; }
    process :: (using u: *Unity, block: *Bc.Process_Block) {
        for i: 0..block.frames - 1 {
            for ch: 0..1 {
                x := block.inputs[ch][i];
                if lag == 0 { block.outputs[ch][i] = x; continue; }
                block.outputs[ch][i] = line[ch][at];
                line[ch][at] = x;
            }
            if lag at = (at + 1) % lag;
        }
    }
}

wave_at :: (n: int, ch: int) -> float { return cast(float) sin(0.05 * n + ch); }

a_plugin_that_only_delays_is_bypassed_without_a_trace :: (t: *Test) {
    ON_AT :: 1000;
    OFF_AT :: 8000;
    FRAMES :: 64;
    for lag: int.[0, 1, 48, 100, 480, 960, 3000] {
        class := Bc.make_plugin_class(Unity);
        instance := Bc.create_instance(*class);
        defer Bc.destroy_instance(instance);
        (cast(*Unity) instance.user).lag = lag;
        Bc.activate(instance, 48000, FRAMES);
        worst: float;
        where := -1;
        first := 0;
        while first < 16000 {
            ins, outs: [2] [FRAMES] float;
            for ch: 0..1 for i: 0..FRAMES - 1 ins[ch][i] = wave_at(first + i, ch);
            ip := *float.[ins[0].data, ins[1].data];
            op := *float.[outs[0].data, outs[1].data];
            Bc.with_audio_context(instance, #code {
                runner := Bc.begin_block(instance, FRAMES, ip, op);
                for switch: int.[ON_AT, OFF_AT] if switch >= first && switch < first + FRAMES {
                    e := Bc.Plugin_Event.{kind = .PARAM, param_index = 0, value = ifx switch == ON_AT then 1.0 else 0.0};
                    Bc.advance(*runner, switch - first);
                    Bc.deliver(*runner, *e);
                }
                Bc.finish_block(*runner);
            });
            for ch: 0..1 for i: 0..FRAMES - 1 {
                n := first + i;
                d := abs(outs[ch][i] - ifx n < lag then 0.0 else wave_at(n - lag, ch));
                if d > worst worst = d;
                if d > 1.0e-5 && where < 0 where = n;
            }
            first += FRAMES;
        }
        expect(worst <= 1.0e-5, tprint("a delay of % samples: % from its input at worst, first at sample %", lag, worst, where));
        expect_equal(instance.audio_allocations, 0);
    }
} @test

// Its own sound is silence, so what comes out while it's bypassed is the input's share alone.
Zero :: struct {
    INFO :: Bc.Plugin_Info.{id = "org.jai-libs.test.zero", name = "Zero", vendor = "jai-libs"};
    bypass := false;    @Param(bypass)
    process :: (z: *Zero, block: *Bc.Process_Block) { for out: block.outputs for * out it.* = 0; }
}

// The fade's length at rates where rounding and truncating differ: N = round(rate / 100), and its k-th sample is k/N.
the_fade_is_a_hundredth_of_a_second_at_every_rate :: (t: *Test) {
    for rate: float64.[8000, 11025, 22050, 44100, 48000, 88200, 96000, 192000, 7350, 4410] {
        class := Bc.make_plugin_class(Zero);
        instance := Bc.create_instance(*class);
        defer Bc.destroy_instance(instance);
        Bc.activate(instance, rate, 512);
        N := cast(int) floor(rate / 100 + 0.5);     // 4410 Hz: 44.1, so 44; 7350 Hz: 73.5, so 74
        S :: 37;
        failures := 0;
        first := 0;
        while first < S + N + 100 {
            ins, outs: [2] [512] float;
            for ch: 0..1 for i: 0..511 ins[ch][i] = 1;
            ip := *float.[ins[0].data, ins[1].data];
            op := *float.[outs[0].data, outs[1].data];
            Bc.with_audio_context(instance, #code {
                runner := Bc.begin_block(instance, 512, ip, op);
                if S >= first && S < first + 512 {
                    e := Bc.Plugin_Event.{kind = .PARAM, param_index = 0, value = 1};
                    Bc.advance(*runner, S - first);
                    Bc.deliver(*runner, *e);
                }
                Bc.finish_block(*runner);
            });
            for ch: 0..1 for i: 0..511 {
                n := first + i;
                want := ifx n < S then 0.0 else cast(float) min(n - S + 1, N) / cast(float) N;
                if abs(outs[ch][i] - want) > 1.0e-6 {
                    if failures < 3 print("% Hz: sample % is %, not %\n", rate, n, outs[ch][i], want);
                    failures += 1;
                }
            }
            first += 512;
        }
        expect(failures == 0, tprint("% Hz: % samples off the fade of % samples", rate, failures, N));
    }
} @test

// A note effect a fifth up, for note ons and offs: every note that goes out ends, whichever way a bypass went between
// its on and its off.
Transposer :: struct {
    INFO :: Bc.Plugin_Info.{id = "org.jai-libs.test.transposer", name = "Transposer", vendor = "jai-libs", kind = .NOTE_EFFECT, audio_inputs = 0, audio_outputs = 0};
    bypass := false;    @Param(bypass)
    event :: (t: *Transposer, e: *Bc.Plugin_Event, block: *Bc.Process_Block) {
        if e.kind != .NOTE_ON && e.kind != .NOTE_OFF return;
        up := e.*;
        up.note.key += 7;
        Bc.send_event(block, up);
    }
    process :: (t: *Transposer, block: *Bc.Process_Block) {}
}

// A synth that sends NOTE_END when a voice has ended, as CLAP's hosts want, and counts what it hears. It also sends each
// note an octave up, to a synth after it.
Voicer :: struct {
    INFO :: Bc.Plugin_Info.{id = "org.jai-libs.test.voicer", name = "Voicer", vendor = "jai-libs", kind = .INSTRUMENT, audio_inputs = 0, audio_outputs = 1, note_output = true};
    bypass := false;    @Param(bypass)
    ons, offs: int;
    event :: (v: *Voicer, e: *Bc.Plugin_Event, block: *Bc.Process_Block) {
        if e.kind == .NOTE_ON || e.kind == .NOTE_OFF {
            up := e.*;
            up.note.key += 12;
            Bc.send_event(block, up);
        }
        if e.kind == .NOTE_ON v.ons += 1;
        if e.kind == .NOTE_OFF {
            v.offs += 1;
            ended := e.*;
            ended.kind = .NOTE_END;
            Bc.send_event(block, ended);        // no release: its voice ends with its note off
        }
    }
    process :: (v: *Voicer, block: *Bc.Process_Block) { for * block.outputs[0] it.* = 0.25; }
}

Sent :: struct { events: [..] Bc.Plugin_Event; }

collect :: (data: *void, e: *Bc.Plugin_Event) -> bool {
    array_add(*(cast(*Sent) data).events, e.*);
    return true;
}

// One block of 16 samples with one note event at sample 3.
one_note :: (instance: *Bc.Plugin_Instance, sent: *Sent, kind: Bc.Plugin_Event_Kind, key: s16, note_id: s32 = -1) {
    output := Bc.Event_Output.{sent, collect};
    out: [16] float;
    pointers := *float.[out.data];
    outs: [] *float = pointers;
    if !instance.class.info.audio_outputs outs.count = 0;
    Bc.with_audio_context(instance, #code {
        runner := Bc.begin_block(instance, 16, .[], outs, *output);
        if kind != .PARAM {
            e := Bc.Plugin_Event.{kind = kind, note = .{note_id = note_id, key = key, velocity = 1}};
            Bc.advance(*runner, 3);
            Bc.deliver(*runner, *e);
        }
        Bc.finish_block(*runner);
    });
}

still_on :: (events: [] Bc.Plugin_Event) -> int {
    held: [128] int;
    for events {
        if it.kind == .NOTE_ON held[it.note.key] += 1;
        if it.kind == .NOTE_OFF held[it.note.key] -= 1;
    }
    stuck := 0;
    for held if it > 0 { print("key % is still on\n", it_index); stuck += 1; }
    return stuck;
}

no_note_hangs_across_a_bypass :: (t: *Test) {
    class := Bc.make_plugin_class(Transposer);
    instance := Bc.create_instance(*class);
    defer Bc.destroy_instance(instance);
    Bc.activate(instance, 48000, 16);
    sent: Sent;
    sent.events.allocator = context.allocator;      // the heap: the audio thread's temporary storage is gone after each block
    defer array_free(sent.events);
    // On before, off while bypassed: the off goes to the plugin, which ends its 67.
    // On before, off while bypassed: the plugin's 67 ends where the bypass begins, and the off is dropped.
    one_note(instance, *sent, .NOTE_ON, 60);
    Bc.request_param(instance, 0, 1);
    one_note(instance, *sent, .NOTE_OFF, 60);
    // On while bypassed, off after: the off passes as its on did.
    one_note(instance, *sent, .NOTE_ON, 62);
    Bc.request_param(instance, 0, 0);
    one_note(instance, *sent, .NOTE_OFF, 62);
    expect_equal(still_on(sent.events), 0);
    keys: [..] s16;
    keys.allocator = temp;
    for sent.events array_add(*keys, it.note.key);
    expect(keys.count == 4 && keys[0] == 67 && keys[1] == 67 && keys[2] == 62 && keys[3] == 62, tprint("keys out: %", keys));

    // On before, held through a bypass and back: its note ends where the bypass begins, and its off is dropped.
    sent.events.count = 0;
    one_note(instance, *sent, .NOTE_ON, 64);
    Bc.request_param(instance, 0, 1);
    one_note(instance, *sent, .PARAM, 0);
    Bc.request_param(instance, 0, 0);
    one_note(instance, *sent, .PARAM, 0);
    one_note(instance, *sent, .NOTE_OFF, 64);
    expect_equal(still_on(sent.events), 0);
    expect(sent.events.count == 2 && sent.events[1].kind == .NOTE_OFF && sent.events[1].note.key == 71 && sent.events[1].time == 0, tprint("% events", sent.events.count));
} @test

// A voice that a bypass silences is ended for the host with its note id, once, and its note off later finds nothing.
a_bypassed_instruments_voices_end :: (t: *Test) {
    class := Bc.make_plugin_class(Voicer);
    instance := Bc.create_instance(*class);
    defer Bc.destroy_instance(instance);
    Bc.activate(instance, 1000, 16);        // a fade of 10 samples, within one block
    v := cast(*Voicer) instance.user;
    sent: Sent;
    sent.events.allocator = context.allocator;      // the heap: the audio thread's temporary storage is gone after each block
    defer array_free(sent.events);
    one_note(instance, *sent, .NOTE_ON, 60, note_id = 5);
    Bc.request_param(instance, 0, 1);
    one_note(instance, *sent, .PARAM, 0);   // the fade, to its end
    one_note(instance, *sent, .PARAM, 0);   // bypassed: not called
    ends := 0;
    for sent.events if it.kind == .NOTE_END { ends += 1; expect(it.note.key == 60 && it.note.note_id == 5); }
    expect_equal(ends, 1);
    Bc.request_param(instance, 0, 0);
    one_note(instance, *sent, .PARAM, 0);
    one_note(instance, *sent, .NOTE_OFF, 60, note_id = 5);
    expect_equal(v.offs, 0);        // reset when it came back: the off has nothing to end
    ends = 0;
    for sent.events if it.kind == .NOTE_END ends += 1;
    expect_equal(ends, 1);
    expect_equal(still_on(sent.events), 0);     // its 72 was ended when it was reset
} @test

// A note that starts on the sample where the plugin comes back, or at the start of the block after the one in which
// it came back, is heard, and isn't ended by the reset that comes with the return: the reset is first.
a_note_on_the_return_sample_lives :: (t: *Test) {
    for across: bool.[false, true] {
        class := Bc.make_plugin_class(Voicer);
        instance := Bc.create_instance(*class);
        defer Bc.destroy_instance(instance);
        Bc.activate(instance, 1000, 16);
        v := cast(*Voicer) instance.user;
        sent: Sent;
        sent.events.allocator = context.allocator;
        defer array_free(sent.events);
        Bc.request_param(instance, 0, 1);
        one_note(instance, *sent, .PARAM, 0);
        one_note(instance, *sent, .PARAM, 0);       // asleep now
        output := Bc.Event_Output.{*sent, collect};
        out: [16] float;
        Bc.with_audio_context(instance, #code {
            runner := Bc.begin_block(instance, 16, .[], *float.[out.data], *output);
            e := Bc.Plugin_Event.{kind = .PARAM, param_index = 0, value = 0};
            back_at := ifx across then 16 else 5;
            Bc.advance(*runner, back_at);
            Bc.deliver(*runner, *e);
            if !across {
                on := Bc.Plugin_Event.{kind = .NOTE_ON, note = .{note_id = 9, key = 60, velocity = 1}};
                Bc.deliver(*runner, *on);
            }
            Bc.finish_block(*runner);
        });
        if across one_note(instance, *sent, .NOTE_ON, 60, note_id = 9);
        one_note(instance, *sent, .PARAM, 0);
        one_note(instance, *sent, .NOTE_OFF, 60, note_id = 9);
        expect_equal(v.ons, 1);
        expect_equal(v.offs, 1, tprint("across a block: %", across));
        offs := 0;
        for sent.events if it.kind == .NOTE_OFF && it.note.key == 72 { offs += 1; expect_equal(it.time, 3); }
        expect_equal(offs, 1);
        expect_equal(still_on(sent.events), 0);
    }
} @test

// Two voices of one key: the plugin's own NOTE_END for one leaves the other, which the core ends when it's bypassed.
the_right_voice_of_a_key_is_ended :: (t: *Test) {
    class := Bc.make_plugin_class(Voicer);
    instance := Bc.create_instance(*class);
    defer Bc.destroy_instance(instance);
    Bc.activate(instance, 1000, 16);
    sent: Sent;
    sent.events.allocator = context.allocator;
    defer array_free(sent.events);
    one_note(instance, *sent, .NOTE_ON, 60, note_id = 1);
    one_note(instance, *sent, .NOTE_ON, 60, note_id = 2);
    one_note(instance, *sent, .NOTE_OFF, 60, note_id = 1);      // the plugin ends voice 1 itself
    Bc.request_param(instance, 0, 1);
    one_note(instance, *sent, .PARAM, 0);
    ends: [3] int;
    for sent.events if it.kind == .NOTE_END && it.note.note_id >= 1 && it.note.note_id <= 2 ends[it.note.note_id] += 1;
    expect(ends[1] == 1 && ends[2] == 1, tprint("NOTE_END for voice 1: %, for voice 2: %", ends[1], ends[2]));
} @test

// An arpeggiator-like note effect that plays a note an octave up from `process`, and forgets its notes in `reset`.
Octaver :: struct {
    INFO :: Bc.Plugin_Info.{id = "org.jai-libs.test.octaver", name = "Octaver", vendor = "jai-libs", kind = .NOTE_EFFECT, audio_inputs = 0, audio_outputs = 0};
    bypass := false;    @Param(bypass)
    held, playing: [128] bool;
    reset :: (o: *Octaver) { for * o.held it.* = false; for * o.playing it.* = false; }
    event :: (o: *Octaver, e: *Bc.Plugin_Event, block: *Bc.Process_Block) {
        if e.kind == .NOTE_ON o.held[e.note.key] = true;
        if e.kind == .NOTE_OFF o.held[e.note.key] = false;
    }
    process :: (o: *Octaver, block: *Bc.Process_Block) {
        for k: 0..115 {
            if o.held[k] && !o.playing[k] { o.playing[k] = true; Bc.send_event(block, .{kind = .NOTE_ON, note = .{key = cast(s16) (k + 12), velocity = 1}}); }
            if !o.held[k] && o.playing[k] { o.playing[k] = false; Bc.send_event(block, .{kind = .NOTE_OFF, note = .{key = cast(s16) (k + 12)}}); }
        }
    }
}

// A note effect's own notes end where the bypass begins; it's reset when it comes back, so it plays a note again.
a_note_effect_starts_afresh_after_a_bypass :: (t: *Test) {
    class := Bc.make_plugin_class(Octaver);
    instance := Bc.create_instance(*class);
    defer Bc.destroy_instance(instance);
    Bc.activate(instance, 48000, 16);
    sent: Sent;
    sent.events.allocator = context.allocator;
    defer array_free(sent.events);
    one_note(instance, *sent, .NOTE_ON, 60);
    one_note(instance, *sent, .PARAM, 0);
    Bc.request_param(instance, 0, 1);
    one_note(instance, *sent, .PARAM, 0);       // 72 ends here
    one_note(instance, *sent, .NOTE_OFF, 60);   // dropped: its note has ended
    Bc.request_param(instance, 0, 0);
    one_note(instance, *sent, .PARAM, 0);       // back, reset
    one_note(instance, *sent, .NOTE_ON, 60);    // 60 again: 72 again
    one_note(instance, *sent, .NOTE_OFF, 60);
    one_note(instance, *sent, .PARAM, 0);
    ons, offs := 0, 0;
    for sent.events if it.note.key == 72 { if it.kind == .NOTE_ON ons += 1; if it.kind == .NOTE_OFF offs += 1; }
    expect(ons == 2 && offs == 2, tprint("72: % ons, % offs", ons, offs));
    expect_equal(still_on(sent.events), 0);
} @test

// An instrument that never sends NOTE_END.
Quiet :: struct {
    INFO :: Bc.Plugin_Info.{id = "org.jai-libs.test.quiet", name = "Quiet", vendor = "jai-libs", kind = .INSTRUMENT, audio_inputs = 0, audio_outputs = 1};
    bypass := false;    @Param(bypass)
    process :: (q: *Quiet, block: *Bc.Process_Block) { for * block.outputs[0] it.* = 0; }
}

// More notes than MAX_TRACKED_VOICES, all released: a voice held after them still gets its NOTE_END, as it takes the
// place of the oldest released one. And a voice by its id: releasing one of two on a key leaves the other's.
voices_beyond_the_limit_and_by_id :: (t: *Test) {
    class := Bc.make_plugin_class(Quiet);
    instance := Bc.create_instance(*class);
    defer Bc.destroy_instance(instance);
    Bc.activate(instance, 1000, 16);
    sent: Sent;
    sent.events.allocator = context.allocator;
    defer array_free(sent.events);
    for 0..299 {
        one_note(instance, *sent, .NOTE_ON, cast(s16) (it % 100), note_id = cast(s32) (1000 + it));
        one_note(instance, *sent, .NOTE_OFF, cast(s16) (it % 100), note_id = cast(s32) (1000 + it));
    }
    one_note(instance, *sent, .NOTE_ON, 100, note_id = 1);
    one_note(instance, *sent, .NOTE_ON, 100, note_id = 2);
    Bc.request_param(instance, 0, 1);
    one_note(instance, *sent, .PARAM, 0);
    ends: [3] int;
    others := 0;
    for sent.events if it.kind == .NOTE_END { if it.note.note_id == 1 || it.note.note_id == 2 ends[it.note.note_id] += 1; else others += 1; }
    expect(ends[1] == 1 && ends[2] == 1, tprint("held voices: % and % NOTE_ENDs", ends[1], ends[2]));
    expect_equal(others, MAX_TRACKED_VOICES_IN_TEST - 2);     // the most recent released ones, which may still sound
} @test
MAX_TRACKED_VOICES_IN_TEST :: 256;

// A plugin's own NOTE_END ends the voice with its id, so the other of the key gets the core's.
W_Long_Again :: struct {
    INFO :: Bc.Plugin_Info.{id = "org.jai-libs.test.long", name = "Long", vendor = "jai-libs", kind = .INSTRUMENT, audio_inputs = 0, audio_outputs = 1};
    bypass := false;    @Param(bypass)
    event :: (l: *W_Long_Again, e: *Bc.Plugin_Event, block: *Bc.Process_Block) {
        if e.kind == .NOTE_OFF { ended := e.*; ended.kind = .NOTE_END; Bc.send_event(block, ended); }
    }
    process :: (l: *W_Long_Again, block: *Bc.Process_Block) { for * block.outputs[0] it.* = 0; }
}

the_plugins_note_end_is_by_id :: (t: *Test) {
    class := Bc.make_plugin_class(W_Long_Again);
    instance := Bc.create_instance(*class);
    defer Bc.destroy_instance(instance);
    Bc.activate(instance, 1000, 16);
    sent: Sent;
    sent.events.allocator = context.allocator;
    defer array_free(sent.events);
    one_note(instance, *sent, .NOTE_ON, 60, note_id = 1);
    one_note(instance, *sent, .NOTE_ON, 60, note_id = 2);
    one_note(instance, *sent, .NOTE_OFF, 60, note_id = 2);      // the younger, ended by the plugin
    Bc.request_param(instance, 0, 1);
    one_note(instance, *sent, .PARAM, 0);
    ends: [3] int;
    for sent.events if it.kind == .NOTE_END && it.note.note_id >= 1 && it.note.note_id <= 2 ends[it.note.note_id] += 1;
    expect(ends[1] == 1 && ends[2] == 1, tprint("NOTE_ENDs: % for id 1, % for id 2", ends[1], ends[2]));
} @test

// Two voices of one key with no note id (VST3's -1, or MIDI), told apart here by their ports: a note off releases the
// older, the plugin's NOTE_END with no id ends the older, and so the core's NOTE_END at the bypass is the newer's.
a_note_end_with_no_id_ends_the_oldest_voice :: (t: *Test) {
    class := Bc.make_plugin_class(W_Long_Again);
    instance := Bc.create_instance(*class);
    defer Bc.destroy_instance(instance);
    Bc.activate(instance, 1000, 16);
    sent: Sent;
    sent.events.allocator = context.allocator;
    defer array_free(sent.events);
    output := Bc.Event_Output.{*sent, collect};
    out: [16] float;
    Bc.with_audio_context(instance, #code {
        runner := Bc.begin_block(instance, 16, .[], *float.[out.data], *output);
        older := Bc.Plugin_Event.{kind = .NOTE_ON, note = .{note_id = -1, port = 0, key = 60, velocity = 1}};
        newer := Bc.Plugin_Event.{kind = .NOTE_ON, note = .{note_id = -1, port = 1, key = 60, velocity = 1}};
        off := Bc.Plugin_Event.{kind = .NOTE_OFF, note = .{note_id = -1, port = 0, key = 60}};
        Bc.advance(*runner, 2); Bc.deliver(*runner, *older);
        Bc.advance(*runner, 4); Bc.deliver(*runner, *newer);
        Bc.advance(*runner, 6); Bc.deliver(*runner, *off);       // the plugin answers with NOTE_END, no id
        Bc.finish_block(*runner);
    });
    Bc.request_param(instance, 0, 1);
    one_note(instance, *sent, .PARAM, 0);
    ports: [..] s16;
    ports.allocator = temp;
    for sent.events if it.kind == .NOTE_END array_add(*ports, it.note.port);
    // The plugin's own, for port 0, then the core's, which must be the newer voice's, on port 1.
    expect(ports.count == 2 && ports[1] == 1, tprint("NOTE_END ports: %", ports));
} @test

// What the allocator allows follows the block, as `block.offline` does, not a change the main thread makes within it.
the_allocator_follows_the_blocks_offline :: (t: *Test) {
    expect(Bc.audio_allocation_policy == .STOP, "the policy isn't STOP, so this shows nothing");
    class := Bc.make_plugin_class(Hungry);
    instance := Bc.create_instance(*class);
    defer Bc.destroy_instance(instance);
    Bc.activate(instance, 48000, 16);
    Bc.set_offline(instance, true);
    input, output: [16] float;
    Bc.with_audio_context(instance, #code {
        runner := Bc.begin_block(instance, 16, *float.[input.data], *float.[output.data]);
        Bc.advance(*runner, 8);
        Bc.set_offline(instance, false);    // as from the main thread, within the block: it's still offline
        Bc.advance(*runner, 8);
        Bc.finish_block(*runner);           // the second stretch allocates: the block said offline
    });
    expect_equal(instance.audio_allocations, 4);
} @test

// ---- Through the formats

Seen :: struct {
    blocks: int;
    resets: int;
    offline: bool;
    bypassed: bool;
    allocations: s64;
    format: [16] u8;
    name: [64] u8;
    version: [16] u8;
}

bypass_clap_path :: () -> string { return build("tests/bypass/build.jai", "tests/bypass/Bypass.clap"); }
bypass_lv2_path :: () -> string { bypass_clap_path(); return tprint("%../tests/bypass/Bypass.lv2", #filepath); }

seen_in :: (library: Shared_Library) -> *Seen {
    get := cast(() -> *Seen #c_call) find_symbol(library, "bypass_test_seen");
    assert(get != null, "the plugin exports no bypass_test_seen");
    return get();
}

c_text :: (bytes: [] u8) -> string {
    n := 0;
    while n < bytes.count && bytes[n] n += 1;
    return .{n, bytes.data};
}

FORMAT_RATE :: 48000.0;
FORMAT_DELAY :: 48;        // floor(48000 / 1000)
FORMAT_FADE :: 480;        // 48000 * 0.01
FORMAT_BLOCK :: 512;

// `blocks` host blocks of the plugin at 48 kHz, switched to bypass at sample `on` of the whole run by `switch`, which
// runs before the block that has it; the outputs checked against the rule.
Runner :: #type (data: *void, block: int, first: int) -> [2] [] float;

check_bypass_fade :: (format: string, blocks: int, on: int, run: Runner, data: *void) {
    failures := 0;
    for b: 0..blocks - 1 {
        first := b * FORMAT_BLOCK;
        outputs := run(data, b, first);
        for ch: 0..1 for i: 0..FORMAT_BLOCK - 1 {
            n := first + i;
            delayed := ifx n < FORMAT_DELAY then 0.0 else input_at(n - FORMAT_DELAY, ch);
            share := input_share(n, on, -1, FORMAT_FADE);
            want := 0.5 * delayed * (1 - share) + delayed * share;
            if !near(outputs[ch][i], want) {
                if failures < 5 print("%: sample % of channel %: % and not %\n", format, n, ch, outputs[ch][i], want);
                failures += 1;
            }
        }
    }
    expect(failures == 0, tprint("%: % samples aren't as the bypass's rule says", format, failures));
}

the_run :: (first: int) -> [2] [] float, [2] [] float {
    inputs, outputs: [2] [] float;
    for ch: 0..1 {
        inputs[ch] = NewArray(FORMAT_BLOCK, float,, temp);
        outputs[ch] = NewArray(FORMAT_BLOCK, float,, temp);
        for i: 0..FORMAT_BLOCK - 1 inputs[ch][i] = input_at(first + i, ch);
    }
    return inputs, outputs;
}

bypass_in_every_format :: (t: *Test) {
    begin_building(t);
    clap_bypass_offline_and_host();
    vst3_bypass_offline_and_host();
    lv2_bypass_offline_and_host();
} @test

SWITCH_ON :: 700;      // in the second block, so the fade runs on into the third, and ends in it (at 1179)

clap_bypass_offline_and_host :: () {
    library, error := open_clap(bypass_clap_path());
    defer close(*library);
    assert(error == "", "%", error);
    seen := seen_in(library.shared);
    plugin, plugin_error := create_plugin(*library, "org.jai-libs.audio-plugin.bypass", FORMAT_RATE, FORMAT_BLOCK);
    defer close(*plugin);
    assert(plugin_error == "", "%", plugin_error);
    bypass := plugin.params[find_param(plugin, "Bypass")];
    expect((bypass.flags & cast(u32) C.CLAP_PARAM.IS_BYPASS) != 0);

    seen.* = .{};
    check_bypass_fade("CLAP", 4, SWITCH_ON, (data: *void, block: int, first: int) -> [2] [] float {
        p := cast(*Clap_Instance) data;
        if block == 1 set_param(p.*, p.params[find_param(p.*, "Bypass")].id, 1, SWITCH_ON - first);
        inputs, outputs := the_run(first);
        expect(process(p.*, inputs, outputs));
        return outputs;
    }, *plugin);
    expect_equal(seen.resets, 0);      // it hasn't come back yet
    expect(seen.bypassed);
    blocks := seen.blocks;
    inputs, outputs := the_run(0);
    expect(process(plugin, inputs, outputs));
    expect_equal(seen.blocks, blocks);      // bypassed: not called
    expect_equal(c_text(seen.format), "CLAP");
    expect_equal(c_text(seen.name), "audio-plugin test host");
    expect_equal(c_text(seen.version), "1.0");

    // Offline: said, and allocating doesn't stop it.
    set_param(plugin, bypass.id, 0);
    expect(process(plugin, inputs, outputs));
    expect(!seen.offline);
    expect(set_render_mode(plugin, true));
    set_param(plugin, plugin.params[find_param(plugin, "Allocate")].id, 1);
    expect(process(plugin, inputs, outputs));
    expect(seen.offline);
    expect(seen.allocations >= 2, tprint("% allocations counted", seen.allocations));
    set_param(plugin, plugin.params[find_param(plugin, "Allocate")].id, 0);
    expect(set_render_mode(plugin, false));
    expect(process(plugin, inputs, outputs));
    expect(!seen.offline);
}

vst3_bypass_offline_and_host :: () {
    library, error := open_vst3(vst3_beside(bypass_clap_path()));
    defer close(*library);
    assert(error == "", "%", error);
    seen := seen_in(library.shared);
    plugin, plugin_error := create_plugin(*library, library.classes[0].cid, FORMAT_RATE, FORMAT_BLOCK);
    defer close(*plugin);
    assert(plugin_error == "", "%", plugin_error);
    bypass_id, allocate_id: u32;
    found := 0;
    for plugin.params {
        if it.flags & 0x10000 { bypass_id = it.id; found += 1; }       // kIsBypass
        if it.title == "Allocate" allocate_id = it.id;
    }
    expect_equal(found, 1);

    seen.* = .{};
    Ids :: struct { plugin: *Vst3_Instance; bypass: u32; }
    ids := Ids.{*plugin, bypass_id};
    check_bypass_fade("VST3", 4, SWITCH_ON, (data: *void, block: int, first: int) -> [2] [] float {
        ids := cast(*Ids) data;
        if block == 1 set_param(ids.plugin.*, ids.bypass, 1, SWITCH_ON - first);
        inputs, outputs := the_run(first);
        expect(process(ids.plugin.*, inputs, outputs));
        return outputs;
    }, *ids);
    expect_equal(seen.resets, 0);      // it hasn't come back yet
    expect_equal(c_text(seen.format), "VST3");
    expect_equal(c_text(seen.name), "audio-plugin test host");     // its IHostApplication's getName
    expect_equal(c_text(seen.version), "");

    inputs, outputs := the_run(0);
    set_param(plugin, bypass_id, 0);
    expect(process(plugin, inputs, outputs));
    expect(!seen.offline);
    set_process_mode(plugin, .kOffline);
    set_param(plugin, allocate_id, 1);
    expect(process(plugin, inputs, outputs));
    expect(seen.offline);
    expect(seen.allocations >= 2, tprint("% allocations counted", seen.allocations));
    set_param(plugin, allocate_id, 0);
    expect(process(plugin, inputs, outputs));
    set_process_mode(plugin, .kPrefetch);       // real time, as JUCE has it
    expect(process(plugin, inputs, outputs));
    expect(!seen.offline);
}

lv2_bypass_offline_and_host :: () {
    library, error := open_lv2(bypass_lv2_path());
    defer close(*library);
    assert(error == "", "%", error);
    seen := seen_in(library.shared);
    enabled := find_port(*library, "enabled");
    freewheel := find_port(*library, "freewheel");
    assert(enabled != null && freewheel != null, "no enabled or freewheel port");
    expect(contains(enabled.properties, "lv2:designation lv2:enabled"));
    expect(enabled.input && enabled.control && enabled.default_value == 1);
    expect(contains(freewheel.properties, "lv2:designation lv2:freeWheeling"));
    expect(freewheel.input && freewheel.control && freewheel.default_value == 0);
    expect(find_port(*library, "bypass") != null, "the bypass parameter's own port is gone");

    plugin, plugin_error := create_lv2_plugin(*library, FORMAT_RATE, FORMAT_BLOCK);
    defer close(*plugin);
    assert(plugin_error == "", "%", plugin_error);
    // LV2's controls change at a run's start: the switch is at the second block's first sample.
    seen.* = .{};
    check_bypass_fade("LV2", 4, FORMAT_BLOCK, (data: *void, block: int, first: int) -> [2] [] float {
        p := cast(*Lv2_Host_Plugin) data;
        if block == 1 set_control(p.*, "enabled", 0);
        inputs, outputs := the_run(first);
        process(p.*, inputs, outputs);
        return outputs;
    }, *plugin);
    expect_equal(seen.resets, 0);      // it hasn't come back yet
    expect_equal(c_text(seen.format), "LV2");
    expect_equal(c_text(seen.name), "");

    inputs, outputs := the_run(0);
    set_control(plugin, "enabled", 1);
    process(plugin, inputs, outputs);
    expect(!seen.bypassed && !seen.offline);
    set_control(plugin, "freewheel", 1);
    set_control(plugin, "allocate", 1);
    process(plugin, inputs, outputs);
    expect(seen.offline);
    expect(seen.allocations >= 2, tprint("% allocations counted", seen.allocations));
    set_control(plugin, "allocate", 0);
    set_control(plugin, "freewheel", 0);
    process(plugin, inputs, outputs);
    expect(!seen.offline);
    // The plugin's own bypass port bypasses as well.
    set_control(plugin, "bypass", 1);
    process(plugin, inputs, outputs);
    expect(seen.bypassed);
}
