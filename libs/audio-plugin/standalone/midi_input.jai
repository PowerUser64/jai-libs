// Live MIDI input for the standalone program: devices listed and opened by number or name, their bytes parsed by
// libs/midi's parser on the thread that receives them, stamped with the monotonic clock, and handed to the audio
// callback through one lock-free queue per input (libs/realtime's Spsc_Queue), which places each event at the sample
// its time maps to. See STANDALONE.md, "Live MIDI".
//
// The platform's side is a [Midi_Backend]: the ALSA sequencer on Linux (midi_alsa.jai, libasound loaded at run time)
// and WinMM on Windows (midi_winmm.jai). The tests give it a model instead.
//
// Threads: the main thread lists, opens and closes inputs ([update_midi_inputs]); each input's bytes come from one
// thread of the backend's, which is the producer of that input's queue ([midi_input_bytes]); the audio callback is
// the consumer of every queue ([next_live_midi]). Nothing on the audio thread allocates, locks or waits.

// Not public: what a user of the standalone has is its command line (see STANDALONE.md). tests/live_midi.jai #loads
// this file to test it.
#scope_module

MAX_MIDI_INPUTS :: 16;          // inputs open at once; more are reported and left closed
MIDI_SYSEX_LIMIT :: 256;        // the largest SysEx passed on, F0 and F7 included; longer ones are dropped and counted
MIDI_QUEUE_MESSAGES :: 1024;    // each input's queue, in messages; what doesn't fit is dropped and counted

// An input the backend can open. `name` is how it's chosen and recognized again after it comes back: the backend
// makes names unique ("Keyboard (2)" for the second of two).
Midi_Port :: struct {
    name: string;
    id: u64;            // the backend's: ALSA's client << 8 | port, or WinMM's device number
    detail: string;     // shown by --list only, such as ALSA's "20:0"
}

// What a platform gives. Every procedure runs on the main thread. Names and errors may be temporary.
Midi_Backend :: struct {
    data: *void;
    name: string;
    // The inputs there are now, in a stable order, or an error.
    list: (data: *void, ports: *[..] Midi_Port) -> error: string;
    // Starts delivering the port's bytes into the input with [midi_input_bytes], from a thread of the backend's.
    open: (data: *void, port: Midi_Port, input: *Midi_Input) -> error: string;
    // Stops it. After this returns, nothing more is written into `input` by the backend.
    close: (data: *void, input: *Midi_Input);
    // True when the inputs may have changed since the last call: a device came or went.
    changed: (data: *void) -> bool;
    // Closes the backend itself, after every input is closed.
    shut: (data: *void);
}

// One entry of an input's queue: a message of up to three bytes in `data`, or a SysEx whose `count` bytes (F0 to F7)
// follow this header in the queue's slot.
Live_Midi_Message :: struct {
    time: s64;          // nanoseconds of current_time_monotonic, when the backend received it
    count: u16;
    sysex: bool;
    data: [3] u8;
}

// An open input: its queue, its parser, and what was lost. The producer side ([midi_input_bytes]) belongs to the
// backend's thread, the consumer side to the audio callback, and the rest to the main thread.
Midi_Input :: struct {
    queue: Rt.Spsc_Queue;
    // Flags, 0 or 1, as u32 for atomics on every compiler.
    ready: u32;                     // the queue exists: written once by the main thread, read by the audio callback
    in_use: u32;                    // open; a closed input's queue is still drained
    name: string;                   // the port's, from the heap; the main thread's
    backend_data: *void;            // the backend's, per input (a WinMM handle and its buffers)
    id: u64;

    // The producer's.
    parser: Midi.Midi_Parser;
    sysex_data: [MIDI_SYSEX_LIMIT - 2] u8;
    generation_seen: u32;
    generation: u32;                // the main thread adds one when it reopens the input: the producer then resets its parser

    // Counted by the producer, read by the main thread.
    dropped_full: s64;              // messages lost because the queue was full
    dropped_sysex: s64;             // SysEx messages longer than MIDI_SYSEX_LIMIT
    received: s64;
    // Counted by the audio callback.
    sysex_unused: s64;              // SysEx that reached the audio thread, which plugins can't take yet
}

// Every input, and what the command line asked for.
Live_Midi :: struct {
    backend: Midi_Backend;
    have_backend: bool;
    inputs: [MAX_MIDI_INPUTS + 1] Midi_Input;   // the last is for connections others make (ALSA's aconnect), if the backend has them
    wanted: [] Midi_Wanted;
    queue_messages := MIDI_QUEUE_MESSAGES;
    reported: [MAX_MIDI_INPUTS + 1] struct { full: s64; sysex: s64; unused: s64; };
    too_many_reported: bool;
    last_check: float64;
}

// One --midi-in, resolved against the inputs there were at start.
Midi_Wanted :: struct {
    all: bool;          // "all": every input, now and later
    exact: string;      // a number from --list: that input's name
    part: string;       // text: every input whose name holds it, ignoring case
    text: string;       // what was asked, for messages
}

// Resolves the --midi-in values against the inputs listed at start. "all" and text also take inputs that appear
// later; a number names the input it was at start, which is then recognized by its name. The error is temporary.
resolve_midi_wanted :: (values: [] string, ports: [] Midi_Port) -> [] Midi_Wanted, error: string {
    result: [..] Midi_Wanted;
    for values {
        w: Midi_Wanted;
        w.text = it;
        number, ok, rest := string_to_int(it);
        if to_lower_copy(it,, temp) == "all" {
            w.all = true;
        } else if ok && !rest {
            if number < 0 || number >= ports.count {
                array_free(result);
                if !ports.count return .[], tprint("no MIDI input % (there are none)", it);
                return .[], tprint("no MIDI input %: --list numbers them 0 to %", it, ports.count - 1);
            }
            w.exact = copy_string(ports[number].name);
        } else {
            w.part = to_lower_copy(it);
        }
        array_add(*result, w);
    }
    return result, "";
}

free_midi_wanted :: (wanted: [] Midi_Wanted) {
    for wanted { free(it.exact); free(it.part); }
    array_free(wanted);
}

// Whether an input of this name is wanted.
midi_port_wanted :: (wanted: [] Midi_Wanted, name: string) -> bool {
    lower := to_lower_copy(name,, temp);
    for wanted {
        if it.all return true;
        if it.exact && it.exact == name return true;
        if it.part && contains(lower, it.part) return true;
    }
    return false;
}

// Makes names unique in list order: the second "Keyboard" becomes "Keyboard (2)". Names are replaced with temporary
// copies where they change.
make_midi_names_unique :: (ports: [] Midi_Port) {
    original := NewArray(ports.count, string,, temp);
    for ports original[it_index] = it.name;
    for i: 0..ports.count - 1 {
        n := 1;
        for j: 0..i - 1 if original[j] == original[i] n += 1;
        if n > 1 ports[i].name = tprint("% (%)", original[i], n);
    }
}

// What to do, given the inputs there are and the names of those open: which of `ports` to open, and which open names
// to close because their input is gone. The arrays are temporary.
plan_midi_inputs :: (wanted: [] Midi_Wanted, ports: [] Midi_Port, open_names: [] string) -> to_open: [] int, to_close: [] int {
    to_open: [..] int;
    to_close: [..] int;
    to_open.allocator = temp;
    to_close.allocator = temp;
    for ports {
        if !midi_port_wanted(wanted, it.name) continue;
        already := false;
        for o: open_names if o == it.name { already = true; break; }
        if !already array_add(*to_open, it_index);
    }
    for o: open_names {
        present := false;
        for ports if it.name == o { present = true; break; }
        if !present array_add(*to_close, it_index);
    }
    return to_open, to_close;
}

// Main thread: lists the backend's inputs and opens those wanted, closes those that are gone, and reports losses.
// Called at start and then every so often; it lists again only when the backend says something changed, or once a
// second for a backend that can't tell. `log` gets each line to print.
update_midi_inputs :: (live: *Live_Midi, now_seconds: float64, log: (line: string, data: *void), log_data: *void, force := false) {
    if !live.have_backend return;
    changed := live.backend.changed(live.backend.data);
    if force || changed || now_seconds - live.last_check >= 1 {
        live.last_check = now_seconds;
        ports: [..] Midi_Port;
        ports.allocator = temp;
        error := live.backend.list(live.backend.data, *ports);
        if error { log(tprint("MIDI: %", error), log_data); return; }
        make_midi_names_unique(ports);
        open_names: [..] string;
        open_names.allocator = temp;
        open_index: [..] int;
        open_index.allocator = temp;
        for * live.inputs if it.in_use && it_index < MAX_MIDI_INPUTS { array_add(*open_names, it.name); array_add(*open_index, it_index); }
        to_open, to_close := plan_midi_inputs(live.wanted, ports, open_names);
        for to_close {
            input := *live.inputs[open_index[it]];
            live.backend.close(live.backend.data, input);
            atomic_write(*input.in_use, 0);
            log(tprint("MIDI input \"%\" is gone; it's opened again if it comes back", input.name), log_data);
        }
        for to_open {
            port := ports[it];
            input, error := take_midi_input(live, port.name);
            if error {
                if !live.too_many_reported log(error, log_data);
                live.too_many_reported = true;
                continue;
            }
            input.id = port.id;
            open_error := live.backend.open(live.backend.data, port, input);
            if open_error { log(tprint("MIDI input \"%\" won't open: %", port.name, open_error), log_data); continue; }
            atomic_write(*input.in_use, 1);
            log(tprint("MIDI input from \"%\"", port.name), log_data);
        }
    }
    report_midi_losses(live, log, log_data);
}

// Main thread: gives an input its queue. The audio callback may read it once `ready` is set.
init_midi_input :: (input: *Midi_Input, messages: int) -> bool {
    if !Rt.init(*input.queue, size_of(Live_Midi_Message) + MIDI_SYSEX_LIMIT, messages) return false;
    input.parser.sysex_buffer = input.sysex_data;
    atomic_write(*input.ready, 1);
    return true;
}

// Main thread: prints what was lost since the last report.
report_midi_losses :: (live: *Live_Midi, log: (line: string, data: *void), log_data: *void) {
    for * live.inputs {
        if !it.ready continue;
        r := *live.reported[it_index];
        full := atomic_read(*it.dropped_full);
        sysex := atomic_read(*it.dropped_sysex);
        unused := atomic_read(*it.sysex_unused);
        name := ifx it_index == MAX_MIDI_INPUTS then "connected by another program" else it.name;
        if full != r.full log(tprint("MIDI \"%\": % messages dropped in all, as the audio thread fell behind", name, full), log_data);
        if sysex != r.sysex log(tprint("MIDI \"%\": % SysEx messages over % bytes dropped in all", name, sysex, MIDI_SYSEX_LIMIT), log_data);
        if unused != r.unused log(tprint("MIDI \"%\": % SysEx messages received, which plugins can't take yet", name, unused), log_data);
        r.* = .{full, sysex, unused};
    }
}

// Main thread, at exit: closes every input and the backend, and frees the queues. The audio device must be stopped.
close_live_midi :: (live: *Live_Midi) {
    if live.have_backend {
        for * live.inputs if it.in_use { live.backend.close(live.backend.data, it); it.in_use = 0; }
        live.backend.shut(live.backend.data);
    }
    for * live.inputs {
        if it.ready Rt.close(*it.queue);
        free(it.name);
        it.* = .{};
    }
    free_midi_wanted(live.wanted);
    live.wanted = .[];
    live.have_backend = false;
}

// ---- The producer: a backend's thread ------------------------------------------------------------------------

// Parses bytes an input received at `time` (nanoseconds of current_time_monotonic) and queues the messages. Running
// status, real-time bytes between others' and SysEx split over several calls are the parser's. Active sensing is
// dropped: it only says the cable is there. Called by one thread per input at a time; nothing here allocates.
midi_input_bytes :: (input: *Midi_Input, bytes: [] u8, time: s64) {
    generation := atomic_read(*input.generation);
    if generation != input.generation_seen {
        input.generation_seen = generation;
        Midi.reset(*input.parser);
    }
    rest := bytes;
    while rest.count {
        messages: [8] Midi.Midi_Message;
        count, used := Midi.parse(*input.parser, rest, messages);
        for i: 0..count - 1 queue_midi_message(input, messages[i], time);
        rest.data += used;
        rest.count -= used;
        if !count && !used break;
    }
}

// ---- The consumer: the audio callback ------------------------------------------------------------------------

// Where an event received at `time` lands in a callback of `frames` frames that started at `now`: the events of the
// `frames`-long span before `now` are spread over the callback at the sample rate, so they keep their spacing to the
// sample, one callback late. Earlier ones (the callback came late) land on frame 0. -1 for one at or after `now`,
// which waits for the next callback.
live_midi_frame :: (time: s64, now: s64, frames: int, sample_rate: float64) -> int {
    if time >= now return -1;
    span := cast(s64) (cast(float64) frames * 1.0e9 / sample_rate + 0.5);
    start := now - span;
    if time <= start return 0;
    frame := cast(int) floor(cast(float64) (time - start) * sample_rate / 1.0e9);
    return clamp(frame, 0, frames - 1);
}

// One audio callback's view of the live inputs: [begin_live_midi], then [next_live_midi] until it says none.
Live_Midi_Cursor :: struct {
    live: *Live_Midi;
    now: s64;
    frames: int;
    sample_rate: float64;
    last_frame: int;
}

// Audio thread: starts a callback of `frames` frames at `now`, read from current_time_monotonic at its start.
begin_live_midi :: (live: *Live_Midi, now: s64, frames: int, sample_rate: float64) -> Live_Midi_Cursor {
    return .{live = live, now = now, frames = frames, sample_rate = sample_rate};
}

// Audio thread: the earliest message due in this callback across the inputs, with its frame in the callback (never
// before the last one given, so events stay in order), or false when none is due before `before_frame`. The
// message's bytes stay valid until [take_live_midi].
next_live_midi :: (c: *Live_Midi_Cursor, before_frame: int) -> frame: int, input: int, message: *Live_Midi_Message, ok: bool {
    best := -1;
    best_time: s64;
    best_message: *Live_Midi_Message;
    for * c.live.inputs {
        if !atomic_read(*it.ready) continue;
        bytes, ok := Rt.begin_receive(*it.queue);
        if !ok continue;
        m := cast(*Live_Midi_Message) bytes.data;
        if m.time >= c.now continue;
        if best < 0 || m.time < best_time { best = it_index; best_time = m.time; best_message = m; }
    }
    if best < 0 return -1, -1, null, false;
    frame := max(live_midi_frame(best_time, c.now, c.frames, c.sample_rate), c.last_frame);
    if frame >= before_frame return -1, -1, null, false;
    return frame, best, best_message, true;
}

// Audio thread: gives back the message [next_live_midi] returned, as delivered at `frame`.
take_live_midi :: (c: *Live_Midi_Cursor, input: int, frame: int) {
    c.last_frame = frame;
    Rt.end_receive(*c.live.inputs[input].queue);
}

// The plugin's event for a message of up to three bytes: notes on and off become NOTE_ON and NOTE_OFF (a note on with
// velocity 0 is an off), everything else MIDI. The same as for MIDI files.
midi_bytes_to_event :: (data: [3] u8) -> Plugin_Event {
    e: Plugin_Event;
    status := data[0] & 0xf0;
    channel := cast(s16) (data[0] & 0x0f);
    if status == 0x90 && data[2] > 0 {
        e.kind = .NOTE_ON;
        e.note = .{-1, 0, channel, cast(s16) data[1], cast(float64) data[2] / 127.0};
    } else if status == 0x80 || status == 0x90 {
        e.kind = .NOTE_OFF;
        velocity := ifx status == 0x80 then data[2] else 0;
        e.note = .{-1, 0, channel, cast(s16) data[1], cast(float64) velocity / 127.0};
    } else {
        e.kind = .MIDI;
        e.midi = data;
    }
    return e;
}

// Audio thread: delivers the file's and the live inputs' events due in the stretch [from, from + frames) of the
// callback, in time order, each at its own sample. `file_base` is the frame count at the callback's start, in the
// file's frames. SysEx is counted in its input's `sysex_unused` and not delivered: the core has no event for it.
deliver_due_events :: (runner: *Block_Runner, from: int, frames: int, file: [] Timed_Event, next_file: *int, file_base: s64, cursor: *Live_Midi_Cursor) {
    end := from + frames;
    while true {
        file_frame := -1;
        if next_file.* < file.count && file[next_file.*].frame < file_base + end {
            file_frame = max(cast(int) (file[next_file.*].frame - file_base), from);
        }
        live_frame, input, message, live_ok := -1, -1, cast(*Live_Midi_Message) null, false;
        if cursor && cursor.live live_frame, input, message, live_ok = next_live_midi(cursor, end);
        if file_frame < 0 && !live_ok break;
        if file_frame >= 0 && (!live_ok || file_frame <= live_frame) {
            event := file[next_file.*].event;
            at := file_frame - from;
            advance(runner, at);
            event.time = cast(s32) at;
            deliver(runner, *event);
            next_file.* += 1;
        } else {
            at := max(live_frame, from) - from;
            advance(runner, at);
            if message.sysex {
                // Where SysEx plugs in once the core has an event for it: the message's `count` bytes, F0 to F7,
                // follow `message` in its slot (see queue_midi_message), valid until take_live_midi below.
                atomic_add(*cursor.live.inputs[input].sysex_unused, 1);
            } else {
                event := midi_bytes_to_event(message.data);
                event.time = cast(s32) at;
                deliver(runner, *event);
            }
            take_live_midi(cursor, input, live_frame);
        }
    }
}

#scope_file

// Main thread: the input for this name, the one it had before if it had one, else a new one with its queue.
take_midi_input :: (live: *Live_Midi, name: string) -> *Midi_Input, error: string {
    for * live.inputs if it_index < MAX_MIDI_INPUTS && it.ready && it.name == name && !it.in_use {
        atomic_add(*it.generation, 1);
        return it, "";
    }
    for * live.inputs if it_index < MAX_MIDI_INPUTS && !it.ready {
        if !init_midi_input(it, live.queue_messages) return null, "MIDI: no memory for another input";
        it.name = copy_string(name);
        return it, "";
    }
    return null, tprint("MIDI: only % inputs can be open at once; \"%\" and any more stay closed", MAX_MIDI_INPUTS, name);
}

queue_midi_message :: (input: *Midi_Input, m: Midi.Midi_Message, time: s64) {
    if m.kind == .ACTIVE_SENSING return;
    if m.kind == .SYSEX {
        // The parser keeps what fits in its buffer and says it overflowed; such a message is dropped whole.
        if input.parser.sysex_overflowed { atomic_add(*input.dropped_sysex, 1); return; }
        count := m.sysex.count + 2;
        slot := Rt.begin_send(*input.queue);
        if !slot.count { atomic_add(*input.dropped_full, 1); return; }
        header := cast(*Live_Midi_Message) slot.data;
        header.* = .{time = time, count = cast(u16) count, sysex = true};
        body := slot.data + size_of(Live_Midi_Message);
        body[0] = 0xF0;
        memcpy(body + 1, m.sysex.data, m.sysex.count);
        body[count - 1] = 0xF7;
        Rt.end_send(*input.queue, size_of(Live_Midi_Message) + count);
        atomic_add(*input.received, 1);
        return;
    }
    bytes, count := Midi.encode(m);
    if !count return;
    message := Live_Midi_Message.{time = time, count = cast(u16) count, data = bytes};
    if !Rt.send(*input.queue, *message) { atomic_add(*input.dropped_full, 1); return; }
    atomic_add(*input.received, 1);
}
