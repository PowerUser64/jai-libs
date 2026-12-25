// The core's bypass under an independent check's tests (written by the reviewer of the branch that added the bypass, and kept
// as they were): a delay of 0 to 3000 samples through rapid and random switching and latency changes, the fade at several
// rates, channels and sidechain, notes and MIDI across switches, a NOTE_END for each voice, and the allocator in a flush.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
Vb :: #import "audio-plugin";

// A unity delay of `lag` samples (set before activation), stereo, which reports it. Bypassing it should be inaudible:
// processed or bypassed, the output is the input `lag` late.
V_Unity :: struct {
    INFO :: Vb.Plugin_Info.{id = "org.verify.unity", name = "V_Unity", vendor = "v"};
    bypass := false;    @Param(bypass)
    gain := 1.0;        @Param(min=0,max=2)
    line: [2][4096] float;
    lag: int;
    at: int;
    calls: int;
    events: int;
    latency :: (u: *V_Unity, sample_rate: float64) -> int { return u.lag; }
    reset :: (using u: *V_Unity) { memset(line.data, 0, size_of(type_of(line))); at = 0; }
    event :: (u: *V_Unity, e: *Vb.Plugin_Event, block: *Vb.Process_Block) { u.events += 1; }
    process :: (using u: *V_Unity, block: *Vb.Process_Block) {
        calls += 1;
        for i: 0..block.frames - 1 {
            for ch: 0..1 {
                x := block.inputs[ch][i];
                if lag == 0 { block.outputs[ch][i] = x * gain; continue; }
                block.outputs[ch][i] = line[ch][at] * gain;
                line[ch][at] = x;
            }
            if lag at = (at + 1) % lag;
        }
    }
}

v_signal :: (n: int, ch: int) -> float { return cast(float) sin(0.05 * n + ch) ; }

// Runs `total` samples in blocks of `block`, bypass on at `on` and off at `off`, returns the worst |out - x[n - lag]|
// and the first sample where it's more than 1.0e-4, and the largest jump between samples beyond the v_signal's own.
v_run_unity :: (lag: int, rate: float64, block: int, on: int, off: int, total: int) -> worst: float, where: int, calls: int, allocations: s64 {
    class := Vb.make_plugin_class(V_Unity);
    instance := Vb.create_instance(*class);
    defer Vb.destroy_instance(instance);
    u := cast(*V_Unity) instance.user;
    u.lag = lag;
    Vb.activate(instance, rate, block);
    worst: float; where := -1;
    first := 0;
    while first < total {
        ins, outs: [2] [..] float;
        for ch: 0..1 { array_resize(*ins[ch], block,, temp); array_resize(*outs[ch], block,, temp);
            for i: 0..block - 1 ins[ch][i] = v_signal(first + i, ch); }
        ip := *float.[ins[0].data, ins[1].data];
        op := *float.[outs[0].data, outs[1].data];
        Vb.with_audio_context(instance, #code {
            runner := Vb.begin_block(instance, block, ip, op);
            if on >= first && on < first + block { e := Vb.Plugin_Event.{kind = .PARAM, param_index = 0, value = 1}; Vb.advance(*runner, on - first); Vb.deliver(*runner, *e); }
            if off >= first && off < first + block { e := Vb.Plugin_Event.{kind = .PARAM, param_index = 0, value = 0}; Vb.advance(*runner, off - first); Vb.deliver(*runner, *e); }
            Vb.finish_block(*runner);
        });
        for ch: 0..1 for i: 0..block - 1 {
            n := first + i;
            want := ifx n < lag then 0.0 else v_signal(n - lag, ch);
            d := abs(outs[ch][i] - want);
            if d > worst worst = d;
            if d > 1.0e-4 && where < 0 where = n;
        }
        first += block;
    }
    return worst, where, u.calls, instance.audio_allocations;
}

a_unity_delay_is_bypassed_inaudibly :: (t: *Test) {
    for lag: int.[0, 1, 48, 100, 480, 960, 3000] {
        worst, where, calls, allocations := v_run_unity(lag, 48000, 64, 1000, 8000, 16000);
        print("unity lag %: worst deviation % first at % (bypass on 1000, off 8000); allocations %\n", lag, worst, where, allocations);
        expect(worst < 1.0e-4, tprint("lag %: worst % at %", lag, worst, where));
        expect_equal(allocations, 0);
    }
} @test

// The fade's shape at several rates: a plugin that outputs 0 on input 1 (gain 0, lag 0). Bypassing from sample S, the
// k-th sample (k from 1) is k/N, N = round(rate / 100).
the_fade_is_k_over_n_at_several_rates :: (t: *Test) {
    for rate: float64.[8000, 22050, 44100, 48000, 88200, 96000, 192000] {
        class := Vb.make_plugin_class(V_Unity);
        instance := Vb.create_instance(*class);
        u := cast(*V_Unity) instance.user;
        Vb.request_param(instance, 1, 0);
        Vb.activate(instance, rate, 512);
        N := cast(int) floor(rate / 100 + 0.5);
        S := 37;
        failures := 0; biggest_step: float;
        prev: float = 0;
        total := S + N + 600;
        first := 0;
        while first < total {
            ins, outs: [2] [512] float;
            for ch: 0..1 for i: 0..511 ins[ch][i] = 1;
            ip := *float.[ins[0].data, ins[1].data];
            op := *float.[outs[0].data, outs[1].data];
            Vb.with_audio_context(instance, #code {
                runner := Vb.begin_block(instance, 512, ip, op);
                if S >= first && S < first + 512 { e := Vb.Plugin_Event.{kind = .PARAM, param_index = 0, value = 1}; Vb.advance(*runner, S - first); Vb.deliver(*runner, *e); }
                Vb.finish_block(*runner);
            });
            for i: 0..511 {
                n := first + i;
                want := ifx n < S then 0.0 else cast(float) min(n - S + 1, N) / cast(float) N;
                if abs(outs[0][i] - want) > 1.0e-6 || abs(outs[1][i] - want) > 1.0e-6 { if failures < 3 print("rate %: sample % is % not %\n", rate, n, outs[0][i], want); failures += 1; }
                if n > 0 && abs(outs[0][i] - prev) > biggest_step biggest_step = abs(outs[0][i] - prev);
                prev = outs[0][i];
            }
            first += 512;
        }
        print("rate %: N %, biggest step %, failures %\n", rate, N, biggest_step, failures);
        expect_equal(failures, 0);
        Vb.destroy_instance(instance);
    }
} @test

// A transposer note effect: note on and off both a fifth up. Across a bypass, every note that goes out must end.
V_Transposer :: struct {
    INFO :: Vb.Plugin_Info.{id = "org.verify.transposer", name = "T", vendor = "v", kind = .NOTE_EFFECT, audio_inputs = 0, audio_outputs = 0};
    bypass := false;    @Param(bypass)
    event :: (t: *V_Transposer, e: *Vb.Plugin_Event, block: *Vb.Process_Block) {
        if e.kind != .NOTE_ON && e.kind != .NOTE_OFF return;
        up := e.*;
        up.note.key += 7;
        Vb.send_event(block, up);
    }
    process :: (t: *V_Transposer, block: *Vb.Process_Block) {}
}

notes_across_a_bypass_all_end :: (t: *Test) {
    class := Vb.make_plugin_class(V_Transposer);
    instance := Vb.create_instance(*class);
    defer Vb.destroy_instance(instance);
    Vb.activate(instance, 48000, 16);
    sent: [..] Vb.Plugin_Event;
    sent.allocator = temp;
    output: Vb.Event_Output;
    output.data = *sent;
    output.push = (data: *void, e: *Vb.Plugin_Event) -> bool { array_add(cast(*[..] Vb.Plugin_Event) data, e.*); return true; };
    play :: (kind: Vb.Plugin_Event_Kind, key: s16) #expand {
        Vb.with_audio_context(`instance, #code {
            runner := Vb.begin_block(`instance, 16, .[], .[], *`output);
            e := Vb.Plugin_Event.{kind = kind, note = .{key = key, velocity = 1}};
            Vb.advance(*runner, 3);
            Vb.deliver(*runner, *e);
            Vb.finish_block(*runner);
        });
    }
    play(.NOTE_ON, 60);
    Vb.request_param(instance, 0, 1);
    play(.NOTE_OFF, 60);     // bypassed
    play(.NOTE_ON, 62);      // bypassed
    Vb.request_param(instance, 0, 0);
    play(.NOTE_OFF, 62);     // processed
    held: [128] int;
    for sent {
        print("out: % key %\n", it.kind, it.note.key);
        if it.kind == .NOTE_ON held[it.note.key] += 1;
        if it.kind == .NOTE_OFF held[it.note.key] -= 1;
    }
    stuck := 0;
    for held if it > 0 { print("stuck: key %\n", it_index); stuck += 1; }
    expect_equal(stuck, 0);
} @test

// Parameter changes while bypassed reach the plugin; the state saves them; a sidechain doesn't leak into the dry path;
// 2 in 1 out takes the left; 3 out with 2 in leaves the third silent.
V_Side :: struct {
    INFO :: Vb.Plugin_Info.{id = "org.verify.side", name = "S", vendor = "v", audio_inputs = 2, audio_outputs = 3, sidechain_inputs = 2};
    bypass := true;     @Param(bypass)
    process :: (s: *V_Side, block: *Vb.Process_Block) { for o: block.outputs for * o it.* = 9; }
}

channels_and_sidechain :: (t: *Test) {
    class := Vb.make_plugin_class(V_Side);
    instance := Vb.create_instance(*class);
    defer Vb.destroy_instance(instance);
    Vb.activate(instance, 48000, 8);
    a, b, sa, sb, o1, o2, o3: [8] float;
    for i: 0..7 { a[i] = xx (i + 1); b[i] = -cast(float) (i + 1); sa[i] = 100; sb[i] = 200; o3[i] = 5; }
    Vb.with_audio_context(instance, #code {
        runner := Vb.begin_block(instance, 8, *float.[a.data, b.data], *float.[o1.data, o2.data, o3.data], sidechain = *float.[sa.data, sb.data]);
        Vb.finish_block(*runner);
    });
    for i: 0..7 expect(o1[i] == a[i] && o2[i] == b[i] && o3[i] == 0, tprint("% % % at %", o1[i], o2[i], o3[i], i));
} @test

// ================= round 2 (e1b6dcf8)

// A delay whose length is its `lag` parameter (0..3000), reported as its latency; the event hook reports a change.
V_Var :: struct {
    INFO :: Vb.Plugin_Info.{id = "org.verify.var", name = "Var", vendor = "v"};
    bypass := false;    @Param(bypass)
    lag: int = 48;      @Param(min=0,max=3000)
    line: [2][4096] float;
    w: int;
    latency :: (u: *V_Var, sample_rate: float64) -> int { return u.lag; }
    reset :: (using u: *V_Var) { memset(line.data, 0, size_of(type_of(line))); w = 0; }
    event :: (u: *V_Var, e: *Vb.Plugin_Event, block: *Vb.Process_Block) { if e.kind == .PARAM && e.param_index == 1 Vb.report_latency(block, u.lag); }
    process :: (using u: *V_Var, block: *Vb.Process_Block) {
        for i: 0..block.frames - 1 {
            for ch: 0..1 {
                line[ch][w] = block.inputs[ch][i];
                block.outputs[ch][i] = line[ch][(w - lag + 4096) % 4096];
            }
            w = (w + 1) % 4096;
        }
    }
}

V_Switch :: struct { at: int; param: s32; value: float64; }

// Runs `total` samples in blocks of `block`, with the switches; returns the worst |out - x[n - lag_at(n)]| over samples
// where `check(n)` and the first such sample.
v_run_var :: (lag: int, block: int, total: int, switches: [] V_Switch, want_lag: (n: int) -> int, skip_before := -1, skip_until := -1) -> worst: float, where: int {
    class := Vb.make_plugin_class(V_Var);
    instance := Vb.create_instance(*class);
    defer Vb.destroy_instance(instance);
    Vb.request_param(instance, 1, xx lag);
    Vb.activate(instance, 48000, block);
    worst: float; where := -1;
    first := 0;
    while first < total {
        ins, outs: [2] [..] float;
        for ch: 0..1 { array_resize(*ins[ch], block,, temp); array_resize(*outs[ch], block,, temp);
            for i: 0..block - 1 ins[ch][i] = v_signal(first + i, ch); }
        ip := *float.[ins[0].data, ins[1].data];
        op := *float.[outs[0].data, outs[1].data];
        Vb.with_audio_context(instance, #code {
            runner := Vb.begin_block(instance, block, ip, op);
            for s: switches if s.at >= first && s.at < first + block {
                e := Vb.Plugin_Event.{kind = .PARAM, param_index = s.param, value = s.value};
                Vb.advance(*runner, s.at - first); Vb.deliver(*runner, *e);
            }
            Vb.finish_block(*runner);
        });
        for ch: 0..1 for i: 0..block - 1 {
            n := first + i;
            if n >= skip_before && n < skip_until continue;
            L := want_lag(n);
            want := ifx n < L then 0.0 else v_signal(n - L, ch);
            d := abs(outs[ch][i] - want);
            if d > worst worst = d;
            if d > 1.0e-5 && where < 0 where = n;
        }
        first += block;
    }
    return worst, where;
}

fixed_lag: int;
lag_fixed :: (n: int) -> int { return fixed_lag; }

rapid_toggles_of_a_pure_delay_leave_no_trace :: (t: *Test) {
    patterns: [..] [..] V_Switch;
    patterns.allocator = temp;
    // every block, every 7 samples, every 300 (under the fade), every 700 (over the fade, under L=960), random
    for period: int.[64, 7, 300, 700, 2000] {
        p: [..] V_Switch;
        p.allocator = temp;
        v := 1.0;
        n := 100;
        while n < 20000 { array_add(*p, .{n, 0, v}); v = 1 - v; n += period; }
        array_add(*patterns, p);
    }
    rand: u64 = 12345;
    for 1..5 {
        p: [..] V_Switch;
        p.allocator = temp;
        n := 50; v := 1.0;
        while n < 20000 { array_add(*p, .{n, 0, v}); v = 1 - v; rand = rand * 6364136223846793005 + 1442695040888963407; n += 1 + cast(int) ((rand >> 33) % 1500); }
        array_add(*patterns, p);
    }
    for lag: int.[0, 1, 48, 479, 480, 481, 960, 3000] for block: int.[64, 512] for p, pi: patterns {
        fixed_lag = lag;
        worst, where := v_run_var(lag, block, 24000, p, lag_fixed);
        if worst > 1.0e-5 print("lag % block % pattern %: worst % at %\n", lag, block, pi, worst, where);
        expect(worst <= 1.0e-5, tprint("lag % block % pattern %: worst % at %", lag, block, pi, worst, where));
    }
} @test

// Latency changes while bypassed: after the plugin is back and the fade is done, the output is the input at the new lag.
latency_changed_while_bypassed :: (t: *Test) {
    for pair: [2] int.[.[960, 100], .[100, 960], .[480, 0], .[0, 300]] {
        from := pair[0]; to := pair[1];
        sw := V_Switch.[.{1000, 0, 1}, .{3000, 1, xx to}, .{6000, 0, 0}];
        fixed_lag = to;
        // After the plugin is back: 6000 + warmup + fade (<= 3000 + 480). Before 1000: the old lag.
        worst, where := v_run_var(from, 64, 14000, sw, lag_fixed, 0, 6000 + max(from, to) + 481);
        print("lag % -> % while bypassed: after the return, worst % at %\n", from, to, worst, where);
        expect(worst <= 1.0e-5, tprint("% -> %: worst % at %", from, to, worst, where));
    }
} @test

// --- notes

V_Ev :: struct { kind: Vb.Plugin_Event_Kind; key: s16; channel: s16; id: s32; midi: [3] u8; time: s32; block: int; }

// A note effect that moves notes up 7 keys, to channel + 1, and gives them note id + 1000; MIDI: CCs pass, notes move.
V_Mover :: struct {
    INFO :: Vb.Plugin_Info.{id = "org.verify.mover", name = "M", vendor = "v", kind = .NOTE_EFFECT, audio_inputs = 0, audio_outputs = 0};
    bypass := false;    @Param(bypass)
    event :: (t: *V_Mover, e: *Vb.Plugin_Event, block: *Vb.Process_Block) {
        if e.kind == .NOTE_ON || e.kind == .NOTE_OFF {
            up := e.*; up.note.key += 7; up.note.channel = (up.note.channel + 1) % 16; if up.note.note_id >= 0 up.note.note_id += 1000;
            Vb.send_event(block, up);
        } else if e.kind == .MIDI {
            m := e.*;
            s := m.midi[0] & 0xF0;
            if s == 0x80 || s == 0x90 m.midi[1] += 7;
            Vb.send_event(block, m);
        }
    }
    process :: (t: *V_Mover, block: *Vb.Process_Block) {}
}

// An instrument with a voice per note (of any key, several per key), ending each with a NOTE_END 10 samples after its
// off, in process. Counts what it heard.
V_Synth :: struct {
    INFO :: Vb.Plugin_Info.{id = "org.verify.synth", name = "Y", vendor = "v", kind = .INSTRUMENT, audio_inputs = 0, audio_outputs = 1};
    bypass := false;    @Param(bypass)
    Voice :: struct { on: bool; releasing: int; note: Vb.Plugin_Note; }
    voices: [32] Voice;
    reset :: (s: *V_Synth) { for * s.voices it.on = false; }
    event :: (s: *V_Synth, e: *Vb.Plugin_Event, block: *Vb.Process_Block) {
        if e.kind == .NOTE_ON { for * s.voices if !it.on { it.on = true; it.releasing = -1; it.note = e.note; break; } }
        if e.kind == .NOTE_OFF { for * s.voices if it.on && it.releasing < 0 && it.note.key == e.note.key && it.note.channel == e.note.channel && (e.note.note_id < 0 || e.note.note_id == it.note.note_id) { it.releasing = 10; break; } }
    }
    process :: (s: *V_Synth, block: *Vb.Process_Block) {
        for * s.voices if it.on && it.releasing >= 0 {
            it.releasing -= block.frames;
            if it.releasing <= 0 { it.on = false; Vb.send_event(block, .{kind = .NOTE_END, note = it.note}); }
        }
        for * block.outputs[0] it.* = 0.25;
    }
}

V_Step :: struct { at: int; kind: Vb.Plugin_Event_Kind; key: s16; channel: s16; id: s32 = -1; value: float64; midi: [3] u8; }
v_on :: (at: int, key: s16, id: s32) -> V_Step { return .{at = at, kind = .NOTE_ON, key = key, id = id}; }
v_off :: (at: int, key: s16, id: s32) -> V_Step { return .{at = at, kind = .NOTE_OFF, key = key, id = id}; }
v_byp :: (at: int, v: float64) -> V_Step { return .{at = at, kind = .PARAM, value = v}; }
v_midi :: (at: int, a: u8, b: u8, c: u8) -> V_Step { return .{at = at, kind = .MIDI, midi = .[a, b, c]}; }

// Plays `steps` in blocks of 64 and returns what came out.
v_got: [8192] V_Ev;
v_got_count: int;
v_play :: ($T: Type, steps: [] V_Step, total: int) -> [] V_Ev {
    class := Vb.make_plugin_class(T);
    instance := Vb.create_instance(*class);
    defer Vb.destroy_instance(instance);
    Vb.activate(instance, 48000, 64);
    v_got_count = 0;
    State :: struct { block: int; }
    st := State.{0};
    output: Vb.Event_Output;
    output.data = *st;
    output.push = (data: *void, e: *Vb.Plugin_Event) -> bool {
        st := cast(*State) data;
        if v_got_count < v_got.count { v_got[v_got_count] = .{e.kind, e.note.key, e.note.channel, e.note.note_id, e.midi, e.time, st.block}; v_got_count += 1; }
        return true;
    };
    first := 0;
    outs: [1][64] float;
    while first < total {
        st.block = first;
        ptrs := *float.[outs[0].data];
        op: [] *float = ptrs;
        if !T.INFO.audio_outputs op = .[];
        Vb.with_audio_context(instance, #code {
            runner := Vb.begin_block(instance, 64, .[], op, *output);
            for s: steps if s.at >= first && s.at < first + 64 {
                e := Vb.Plugin_Event.{kind = s.kind, note = .{key = s.key, channel = s.channel, note_id = s.id, velocity = 1}, value = s.value, midi = s.midi, param_index = cast(s32) ifx s.kind == .PARAM then 0 else -1};
                Vb.advance(*runner, s.at - first); Vb.deliver(*runner, *e);
            }
            Vb.finish_block(*runner);
        });
        first += 64;
    }
    got: [] V_Ev = v_got;
    got.count = v_got_count;
    return got;
}

// Every note on that went out has exactly one off, after it; no off without an on.
v_balanced :: (got: [] V_Ev, label: string) -> bool {
    held: [16*128] int;
    bad := 0;
    for got {
        if it.kind != .NOTE_ON && it.kind != .NOTE_OFF && it.kind != .MIDI continue;
        on, off: bool; idx: int;
        if it.kind == .MIDI { s := it.midi[0] & 0xF0; if s != 0x80 && s != 0x90 continue; idx = (it.midi[0] & 0xF) * 128 + it.midi[1]; on = s == 0x90 && it.midi[2] > 0; off = !on; }
        else { idx = it.channel * 128 + it.key; on = it.kind == .NOTE_ON; off = !on; }
        if on held[idx] += 1;
        if off { if held[idx] <= 0 { print("%: off without an on: ch % key % at %+%\n", label, idx / 128, idx % 128, it.block, it.time); bad += 1; } else held[idx] -= 1; }
    }
    for held if it > 0 { print("%: hangs: ch % key % (% times)\n", label, it_index / 128, it_index % 128, it); bad += 1; }
    return bad == 0;
}

notes_cross_several_toggles :: (t: *Test) {
    B :: Vb.Plugin_Event_Kind.PARAM;
    // overlapping notes, ids, toggles between their on and off, on the toggle's own sample, and at a block's start
    s := V_Step.[
        v_on(10, 60, 1), v_on(20, 62, 2),
        v_byp(100, 1),
        v_off(130, 60, 1), v_on(140, 64, 3),
        v_byp(200, 0), v_on(200, 65, 4),      // the same sample as the return
        v_byp(250, 1), v_off(260, 62, 2),
        v_byp(320, 0),                                   // block 256..319 ends; next block starts with:
        v_on(320, 67, 5),
        v_off(400, 64, 3), v_off(410, 65, 4), v_off(420, 67, 5),
    ];
    got := v_play(V_Mover, s, 640);
    for got print("mover out: % ch % key % id % at %+%\n", it.kind, it.channel, it.key, it.id, it.block, it.time);
    expect(v_balanced(got, "mover"));
    // notes 65 and 67, played as the plugin came back, must come out (moved, as the plugin is active then). 67 ends at its
    // own off (420). 65 is held through the bypass from 250: the plugin's 72 ends there, since the plugin isn't called
    // while bypassed and can't end it itself (changed by the branch's author after the reviewer's round 3, which found
    // an arpeggiator's note hanging through a bypass), and 65's off at 410 is then dropped.
    for k: s16.[65, 67] {
        on_at, off_at := -1, -1;
        for got if it.key == k + 7 { if it.kind == .NOTE_ON on_at = it.block + it.time; else if it.kind == .NOTE_OFF off_at = it.block + it.time; }
        want_off := ifx k == 65 then 250 else 420;
        expect(on_at >= 0 && off_at == want_off, tprint("key %: on at %, off at %, not %", k, on_at, off_at, want_off));
    }
} @test

midi_during_transitions_each_once :: (t: *Test) {
    B :: Vb.Plugin_Event_Kind.PARAM;
    steps: [..] V_Step;
    steps.allocator = temp;
    v := 1.0;
    for n: 0..199 {
        at := 5 + n * 13;
        if n % 17 == 0 { array_add(*steps, v_byp(at, v)); v = 1 - v; }
        array_add(*steps, v_midi(at, 0xB0, 1, cast(u8) (n % 128)));      // CC 1
        array_add(*steps, v_midi(at, 0xE0, 0, cast(u8) (n % 128)));      // pitch bend
    }
    got := v_play(V_Mover, steps, 2700);
    cc, bend: [128] int;
    for got if it.kind == .MIDI { if it.midi[0] == 0xB0 cc[it.midi[2]] += 1; if it.midi[0] == 0xE0 bend[it.midi[2]] += 1; }
    want: [128] int;
    for n: 0..199 want[n % 128] += 1;
    wrong := 0;
    for 0..127 if cc[it] != want[it] || bend[it] != want[it] { if wrong < 5 print("value %: % CCs, % bends, want %\n", it, cc[it], bend[it], want[it]); wrong += 1; }
    expect_equal(wrong, 0);
} @test

note_end_once_per_voice :: (t: *Test) {
    B :: Vb.Plugin_Event_Kind.PARAM;
    // two voices on one key (ids 1 and 2), one on another; bypass while all sound; offs while bypassed; back; again.
    s := V_Step.[
        v_on(10, 60, 1), v_on(12, 60, 2), v_on(14, 62, 3),
        v_byp(100, 1),                                    // fade done at 580
        v_off(700, 60, 1), v_off(710, 60, 2), v_off(720, 62, 3),
        v_byp(800, 0),
        v_on(900, 64, 4), v_off(1000, 64, 4),
        v_byp(1100, 1), v_byp(1700, 0),
        v_on(1800, 65, 5), v_byp(1900, 1),     // bypassed while 65 sounds; never released
        v_byp(2500, 0),
    ];
    got := v_play(V_Synth, s, 3200);
    ends: [8] int;
    for got if it.kind == .NOTE_END { print("NOTE_END key % id % at %\n", it.key, it.id, it.block + it.time); if it.id >= 0 && it.id < 8 ends[it.id] += 1; }
    for id: 1..5 expect_equal(ends[id], 1, tprint("voice id %", id));
} @test

// A realtime flush after an offline block: the allocator must not take it as offline.
V_Alloc :: struct {
    INFO :: Vb.Plugin_Info.{id = "org.verify.alloc", name = "A", vendor = "v", audio_inputs = 1, audio_outputs = 1};
    g := 0.0;   @Param
    event :: (a: *V_Alloc, e: *Vb.Plugin_Event, block: *Vb.Process_Block) { x := NewArray(4, float); array_free(x); }
    process :: (a: *V_Alloc, block: *Vb.Process_Block) {}
}

a_realtime_flush_after_offline_isnt_offline :: (t: *Test) {
    saved := Vb.audio_allocation_policy;
    Vb.audio_allocation_policy = .REPORT;
    defer Vb.audio_allocation_policy = saved;
    class := Vb.make_plugin_class(V_Alloc);
    instance := Vb.create_instance(*class);
    defer Vb.destroy_instance(instance);
    Vb.activate(instance, 48000, 16);
    i, o: [16] float;
    Vb.set_offline(instance, true);
    Vb.with_audio_context(instance, #code { r := Vb.begin_block(instance, 16, *float.[i.data], *float.[o.data]); Vb.finish_block(*r); });
    Vb.set_offline(instance, false);
    e := Vb.Plugin_Event.{kind = .PARAM, param_index = 0, value = 0.5};
    Vb.with_audio_context(instance, #code { Vb.deliver_event(instance, *e); });      // CLAP's params.flush, realtime
    expect(instance.allocator_state.reported, "an allocation in a realtime flush went unreported: taken as offline");
} @test

// ================= round 3 (689cb6d8), as the reviewer wrote them

// An arpeggiator-like note effect: plays key + 12 from process while its input note is held, ends it from process.
W_Arp :: struct {
    INFO :: Vb.Plugin_Info.{id = "org.verify.arp", name = "Arp", vendor = "v", kind = .NOTE_EFFECT, audio_inputs = 0, audio_outputs = 0};
    bypass := false;    @Param(bypass)
    held: [128] bool;
    playing: [128] bool;
    event :: (a: *W_Arp, e: *Vb.Plugin_Event, block: *Vb.Process_Block) {
        if e.kind == .NOTE_ON a.held[e.note.key] = true;
        if e.kind == .NOTE_OFF a.held[e.note.key] = false;
    }
    process :: (a: *W_Arp, block: *Vb.Process_Block) {
        for k: 0..115 {
            if a.held[k] && !a.playing[k] { a.playing[k] = true; Vb.send_event(block, .{kind = .NOTE_ON, note = .{key = cast(s16) (k + 12), velocity = 1}}); }
            if !a.held[k] && a.playing[k] { a.playing[k] = false; Vb.send_event(block, .{kind = .NOTE_OFF, note = .{key = cast(s16) (k + 12)}}); }
        }
    }
}

a_note_effects_own_notes_end_while_bypassed :: (t: *Test) {
    s := V_Step.[v_on(10, 60, 1), v_byp(100, 1), v_off(200, 60, 1)];     // bypassed until the end (sample 6400)
    got := v_play(W_Arp, s, 6400);
    for got print("arp out: % key % at %\n", it.kind, it.key, it.block + it.time);
    expect(v_balanced(got, "arp bypassed for good"));
    s2 := V_Step.[v_on(10, 60, 1), v_byp(100, 1), v_off(200, 60, 1), v_byp(6000, 0)];
    got = v_play(W_Arp, s2, 6400);
    off_at := -1;
    for got if it.kind == .NOTE_OFF && it.key == 72 off_at = it.block + it.time;
    print("arp: key 72 ends at % (input off at 200, back at 6000)\n", off_at);
    expect(off_at >= 0 && off_at < 6000, tprint("key 72 ends at %", off_at));
}  @test

// An instrument with a long release (2000 samples) that sends NOTE_END when it's done; one voice per note id.
W_Long :: struct {
    INFO :: Vb.Plugin_Info.{id = "org.verify.long", name = "Long", vendor = "v", kind = .INSTRUMENT, audio_inputs = 0, audio_outputs = 1};
    bypass := false;    @Param(bypass)
    Voice :: struct { on: bool; left: int; note: Vb.Plugin_Note; }
    voices: [400] Voice;
    reset :: (s: *W_Long) { for * s.voices it.on = false; }
    event :: (s: *W_Long, e: *Vb.Plugin_Event, block: *Vb.Process_Block) {
        if e.kind == .NOTE_ON { for * s.voices if !it.on { it.on = true; it.left = -1; it.note = e.note; break; } }
        if e.kind == .NOTE_OFF { for * s.voices if it.on && it.left < 0 && it.note.key == e.note.key && (e.note.note_id < 0 || it.note.note_id == e.note.note_id) { it.left = 2000; break; } }
    }
    process :: (s: *W_Long, block: *Vb.Process_Block) {
        for * s.voices if it.on && it.left >= 0 { it.left -= block.frames; if it.left <= 0 { it.on = false; Vb.send_event(block, .{kind = .NOTE_END, note = it.note}); } }
        for * block.outputs[0] it.* = 0.25;
    }
}

w_ends :: (got: [] V_Ev, id: s32) -> int { n := 0; for got if it.kind == .NOTE_END && it.id == id n += 1; return n; }

voices_end_once_through_release_reuse_and_many :: (t: *Test) {
    // released, still sounding, when bypassed: its NOTE_END must still come, once.
    s := V_Step.[v_on(10, 60, 1), v_off(50, 60, 1), v_byp(100, 1)];
    got := v_play(W_Long, s, 6400);
    expect_equal(w_ends(got, 1), 1, "a voice in its release when bypassed");
    // note id reused after its NOTE_END, on another key; bypassed while the second sounds
    s2 := V_Step.[v_on(10, 60, 7), v_off(20, 60, 7), v_on(2200, 62, 7), v_byp(2300, 1), v_byp(3500, 0)];
    got = v_play(W_Long, s2, 6400);
    n60, n62 := 0, 0;
    for got if it.kind == .NOTE_END { if it.key == 60 n60 += 1; if it.key == 62 n62 += 1; }
    expect(n60 == 1 && n62 == 1, tprint("reused id: % NOTE_ENDs for 60, % for 62", n60, n62));
    // VST3's noteId -1: two voices on one key, one off, bypassed
    s3 := V_Step.[v_on(10, 60, -1), v_on(11, 60, -1), v_off(20, 60, -1), v_byp(100, 1)];
    got = v_play(W_Long, s3, 6400);
    e3 := 0; for got if it.kind == .NOTE_END e3 += 1;
    expect_equal(e3, 2, "noteId -1: two voices, two NOTE_ENDs");
    // 300 voices held, bypassed: how many NOTE_ENDs (documented limit 256)
    many: [..] V_Step; many.allocator = temp;
    for i: 0..299 array_add(*many, v_on(1 + i / 8, cast(s16) (i % 128), cast(s32) (100 + i)));
    array_add(*many, v_byp(100, 1));
    got = v_play(W_Long, many, 1280);
    ids: [400] int;
    for got if it.kind == .NOTE_END && it.id >= 100 && it.id < 400 ids[it.id - 100] += 1;
    once, twice, none := 0, 0, 0;
    for i: 0..299 { if ids[i] == 1 once += 1; else if ids[i] > 1 twice += 1; else none += 1; }
    print("300 voices: % ended once, % more than once, % never\n", once, twice, none);
    expect_equal(twice, 0);
} @test

// Return at a block's last sample (127), then a note at 128: the note must sound and end at its own off.
an_instrument_note_right_after_the_return :: (t: *Test) {
    s := V_Step.[v_byp(10, 1), v_byp(127, 0), v_on(128, 60, 3), v_off(1000, 60, 3)];
    got := v_play(W_Long, s, 6400);
    at := -1; for got if it.kind == .NOTE_END && it.id == 3 at = it.block + it.time;
    print("note id 3: NOTE_END at %\n", at);
    expect(at >= 2900 && at <= 3100, tprint("NOTE_END of a note played at the return: at %", at));
} @test

a_flush_before_the_first_block :: (t: *Test) {
    saved := Vb.audio_allocation_policy;
    Vb.audio_allocation_policy = .REPORT;
    defer Vb.audio_allocation_policy = saved;
    class := Vb.make_plugin_class(V_Alloc);
    for offline: bool.[false, true] {
        instance := Vb.create_instance(*class);
        Vb.activate(instance, 48000, 16);
        Vb.set_offline(instance, offline);
        e := Vb.Plugin_Event.{kind = .PARAM, param_index = 0, value = 0.5};
        Vb.with_audio_context(instance, #code { Vb.deliver_event(instance, *e); });
        expect(instance.allocator_state.reported != offline, tprint("offline %: reported %", offline, instance.allocator_state.reported));
        expect_equal(instance.audio_allocations, 2);
        Vb.destroy_instance(instance);
    }
} @test
