// The adapter interface: [Plugin_Class] describes a plugin type with its procedures erased to `*void`, and
// [Plugin_Instance] is one instance a host made. A format adapter calls only what's in this file, on the threads each
// procedure names, and every format's adapter shares it. See GUIDE.md for the whole contract.

// A plugin type, made by [export_plugin] from the author's struct. Adapters read it and never change it.
Plugin_Class :: struct {
    info: Plugin_Info;
    params: [] Param_Info;
    presets: [] Preset_Info;    // from the author's `PRESETS`, if it has any: see presets.jai

    // The author's procedures, called through the instance procedures below rather than directly.
    create: () -> *void;                                        // a new struct with its defaults, from the heap
    destroy: (user: *void);
    process: (user: *void, block: *Process_Block);
    handle_event: (user: *void, event: *Plugin_Event, block: *Process_Block);    // null unless the author has an `event` procedure
    setup: (user: *void);                                       // null unless the author has one
    teardown: (user: *void);                                    // null unless the author has one
    save_extra: (user: *void, out: *[..] u8);                   // null unless the author has `save_state`
    load_extra: (user: *void, bytes: [] u8, version: u32) -> error: string;  // null unless the author has `load_state`
    migrate: (version: u32, saved: *Plugin_Saved_State);               // null unless the author has `migrate_state`
    activate: (user: *void, sample_rate: float64, max_frames: int);   // null unless the author has one
    deactivate: (user: *void);                                  // null unless the author has one
    reset: (user: *void);                                       // null unless the author has one
    latency: (user: *void, sample_rate: float64) -> int;        // null unless the author has one: then it's 0
    voice_count: (user: *void) -> count: int, capacity: int;    // null unless the author has one: see modulation.jai
    handles_bypass: bool;       // from the author's `HANDLES_BYPASS :: true;`: the core doesn't bypass it (see [Bypass_State])

    // A custom editor, drawn with audio-plugin/gui's widgets into `ui` (a *Ui), `editor_width` by `editor_height`
    // logical pixels; null for the generic editor. From the author's `editor` procedure and `EDITOR_SIZE`.
    editor: (user: *void, ui: *void);
    editor_width: int;
    editor_height: int;
    editor_min_width: int;      // from the author's `EDITOR_LIMITS`: the editor may be resized within these; 0 if it may not
    editor_min_height: int;
    editor_max_width: int;
    editor_max_height: int;
    no_scale_menu: bool;        // from the author's `EDITOR_SCALE_MENU :: false;`: see gui/user_scale.jai
}

// One parameter's value as both threads see it. Each u64 holds a float64's bits, read and written atomically.
Param_Value :: struct {
    current: u64;       // the value the audio thread last applied, for the main thread to read
    requested: u64;     // a value the main thread set, waiting for the audio thread
    has_request: u32;   // 1 while `requested` waits
    offset: u64;        // what the host's modulation adds, for all voices: written by the audio thread. See modulation.jai
    base: float64;      // the value without it, which only the audio thread uses; `current` can be ahead of it
}

// One instance of a plugin. Adapters hold it; authors never see it.
Plugin_Instance :: struct {
    class: *Plugin_Class;
    user: *void;                    // the author's struct; only the audio thread writes it while active
    values: [] Param_Value;
    any_request: u32;               // 1 when some parameter has a request
    hold_requests: u32;             // 1 while the main thread makes a batch: see [begin_request_batch]
    preset_loads: int;              // how many presets [load_preset] has loaded; main thread only: tells an editor to end a drag

    sample_rate: float64;
    max_frames: int;
    active: bool;                   // between activate and deactivate, written on the main thread
    latency: int;                   // samples, as the plugin reported it at activation
    pending_latency: s64 = -1;      // what report_latency said since, or -1; atomic
    has_read_only: bool;            // some parameter is `readonly`, which the plugin writes and everyone else reads
    editor_width: int;              // logical pixels, as the host last resized the editor; 0 if it hasn't
    editor_height: int;

    audio_allocations: s64;         // allocations the audio thread made, counted under every policy
    allocator_state: Audio_Allocator_State;

    zeros: [] float;                // max_frames of silence, for an input the host doesn't give
    scratch: [] float;              // max_frames to write to, for an output the host doesn't take

    offline: u32;                   // 1 while the host renders offline: see [set_offline]; atomic
    host_disabled: bool;            // an LV2 host's lv2:enabled port is off, which bypasses as the parameter does; audio thread
    bypass: Bypass_State;           // audio thread, from activation
    host: Plugin_Host;              // see [set_host]
    sysex_out: [] u8;               // copies of the SysEx the plugin sent in this block, for a plugin that sends notes: see [send_event]
    sysex_used: int;                // bytes of it taken; audio thread
}

// The core's own bypass, for a plugin with a `@Param(bypass)` and without `HANDLES_BYPASS :: true;`: while bypassed,
// `process` isn't called, and each output channel is the input of the same number (a mono input goes to every output),
// as late as the plugin's latency, so that what a host compensates for stays in step. Switching fades between the two
// over BYPASS_FADE_SECONDS. Once it's bypassed, what it started ends (see [end_notes]). When it comes back after it
// wasn't called, it's reset, and the input alone goes on for as long as its latency, until its own sound is there
// again; then the fade. Notes go where their note on went:
// while bypassed, new ones go straight out if it sends any (see [Note_Track]).
Bypass_State :: struct {
    param := -1;            // the bypass parameter's index, or -1
    by_core: bool;          // there's one, and no HANDLES_BYPASS: the core bypasses the plugin
    fade: int;              // where the fade is, from 0 (processing) to fade_length (the input alone)
    fade_length: int;
    delay: [] float;        // the input's last samples, `length` of them for each input channel after one another
    length: int;            // latency at activation + max_frames, so a stretch and its delay always fit
    at: int;                // where the next input sample goes
    asleep: bool;           // the plugin wasn't called for a stretch: it's reset when it comes back
    warmup: int;            // samples of the input alone still to come after it came back
    notes: [] Note_Track;   // for each channel and key (channel * 128 + key), for a plugin that takes notes
    voices: [] Tracked_Voice;   // the notes the plugin heard, oldest first, until a NOTE_END ends their voices
    voice_count: int;
    downstream: *Event_Output;  // the adapter's, this block; the plugin's own events go through `tracker` to it
    tracker: Event_Output;
}

// Where the notes of one channel and key went, so that none hangs across a bypass: a note off goes where its note on
// went, even after the bypass has changed.
Note_Track :: struct {
    passed: u8;     // note ons passed straight out, while bypassed
    heard: u8;      // note ons given to the plugin
    drop: u8;       // note offs to drop: the core ended what their note ons had started when it reset the plugin
    sent: u8;       // note ons that the plugin sent out, by their own channel and key
}

// A voice of the plugin's, as the note it heard names it, from its note on until a NOTE_END ends it: the plugin's own,
// or the core's when a bypass silences it. A released voice may still sound.
Tracked_Voice :: struct {
    note: Plugin_Note;
    released: bool;     // its note off has come
}

// How many voices the core keeps track of for NOTE_END. When they're all taken, a new voice takes the place of the oldest
// released one; if none is released, the new one isn't kept, and a bypass ends it with no NOTE_END.
MAX_TRACKED_VOICES :: 256;

// How long the core's bypass takes to fade from the plugin's sound to its input and back.
BYPASS_FADE_SECONDS :: 0.01;

// --- Main thread

// Makes an instance with every parameter at its default. Release it with [destroy_instance].
create_instance :: (class: *Plugin_Class) -> *Plugin_Instance {
    instance := New(Plugin_Instance,, heap());
    instance.class = class;
    instance.user = class.create();
    instance.values = NewArray(class.params.count, Param_Value,, heap());
    // A field's default is its initializer already; a run-time parameter's place starts at zero, so set them all.
    for class.params {
        write_param(instance.user, it, it.default_value);
        instance.values[it_index].base = read_param(instance.user, it);
        publish(*instance.values[it_index], instance.values[it_index].base);
    }
    for class.params if it.flags & .READ_ONLY instance.has_read_only = true;
    for class.params if it.flags & .BYPASS && it.kind == .BOOL { instance.bypass.param = it_index; break; }
    instance.bypass.by_core = instance.bypass.param >= 0 && !class.handles_bypass;
    instance.allocator_state.instance = instance;
    if class.setup class.setup(instance.user);
    return instance;
}

destroy_instance :: (instance: *Plugin_Instance) {
    if !instance return;
    if instance.active deactivate(instance);
    if instance.class.teardown instance.class.teardown(instance.user);
    instance.class.destroy(instance.user);
    push_allocator(heap());
    array_free(instance.values);
    free_host(*instance.host);
    free(instance);
}

// Prepares for processing at `sample_rate`, in blocks of at most `max_frames`. Allocate here, never in process.
activate :: (instance: *Plugin_Instance, sample_rate: float64, max_frames: int) {
    if instance.active deactivate(instance);
    instance.sample_rate = sample_rate;
    instance.max_frames = max_frames;
    {
        push_allocator(heap());
        instance.zeros = NewArray(max_frames, float);
        instance.scratch = NewArray(max_frames, float);
    }
    apply_requests(instance);
    if instance.class.activate instance.class.activate(instance.user, sample_rate, max_frames);
    if sends_notes_info(instance.class.info) instance.sysex_out = NewArray(MAX_SYSEX_BYTES_PER_BLOCK, u8, false,, heap());
    instance.sysex_used = 0;
    instance.latency = 0;
    instance.latency = plugin_latency(instance, sample_rate);
    atomic_store(*instance.pending_latency, -1);
    bypass := *instance.bypass;
    if bypass.by_core {
        // A plugin that's bypassed when it starts is so from its first sample, with no fade.
        bypass.fade_length = max(cast(int) (sample_rate * BYPASS_FADE_SECONDS + 0.5), 1);
        bypass.fade = ifx wants_bypass(instance) then bypass.fade_length else 0;
        bypass.length = instance.latency + max_frames;
        bypass.at = 0;
        bypass.delay = NewArray(bypass.length * instance.class.info.audio_inputs, float,, heap());
        bypass.asleep = bypass.fade == bypass.fade_length;
        bypass.warmup = 0;
        info := instance.class.info;
        if info.note_input || info.note_output || info.kind == .INSTRUMENT || info.kind == .NOTE_EFFECT {
            bypass.notes = NewArray(16 * 128, Note_Track,, heap());
            if info.audio_outputs > 0 bypass.voices = NewArray(MAX_TRACKED_VOICES, Tracked_Voice,, heap());    // a note effect's notes have no voices
            bypass.voice_count = 0;
        }
    }
    instance.active = true;
}

// The plugin's latency in samples, the delay its output has behind its input, for the host to compensate. While
// active, what it reported at activation; otherwise what it would report at `sample_rate`, for hosts that ask before
// activating. 0 for a plugin with no `latency` procedure. On the main thread.
plugin_latency :: (instance: *Plugin_Instance, sample_rate: float64) -> int {
    if instance.active return current_latency(instance);
    if !instance.class.latency || !is_sample_rate(sample_rate) return 0;
    return max(0, instance.class.latency(instance.user, sample_rate));
} @UseResult

deactivate :: (instance: *Plugin_Instance) {
    if !instance.active return;
    instance.active = false;
    clear_modulation(instance);
    if instance.class.deactivate instance.class.deactivate(instance.user);
    push_allocator(heap());
    array_free(instance.zeros);
    array_free(instance.scratch);
    array_free(instance.bypass.delay);
    array_free(instance.bypass.notes);
    array_free(instance.bypass.voices);
    array_free(instance.sysex_out);
    instance.sysex_out = .[];
    instance.bypass.voices = .[];
    instance.zeros = .[];
    instance.scratch = .[];
    instance.bypass.delay = .[];
    instance.bypass.notes = .[];
}

// Tells the core whether the host renders offline, from any thread: a block says so from its start (see
// [Process_Block.offline]), and the audio thread's allocator doesn't stop the plugin meanwhile, since nobody waits.
set_offline :: (instance: *Plugin_Instance, offline: bool) #no_context {
    atomic_store(*instance.offline, cast(u32) ifx offline then 1 else 0);
}

// What the format says of its host, copied: see [Plugin_Host]. On the main thread, before processing or between.
set_host :: (instance: *Plugin_Instance, format: string, name := "", version := "", vendor := "", url := "") {
    free_host(*instance.host);
    push_allocator(heap());
    instance.host = .{copy_string(format), copy_string(name), copy_string(version), copy_string(vendor), copy_string(url)};
}

// Asks for parameter `index` to become `value`. The audio thread applies it at its next block, or at once if the
// instance isn't active. [param_value] gives the new value straight away.
request_param :: (instance: *Plugin_Instance, index: int, value: float64) {
    if !(value == value) return;        // a NaN is no change, as in deliver_event
    v := clamp_param(instance.class.params[index], value);
    slot := *instance.values[index];
    atomic_store(*slot.requested, to_bits(v));
    atomic_store(*slot.has_request, 1);
    atomic_store(*slot.current, to_bits(v));
    atomic_store(*instance.any_request, 1);
    if !instance.active apply_requests(instance);
}

// Between these two, requests wait for each other, so the audio thread takes them all at the same block and a plugin
// never plays one block of half a preset. An adapter's own events aren't held. On the main thread, and not nested.
begin_request_batch :: (instance: *Plugin_Instance) {
    atomic_store(*instance.hold_requests, 1);
}

end_request_batch :: (instance: *Plugin_Instance) {
    atomic_store(*instance.hold_requests, 0);
}

// Appends the instance's state to `out`: see state.jai for the layout.
save_state :: (instance: *Plugin_Instance, out: *[..] u8) {
    values := NewArray(instance.class.params.count, float64,, temp);
    for 0..values.count - 1 values[it] = param_value(instance, it);
    extra: [..] u8;
    extra.allocator = temp;
    if instance.class.save_extra instance.class.save_extra(instance.user, *extra);
    encode_state(instance.class, values, out, extra, instance.editor_width, instance.editor_height);
}

// Loads a state that [save_state] made, by this or an earlier version of the plugin. An older state goes through the
// author's `migrate_state` first; the author's `load_state` then gets its extra bytes, empty if it has none, and may
// refuse it. On an error, returned as temporary text, the parameters don't change.
load_state :: (instance: *Plugin_Instance, bytes: [] u8) -> error: string {
    class := instance.class;
    values := NewArray(class.params.count, float64,, temp);
    for class.params values[it_index] = it.default_value;
    saved: Plugin_Saved_State;
    error := decode_state(class, bytes, values, *saved);
    if error return error;
    if class.migrate && saved.version < class.info.state_version {
        class.migrate(saved.version, *saved);
        for class.params values[it_index] = clamp_param(it, values[it_index]);
    }
    if class.load_extra {
        error = class.load_extra(instance.user, saved.extra, saved.version);
        if error return error;
    }
    for values if !(class.params[it_index].flags & .READ_ONLY) request_param(instance, it_index, it);
    if saved.has_editor_size && class.editor_min_width > 0 {
        // 0 is a state saved at the plugin's own size. The editor follows at its next pass, if one is open.
        instance.editor_width = ifx saved.editor_width then clamp(saved.editor_width, class.editor_min_width, class.editor_max_width) else 0;
        instance.editor_height = ifx saved.editor_width then clamp(saved.editor_height, class.editor_min_height, class.editor_max_height) else 0;
    }
    return "";
}

// --- Any thread

// The latency as it stands: what report_latency last said, else what the plugin reported at activation.
current_latency :: (instance: *Plugin_Instance) -> int #no_context {
    pending := atomic_load(*instance.pending_latency);
    return ifx pending >= 0 then pending else instance.latency;
} @UseResult

// Whether report_latency changed the latency since activation, which the adapter must tell the host.
latency_changed :: (instance: *Plugin_Instance) -> bool #no_context {
    pending := atomic_load(*instance.pending_latency);
    return pending >= 0 && pending != instance.latency;
} @UseResult

// The parameter's current value, without modulation: what the audio thread last applied, or what the main thread last asked for.
param_value :: (instance: *Plugin_Instance, index: int) -> float64 #no_context {
    return from_bits(atomic_load(*instance.values[index].current));
} @UseResult

// --- Audio thread

// Walks one host block, splitting it at events so each lands on its own sample. Use it as
//     runner := begin_block(instance, frames, inputs, outputs, output);
//     for each event in time order { advance(*runner, event.time); deliver(*runner, *event); }
//     finish_block(*runner);
Block_Runner :: struct {
    instance: *Plugin_Instance;
    block: Process_Block;
    frames: int;
    done: int;
    inputs: [] *float;
    outputs: [] *float;
    sidechain: [] *float;
    input_views: [MAX_CHANNELS] [] float;
    output_views: [MAX_CHANNELS] [] float;
    sidechain_views: [MAX_CHANNELS] [] float;
    transport: Plugin_Transport;       // as it stands at the block's first sample
}

// Starts a block of `frames` samples. `inputs` and `outputs` hold a pointer per channel, as the host gives them; a
// null or missing channel reads as silence or writes nowhere. `sidechain` is the same for the second input, if the host
// connected one, and `transport` where the host's timeline is, if it said. Applies any values the main thread asked
// for, telling the author's `event` hook about each, as it's told about the host's.
begin_block :: (instance: *Plugin_Instance, frames: int, inputs: [] *float, outputs: [] *float, output: *Event_Output = null, steady_time: s64 = -1, sidechain: [] *float = .[], transport: Plugin_Transport = .{}) -> Block_Runner {
    runner: Block_Runner;
    runner.instance = instance;
    runner.frames = min(frames, instance.max_frames);
    runner.inputs = inputs;
    runner.outputs = outputs;
    runner.block.sample_rate = instance.sample_rate;
    runner.block.output = output;
    runner.block.steady_time = steady_time;
    runner.block.instance = instance;
    runner.block.host = *instance.host;
    runner.block.offline = atomic_load(*instance.offline) != 0;
    instance.sysex_used = 0;       // what was sent in the last block is the host's now
    instance.allocator_state.offline = runner.block.offline;     // the allocator follows the block, not a change within it
    bypass := *instance.bypass;
    if bypass.notes.count {
        // The plugin's events go through the tracker, which notes what it has started.
        bypass.downstream = output;
        bypass.tracker = .{instance, track_sent};
        runner.block.output = *bypass.tracker;
    }
    runner.sidechain = sidechain;
    runner.transport = transport;
    runner.block.transport = transport;
    for sidechain if it runner.block.sidechain_connected = true;
    if atomic_load(*instance.any_request) && !atomic_load(*instance.hold_requests) apply_requests(instance, *runner.block);
    return runner;
}

// Processes from where the block got to up to sample `time`.
advance :: (runner: *Block_Runner, time: int) {
    end := clamp(time, runner.done, runner.frames);
    if end <= runner.done return;
    info := *runner.instance.class.info;
    b := *runner.block;
    b.frames = end - runner.done;
    b.offset = runner.done;
    b.inputs = view_channels(runner.input_views, info.audio_inputs, runner.inputs, runner.instance.zeros, runner.done, b.frames);
    b.outputs = view_channels(runner.output_views, info.audio_outputs, runner.outputs, runner.instance.scratch, runner.done, b.frames);
    if info.sidechain_inputs > 0 b.sidechain = view_channels(runner.sidechain_views, info.sidechain_inputs, runner.sidechain, runner.instance.zeros, runner.done, b.frames);
    b.transport = transport_at_position(runner);
    b.bypassed = wants_bypass(runner.instance);
    if runner.instance.bypass.by_core bypass_stretch(runner.instance, b);
    else runner.instance.class.process(runner.instance.user, b);
    if runner.block.steady_time >= 0 runner.block.steady_time += b.frames;
    runner.done = end;
}

// Applies one event at the point the block has reached: a PARAM or a PARAM_MOD to the struct, then the author's event hook.
deliver :: (runner: *Block_Runner, event: *Plugin_Event) {
    // For the author's hook, a stretch with no samples at this point, so send_event lands here.
    b := *runner.block;
    b.frames = 0;
    b.offset = runner.done;
    b.inputs = .[];
    b.outputs = .[];
    b.sidechain = .[];
    b.transport = transport_at_position(runner);
    b.bypassed = wants_bypass(runner.instance);
    bypass := *runner.instance.bypass;
    // Coming back at this sample: the plugin is reset before it hears of anything more here.
    if bypass.by_core && bypass.asleep && !b.bypassed wake(runner.instance, runner.done);
    if bypass.by_core && is_note_or_midi(event.kind) {
        // Bypassed, the plugin doesn't hear it, and one that sends notes passes it on, as its input passes to its
        // output. A note off goes where its note on went.
        bypassed := bypass.fade == bypass.fade_length && b.bypassed;
        way := route_note(runner.instance, event, bypassed);
        if way == .DROP return;
        if way == .PASS {
            if sends_notes_info(runner.instance.class.info) pass_on(runner.instance, event.*, runner.done);
            return;
        }
    }
    deliver_event(runner.instance, event, b);
}

// The transport at the sample the block has reached: `runner.transport` says where it stood at the block's first.
transport_at_position :: (runner: *Block_Runner) -> Plugin_Transport {
    t := runner.transport;
    if t.playing {
        t.beats += runner.done * t.tempo / (60 * runner.block.sample_rate);
        t.seconds += runner.done / runner.block.sample_rate;
    }
    return t;
}

// Processes the rest of the block, and makes what the plugin wrote to its `readonly` parameters visible.
finish_block :: (runner: *Block_Runner) {
    advance(runner, runner.frames);
    instance := runner.instance;
    if instance.has_read_only {
        // Clamped like any parameter's value, so a meter that went wrong shows its range's end, or its default for a NaN.
        for instance.class.params if it.flags & .READ_ONLY publish(*instance.values[it_index], clamp_param(it, read_param(instance.user, it)));
    }
}

// Applies an event, within a block or, as CLAP's flush does when the host isn't processing, outside of one. `block` is
// what the author's hook may send events through: with no block, it gets one that takes none.
deliver_event :: (instance: *Plugin_Instance, event: *Plugin_Event, block: *Process_Block = null) {
    value := event.value;
    kind := event.kind;
    if kind == .PARAM {
        if event.param_index < 0 || event.param_index >= instance.class.params.count return;
        if !(value == value) return;    // a NaN is no change, in every format
        param := instance.class.params[event.param_index];
        value = clamp_param(param, value);
        atomic_store(*instance.values[event.param_index].current, to_bits(value));
        instance.values[event.param_index].base = value;
        value = apply_value(instance, event.param_index);
    }
    if kind == .SYSEX && !is_sysex(event.sysex) return;
    if kind == .PARAM_MOD {
        if event.param_index < 0 || event.param_index >= instance.class.params.count return;
        param := instance.class.params[event.param_index];
        if !(param.flags & .MODULATABLE) || !(value == value) return;       // a NaN is no change here either
        value = clamp(value, param.min - param.max, param.max - param.min);     // more than the whole range does nothing more
        if !(param.flags & .PER_VOICE) || names_every_note(event.note) {
            // For all voices: a change of the parameter's value as the plugin sees it, and of nothing else.
            atomic_store(*instance.values[event.param_index].offset, to_bits(value));
            value = apply_value(instance, event.param_index);
            kind = .PARAM;
        }
    }
    if instance.class.handle_event {
        e := event.*;
        e.kind = kind;
        e.time = 0;
        // What a host sends stays in the ranges events.jai gives. Without a number for its velocity a note comes with 0, since
        // losing a note off would leave it sounding; an expression without one is dropped. A parameter's value is the one
        // that was just written to the struct.
        e.note.velocity = ifx is_number(e.note.velocity) then clamp(e.note.velocity, 0, 1) else 0.0;
        if e.kind == .NOTE_EXPRESSION {
            if !is_number(value) return;
            low, high := 0.0, 1.0;
            if e.expression == .VOLUME high = 4;
            if e.expression == .TUNING { low = -120; high = 120; }
            value = clamp(value, low, high);
        }
        e.value = value;
        none: Process_Block;
        none.sample_rate = instance.sample_rate;
        none.instance = instance;
        none.host = *instance.host;
        none.offline = atomic_load(*instance.offline) != 0;
        none.bypassed = wants_bypass(instance);
        instance.class.handle_event(instance.user, *e, ifx block then block else *none);
    }
}

// Clears the plugin's sound, such as delay lines and voices, as if processing started again. Values and the host's modulation stay.
reset :: (instance: *Plugin_Instance) {
    if instance.class.reset instance.class.reset(instance.user);
    bypass := *instance.bypass;
    if bypass.delay.count memset(bypass.delay.data, 0, bypass.delay.count * size_of(float));
}

// --- Contexts, for adapters

// Runs `body` in a context for a host's call on its main thread: the heap, and temporary storage of its own.
with_main_context :: (body: Code) #expand {
    __main_context: #Context;
    push_context __main_context {
        __page: [8192] u8 = ---;
        __storage: Temporary_Storage_Paged_Alloc;
        __storage.data = __page.data;
        __storage.size = __page.count;
        __storage.overflow_allocator = context.allocator;
        context.temporary_storage = cast(*Temporary_Storage) *__storage;
        defer reset_temporary_storage();
        #insert body;
    }
}

// Runs `body` in a context for the audio thread: allocating goes to the audio allocator (see allocator.jai),
// temporary storage has a small page of its own, which overflows into the same allocator, and denormals flush to
// zero, with the host's floating-point mode put back afterwards (see dsp's float_mode.jai).
with_audio_context :: (instance: *Plugin_Instance, body: Code) #expand {
    // Offline or not, as the host says now, for everything this call does (a block keeps it to its end: see begin_block).
    instance.allocator_state.offline = atomic_load(*instance.offline) != 0;
    __host_float_mode := float_mode();
    set_float_mode(__host_float_mode | AUDIO_FLOAT_FLAGS);
    defer set_float_mode(__host_float_mode);
    __audio_context: #Context;
    __audio_context.allocator = .{audio_allocator_proc, *instance.allocator_state};
    push_context __audio_context {
        __page: [4096] u8 = ---;
        __storage: Temporary_Storage_Paged_Alloc;
        __storage.data = __page.data;
        __storage.size = __page.count;
        __storage.overflow_allocator = context.allocator;
        context.temporary_storage = cast(*Temporary_Storage) *__storage;
        defer reset_temporary_storage();
        #insert body;
    }
}

#scope_module

heap :: () -> Allocator {
    return .{default_allocator_proc, null};
}

to_bits :: (v: float64) -> u64 { x := v; return (cast(*u64) *x).*; }
from_bits :: (b: u64) -> float64 #no_context { x := b; return (cast(*float64) *x).*; }

publish :: (slot: *Param_Value, v: float64) { atomic_store(*slot.current, to_bits(v)); }

// Moves the main thread's requests into the struct. On the audio thread, or the main thread while inactive. With a
// `block`, on the audio thread at a block's start, the author's `event` hook hears of each, so what a plugin works out
// from a parameter follows the editor and a loaded state as it does the host. While inactive, `activate` is still to
// come, which is where a plugin works things out from scratch.
apply_requests :: (instance: *Plugin_Instance, block: *Process_Block = null) {
    if !atomic_exchange(*instance.any_request, 0) return;
    for * slot: instance.values {
        if !atomic_exchange(*slot.has_request, 0) continue;
        v := from_bits(atomic_load(*slot.requested));
        slot.base = v;
        heard := apply_value(instance, it_index);
        if block && instance.class.handle_event {
            e := Plugin_Event.{kind = .PARAM, param_index = cast(s32) it_index, value = heard};
            instance.class.handle_event(instance.user, *e, block);
        }
    }
}

view_channels :: (views: [] [] float, wanted: s32, pointers: [] *float, fallback: [] float, start: int, frames: int) -> [] [] float {
    count := min(cast(int) wanted, MAX_CHANNELS);
    for 0..count - 1 {
        p := ifx it < pointers.count then pointers[it] else null;
        if p views[it] = .{frames, p + start};
        else     views[it] = .{frames, fallback.data + start};
    }
    result: [] [] float = .{count, views.data};
    return result;
}

free_host :: (host: *Plugin_Host) {
    push_allocator(heap());
    free(host.format);
    free(host.name);
    free(host.version);
    free(host.vendor);
    free(host.url);
    host.* = .{};
}

is_note_or_midi :: (kind: Plugin_Event_Kind) -> bool #no_context {
    return kind == .NOTE_ON || kind == .NOTE_OFF || kind == .NOTE_CHOKE || kind == .NOTE_EXPRESSION || kind == .MIDI || kind == .SYSEX;
}

sends_notes_info :: (info: Plugin_Info) -> bool #no_context {
    return info.note_output || info.kind == .NOTE_EFFECT;
}

// The channel and key of a note or a MIDI note message, and whether it's an on or an off; -1 for anything else.
note_of :: (e: *Plugin_Event) -> index: int, on: bool, off: bool #no_context {
    if e.kind == .NOTE_ON || e.kind == .NOTE_OFF || e.kind == .NOTE_CHOKE || e.kind == .NOTE_EXPRESSION || e.kind == .NOTE_END {
        if e.note.channel < 0 || e.note.channel > 15 || e.note.key < 0 || e.note.key > 127 return -1, false, false;
        return e.note.channel * 128 + e.note.key, e.kind == .NOTE_ON, e.kind == .NOTE_OFF || e.kind == .NOTE_CHOKE;
    }
    if e.kind == .MIDI {
        status := e.midi[0] & 0xF0;
        if status != 0x80 && status != 0x90 return -1, false, false;
        index := (e.midi[0] & 0x0F) * 128 + (e.midi[1] & 0x7F);
        on := status == 0x90 && e.midi[2] > 0;
        return index, on, !on;
    }
    return -1, false, false;
}

Note_Way :: enum u8 { PLUGIN; PASS; DROP; }

// Where a note or MIDI event from the host goes: to the plugin, straight out, or nowhere; and notes where it went.
route_note :: (instance: *Plugin_Instance, e: *Plugin_Event, bypassed: bool) -> Note_Way {
    bypass := *instance.bypass;
    either := ifx bypassed then Note_Way.PASS else .PLUGIN;
    index, on, off := note_of(e);
    if index < 0 || !bypass.notes.count return either;
    n := *bypass.notes[index];
    if on {
        if bypassed { if n.passed < 255 n.passed += 1; return .PASS; }
        if n.heard < 255 n.heard += 1;
        if bypass.voices.count && bypass.voice_count == bypass.voices.count {
            for 0..bypass.voice_count - 1 if bypass.voices[it].released { forget_voice(bypass, it); break; }
        }
        if bypass.voice_count < bypass.voices.count {
            bypass.voices[bypass.voice_count] = .{note = e.note};
            bypass.voice_count += 1;
        }
        return .PLUGIN;
    }
    if off {
        if n.drop    { n.drop -= 1; return .DROP; }         // the core has ended it: nothing of it is left to end
        if n.passed  { n.passed -= 1; return .PASS; }
        if n.heard {
            n.heard -= 1;
            // Released: it may sound on until its NOTE_END. The oldest voice of the note that isn't released yet.
            for 0..bypass.voice_count - 1 {
                v := *bypass.voices[it];
                if !v.released && same_note(v.note, e.note) { v.released = true; break; }
            }
            return .PLUGIN;
        }
        return either;
    }
    // An expression follows its note.
    if n.passed return .PASS;
    if n.heard return .PLUGIN;
    return either;
}

// The same note: by its note id when it has one, else by its channel and key.
same_note :: (a: Plugin_Note, b: Plugin_Note) -> bool #no_context {
    if a.key != b.key || a.channel != b.channel return false;
    return b.note_id < 0 || a.note_id == b.note_id;
}

forget_voice :: (bypass: *Bypass_State, index: int) {
    for index..bypass.voice_count - 2 bypass.voices[it] = bypass.voices[it + 1];
    bypass.voice_count -= 1;
}

// The plugin's NOTE_END: forgets that voice, the oldest of the note. (Of voices with no note id on one key, a note off
// releases the oldest too, so that's the one that ends first.)
end_voice :: (instance: *Plugin_Instance, note: Plugin_Note) {
    bypass := *instance.bypass;
    for 0..bypass.voice_count - 1 {
        if !same_note(bypass.voices[it].note, note) continue;
        forget_voice(bypass, it);
        return;
    }
}

// The plugin comes back after it wasn't called, at sample `time` of the block: it ends what it had started, is reset, and
// the input alone goes on until its own sound is there again. Before anything else of this sample reaches it.
// Its notes were ended when the bypass began, so a note effect is reset too: it forgets the notes it had heard.
wake :: (instance: *Plugin_Instance, time: int) {
    bypass := *instance.bypass;
    bypass.asleep = false;
    end_notes(instance, time);
    if instance.class.reset instance.class.reset(instance.user);
    if instance.class.info.audio_outputs bypass.warmup = bypass_lag(instance);
}

// As late as the latency that the host now compensates for, within what the line holds.
bypass_lag :: (instance: *Plugin_Instance) -> int {
    return clamp(current_latency(instance), 0, instance.bypass.length - instance.max_frames);
}

// Sends an event from the host straight to the host's output, at sample `time` of the block: not the plugin's, so not tracked.
pass_on :: (instance: *Plugin_Instance, e: Plugin_Event, time: int) {
    out := instance.bypass.downstream;
    if !instance.bypass.notes.count out = null;
    sent := e;
    sent.time = cast(s32) time;
    if out && out.push out.push(out.data, *sent);
}

// The tracker's push: notes what the plugin starts and ends, then sends it on.
track_sent :: (data: *void, e: *Plugin_Event) -> bool {
    instance := cast(*Plugin_Instance) data;
    bypass := *instance.bypass;
    index, on, off := note_of(e);
    if index >= 0 {
        n := *bypass.notes[index];
        if on && n.sent < 255 n.sent += 1;
        if off && n.sent n.sent -= 1;
        if e.kind == .NOTE_END end_voice(instance, e.note);
    }
    out := bypass.downstream;
    if !out || !out.push return false;
    return out.push(out.data, e);
}

// Ends what a plugin that's no longer heard has started, at sample `time` of the block: a NOTE_END for each voice that
// may still sound, released or not, and a note off for each note on it sent; the offs of the notes it heard, which
// would start nothing now, are then dropped.
end_notes :: (instance: *Plugin_Instance, time: int) {
    bypass := *instance.bypass;
    for 0..bypass.voice_count - 1 {
        note := bypass.voices[it].note;
        note.velocity = 0;
        pass_on(instance, .{kind = .NOTE_END, note = note}, time);
    }
    bypass.voice_count = 0;
    for * n, index: bypass.notes {
        note := Plugin_Note.{channel = cast(s16) (index / 128), key = cast(s16) (index % 128)};
        while n.sent {
            n.sent -= 1;
            pass_on(instance, .{kind = .NOTE_OFF, note = .{note_id = -1, channel = note.channel, key = note.key}}, time);
        }
        n.drop = cast(u8) min(cast(int) n.drop + n.heard, 255);
        n.heard = 0;
    }
}

// One stretch of a plugin that the core bypasses: see [Bypass_State]. The input is kept first, since an output may be
// the same memory.
bypass_stretch :: (instance: *Plugin_Instance, b: *Process_Block) {
    bypass := *instance.bypass;
    inputs := b.inputs.count;
    start := bypass.at;
    for ch: 0..inputs - 1 {
        line := bypass.delay.data + ch * bypass.length;
        at := start;
        for i: 0..b.frames - 1 {
            line[at] = b.inputs[ch][i];
            at += 1;
            if at == bypass.length at = 0;
        }
    }
    bypass.at = (start + b.frames) % bypass.length;
    lag := bypass_lag(instance);

    target := ifx b.bypassed then bypass.fade_length else 0;
    if bypass.fade == 0 && target == 0 {
        instance.class.process(instance.user, b);
        return;
    }
    if bypass.asleep && target == 0 wake(instance, b.offset);     // back with no event at its first sample
    if target != 0 bypass.warmup = 0;
    was_bypassed := bypass.fade == bypass.fade_length;
    if !b.outputs.count {      // nothing to fade: bypassed at once
        bypass.fade = target;
        bypass.warmup = 0;
    }
    processed := bypass.fade != bypass.fade_length || target != bypass.fade_length;
    if processed instance.class.process(instance.user, b);
    else bypass.asleep = true;
    for ch: 0..b.outputs.count - 1 {
        source := ifx ch < inputs then ch else ifx inputs == 1 then 0 else -1;
        line := ifx source >= 0 then bypass.delay.data + source * bypass.length else null;
        at := (start - lag + bypass.length) % bypass.length;
        fade := bypass.fade;
        warmup := bypass.warmup;
        out := b.outputs[ch];
        for i: 0..b.frames - 1 {
            dry: float = ifx line then line[at] else 0;
            at += 1;
            if at == bypass.length at = 0;
            if target == 0 && warmup > 0 warmup -= 1;     // the input alone, while the plugin's sound isn't there yet
            else if fade < target fade += 1;
            else if fade > target fade -= 1;
            if !processed { out[i] = dry; continue; }
            mix := cast(float) fade / cast(float) bypass.fade_length;
            out[i] = out[i] * (1 - mix) + dry * mix;
        }
        if ch == b.outputs.count - 1 { bypass.fade = fade; bypass.warmup = warmup; }
    }
    // Now the input alone, and the plugin isn't called: its voices are silent, which CLAP's hosts hear of by NOTE_END, and
    // the notes it sent end here, as it can't end them itself.
    if !was_bypassed && bypass.fade == bypass.fade_length && target == bypass.fade_length end_notes(instance, ifx processed then b.offset + b.frames - 1 else b.offset);
}

// Whether the host or the user asks for the plugin to be bypassed: its bypass parameter, or an LV2 host's lv2:enabled.
wants_bypass :: (instance: *Plugin_Instance) -> bool #no_context {
    if instance.host_disabled return true;
    index := instance.bypass.param;
    return index >= 0 && instance.values[index].base >= 0.5;
} @UseResult
