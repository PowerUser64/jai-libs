// Live MIDI input on Linux, through the ALSA sequencer: the program is a sequencer client with one port that takes
// input, and connects the ports asked for to it. libasound.so.2 is loaded with dlopen when MIDI input is asked for, as
// libX11 is for the window, so the program needs nothing to build and runs without it (with no MIDI input).
//
// The sequencer's events are turned back into MIDI bytes here ([alsa_event_bytes]) rather than with alsa-lib's
// snd_midi_event_decode, so that this part is tested without the library: against events alsa-lib's own encoder
// made, whose bytes the tests hold. The layout is snd_seq_event_t's from alsa-lib's seq_event.h (1.2.16), 28 bytes,
// the same on every Linux target: the ext union member is packed.

// Not public: what a user of the standalone has is its command line (see STANDALONE.md). tests/live_midi.jai #loads
// this file to test it.
#scope_module

Alsa_Seq_Event :: struct {
    type: u8;
    flags: u8;
    tag: u8;
    queue: u8;
    time: [2] u32;              // a tick or seconds and nanoseconds: unused here
    source_client: u8;
    source_port: u8;
    dest_client: u8;
    dest_port: u8;
    data: [12] u8;              // a union: note (channel, note, velocity, off velocity, duration), ctrl (channel, 3 unused, param u32, value s32), ext (len u32, ptr, packed)
}
#assert size_of(Alsa_Seq_Event) == 28;

// Event types and flags, from seq_event.h.
ALSA_NOTEON :: 6;
ALSA_NOTEOFF :: 7;
ALSA_KEYPRESS :: 8;
ALSA_CONTROLLER :: 10;
ALSA_PGMCHANGE :: 11;
ALSA_CHANPRESS :: 12;
ALSA_PITCHBEND :: 13;
ALSA_CONTROL14 :: 14;
ALSA_NONREGPARAM :: 15;
ALSA_REGPARAM :: 16;
ALSA_SONGPOS :: 20;
ALSA_SONGSEL :: 21;
ALSA_QFRAME :: 22;
ALSA_START :: 30;
ALSA_CONTINUE :: 31;
ALSA_STOP :: 32;
ALSA_CLOCK :: 36;
ALSA_TUNE_REQUEST :: 40;
ALSA_RESET :: 41;
ALSA_SENSING :: 42;
ALSA_CLIENT_START :: 60;
ALSA_CLIENT_EXIT :: 61;
ALSA_PORT_EXIT :: 64;
ALSA_PORT_CHANGE :: 65;         // 60 to 65: clients and ports starting, leaving and changing
ALSA_SYSEX :: 130;
ALSA_LENGTH_MASK :: 12;
ALSA_LENGTH_VARIABLE :: 4;

// The MIDI bytes of a sequencer event: written into `out`, or for a SysEx chunk a view of its data (whose first chunk
// starts with F0 and whose last ends with F7; the input's parser joins them). Empty for events that aren't MIDI.
// `ext` is what a SysEx's pointer points at, given separately so that recorded events can be decoded.
alsa_event_bytes :: (ev: *Alsa_Seq_Event, out: *[12] u8, ext: *u8) -> [] u8 {
    d := ev.data;
    channel := d[0] & 0x0f;
    u32_at :: (d: [12] u8, at: int) -> u32 { v: u32; memcpy(*v, d.data + at, 4); return v; }
    param := u32_at(d, 4);
    value := cast,no_check(s32) u32_at(d, 8);
    n := 0;
    put :: (b: u8) #expand { out.*[n] = b; n += 1; }
    seven :: (v: s64) -> u8 { return cast(u8) (v & 0x7f); }
    if ev.type == {
        case ALSA_NOTEON;     put(0x90 | channel); put(d[1] & 0x7f); put(d[2] & 0x7f);
        case ALSA_NOTEOFF;    put(0x80 | channel); put(d[1] & 0x7f); put(d[2] & 0x7f);
        case ALSA_KEYPRESS;   put(0xa0 | channel); put(d[1] & 0x7f); put(d[2] & 0x7f);
        case ALSA_CONTROLLER; put(0xb0 | channel); put(seven(param)); put(seven(value));
        case ALSA_PGMCHANGE;  put(0xc0 | channel); put(seven(value));
        case ALSA_CHANPRESS;  put(0xd0 | channel); put(seven(value));
        case ALSA_PITCHBEND;
            v := clamp(cast(s64) value, -8192, 8191) + 8192;
            put(0xe0 | channel); put(seven(v)); put(seven(v >> 7));
        case ALSA_CONTROL14;
            // A 14-bit controller: MSB on the controller, LSB on the one 32 above, as alsa-lib's decoder sends it.
            if param < 32 {
                put(0xb0 | channel); put(seven(param)); put(seven(value >> 7));
                put(0xb0 | channel); put(seven(param + 32)); put(seven(value));
            } else {
                put(0xb0 | channel); put(seven(param)); put(seven(value));
            }
        case ALSA_NONREGPARAM; #through;
        case ALSA_REGPARAM;
            // NRPN (CC 99, 98) or RPN (CC 101, 100), then data entry (CC 6, 38).
            msb: u8 = xx ifx ev.type == ALSA_NONREGPARAM then 99 else 101;
            put(0xb0 | channel); put(msb); put(seven(param >> 7));
            put(0xb0 | channel); put(msb - 1); put(seven(param));
            put(0xb0 | channel); put(6); put(seven(value >> 7));
            put(0xb0 | channel); put(38); put(seven(value));
        case ALSA_SONGPOS;    put(0xf2); put(seven(value)); put(seven(value >> 7));
        case ALSA_SONGSEL;    put(0xf3); put(seven(value));
        case ALSA_QFRAME;     put(0xf1); put(seven(value));
        case ALSA_START;      put(0xfa);
        case ALSA_CONTINUE;   put(0xfb);
        case ALSA_STOP;       put(0xfc);
        case ALSA_CLOCK;      put(0xf8);
        case ALSA_TUNE_REQUEST; put(0xf6);
        case ALSA_RESET;      put(0xff);
        case ALSA_SENSING;    put(0xfe);
        case ALSA_SYSEX;
            if (ev.flags & ALSA_LENGTH_MASK) != ALSA_LENGTH_VARIABLE || !ext return .[];
            view: [] u8;
            view.count = u32_at(d, 0);
            view.data = ext;
            return view;
    }
    result: [] u8;
    result.data = out.data;
    result.count = n;
    return result;
}

// An announcement from the system's port 0:1: true if ports may have changed. A port or client that left marks the
// inputs connected to it `lost` (data.addr: client, then port), so the main thread closes them even if the same
// address is back by the time it lists again, as then the connection is gone. `sources` holds each input's address,
// client << 8 | port, or -1.
alsa_announcement :: (ev: *Alsa_Seq_Event, sources: [] s64, inputs: [] Midi_Input) -> changed: bool {
    if ev.type < ALSA_CLIENT_START || ev.type > ALSA_PORT_CHANGE return false;
    if ev.type == ALSA_PORT_EXIT || ev.type == ALSA_CLIENT_EXIT {
        client := cast(s64) ev.data[0];
        port := cast(s64) ev.data[1];
        for sources {
            source := atomic_read(*sources[it_index]);
            if source < 0 || (source >> 8) != client continue;
            if ev.type == ALSA_PORT_EXIT && (source & 0xff) != port continue;
            atomic_write(*inputs[it_index].lost, 1);
        }
    }
    return true;
}

// The alsa-lib procedures used, each named as in alsa-lib without its "snd_".
Alsa_Api :: struct {
    seq_open: (handle: **void, name: *u8, streams: s32, mode: s32) -> s32 #c_call;
    seq_close: (seq: *void) -> s32 #c_call;
    seq_set_client_name: (seq: *void, name: *u8) -> s32 #c_call;
    seq_create_simple_port: (seq: *void, name: *u8, caps: u32, type: u32) -> s32 #c_call;
    seq_client_id: (seq: *void) -> s32 #c_call;
    seq_nonblock: (seq: *void, nonblock: s32) -> s32 #c_call;
    seq_connect_from: (seq: *void, my_port: s32, client: s32, port: s32) -> s32 #c_call;
    seq_disconnect_from: (seq: *void, my_port: s32, client: s32, port: s32) -> s32 #c_call;
    seq_event_input: (seq: *void, event: **Alsa_Seq_Event) -> s32 #c_call;
    seq_poll_descriptors_count: (seq: *void, events: s16) -> s32 #c_call;
    seq_poll_descriptors: (seq: *void, fds: *void, space: u32, events: s16) -> s32 #c_call;
    seq_client_info_malloc: (info: **void) -> s32 #c_call;
    seq_client_info_free: (info: *void) #c_call;
    seq_client_info_set_client: (info: *void, client: s32) #c_call;
    seq_client_info_get_client: (info: *void) -> s32 #c_call;
    seq_client_info_get_name: (info: *void) -> *u8 #c_call;
    seq_query_next_client: (seq: *void, info: *void) -> s32 #c_call;
    seq_port_info_malloc: (info: **void) -> s32 #c_call;
    seq_port_info_free: (info: *void) #c_call;
    seq_port_info_set_client: (info: *void, client: s32) #c_call;
    seq_port_info_set_port: (info: *void, port: s32) #c_call;
    seq_port_info_get_port: (info: *void) -> s32 #c_call;
    seq_port_info_get_capability: (info: *void) -> u32 #c_call;
    seq_port_info_get_name: (info: *void) -> *u8 #c_call;
    seq_query_next_port: (seq: *void, info: *void) -> s32 #c_call;
    strerror: (error: s32) -> *u8 #c_call;
}

#if OS == .LINUX {

alsa: Alsa_Api;     // loaded by load_alsa

// Loads libasound.so.2 and every procedure above. The error is temporary text naming what's missing.
load_alsa :: () -> error: string {
    if alsa_loaded return "";
    Posix :: #import "POSIX";
    lib := Posix.dlopen("libasound.so.2", Posix.RTLD_NOW | Posix.RTLD_LOCAL);
    if !lib return "no libasound.so.2 (alsa-lib isn't installed)";
    info := type_info(Alsa_Api);
    for info.members {
        symbol := Posix.dlsym(lib, temp_c_string(tprint("snd_%", it.name)));
        if !symbol return tprint("libasound.so.2 has no snd_%", it.name);
        (cast(**void) ((cast(*u8) *alsa) + it.offset_in_bytes)).* = symbol;
    }
    alsa_loaded = true;
    return "";
}

// Opens the sequencer as a client named `client_name`, with one input port, told of ports that come and go.
open_alsa_midi :: (live: *Live_Midi, client_name: string) -> Midi_Backend, error: string {
    error := load_alsa();
    if error return .{}, error;
    seq: *void;
    r := alsa.seq_open(*seq, "default", ALSA_OPEN_INPUT, 0);
    if r < 0 return .{}, tprint("the ALSA sequencer won't open: %", to_string(alsa.strerror(r)));
    alsa.seq_set_client_name(seq, temp_c_string(client_name));
    port := alsa.seq_create_simple_port(seq, "MIDI in", ALSA_CAP_WRITE | ALSA_CAP_SUBS_WRITE, ALSA_TYPE_MIDI_GENERIC | ALSA_TYPE_APPLICATION);
    if port < 0 { alsa.seq_close(seq); return .{}, tprint("no ALSA sequencer port: %", to_string(alsa.strerror(port))); }
    alsa.seq_connect_from(seq, port, 0, 1);     // the system's announcements: ports coming and going
    alsa.seq_nonblock(seq, 1);
    // Connections others make to this port (aconnect, qjackctl) arrive in the last input.
    other := *live.inputs[MAX_MIDI_INPUTS];
    if !init_midi_input(other, live.queue_messages) { alsa.seq_close(seq); return .{}, "no memory for MIDI input"; }
    other.in_use = 1;

    a := New(Alsa_Midi);
    a.seq = seq;
    a.client = alsa.seq_client_id(seq);
    a.port = port;
    a.live = live;
    for * a.sources it.* = -1;
    a.changed = 1;
    thread_init(*a.thread, alsa_reader);
    a.thread.data = a;
    thread_start(*a.thread);

    b: Midi_Backend;
    b.data = a;
    b.name = "ALSA sequencer";
    b.stable_ids = true;
    b.list = (data: *void, ports: *[..] Midi_Port) -> string { return alsa_list((cast(*Alsa_Midi) data).seq, (cast(*Alsa_Midi) data).client, ports); };
    b.open = (data: *void, port: Midi_Port, input: *Midi_Input) -> string {
        a := cast(*Alsa_Midi) data;
        index := input - a.live.inputs.data;
        atomic_write(*a.sources[index], cast(s64) port.id);
        r := alsa.seq_connect_from(a.seq, a.port, cast(s32) (port.id >> 8), cast(s32) (port.id & 0xff));
        if r < 0 { atomic_write(*a.sources[index], -1); return to_string(alsa.strerror(r)); }
        return "";
    };
    b.close = (data: *void, input: *Midi_Input) {
        a := cast(*Alsa_Midi) data;
        index := input - a.live.inputs.data;
        if index < 0 || index >= MAX_MIDI_INPUTS return;
        // Fails when the port has gone, which ends the connection anyway.
        alsa.seq_disconnect_from(a.seq, a.port, cast(s32) (input.id >> 8), cast(s32) (input.id & 0xff));
        atomic_write(*a.sources[index], -1);
    };
    b.changed = (data: *void) -> bool { return atomic_exchange(*(cast(*Alsa_Midi) data).changed, 0) != 0; };
    b.shut = (data: *void) {
        a := cast(*Alsa_Midi) data;
        atomic_write(*a.stop, 1);
        while !thread_is_done(*a.thread, 200) {}
        thread_deinit(*a.thread);
        alsa.seq_close(a.seq);
        free(a);
    };
    return b, "";
}

}

#scope_file

// Where a SysEx event's data is: its ext pointer.
alsa_event_ext :: (ev: *Alsa_Seq_Event) -> *u8 {
    p: *u8;
    memcpy(*p, ev.data.data + 4, size_of(*u8));
    return p;
}

#if OS == .LINUX {

alsa_loaded: bool;

ALSA_CAP_READ :: 1;
ALSA_CAP_WRITE :: 2;
ALSA_CAP_SUBS_READ :: 32;
ALSA_CAP_SUBS_WRITE :: 64;
ALSA_CAP_NO_EXPORT :: 128;
ALSA_TYPE_MIDI_GENERIC :: 2;
ALSA_TYPE_APPLICATION :: 1 << 20;
ALSA_OPEN_INPUT :: 2;
EAGAIN :: 11;
ENOSPC :: 28;

Alsa_Midi :: struct {
    seq: *void;
    client: s32;
    port: s32;
    live: *Live_Midi;
    thread: Thread;
    stop: u32;
    changed: u32;
    sources: [MAX_MIDI_INPUTS] s64;     // each input's ALSA address, client << 8 | port, or -1
}

// The ports others can be connected from: every client's readable, subscribable, exported ports but the system's
// and this program's own. Names are "client: port", or the port's alone when it starts with the client's.
alsa_list :: (seq: *void, own_client: s32, ports: *[..] Midi_Port) -> error: string {
    client_info, port_info: *void;
    if alsa.seq_client_info_malloc(*client_info) < 0 return "no memory";
    defer alsa.seq_client_info_free(client_info);
    if alsa.seq_port_info_malloc(*port_info) < 0 return "no memory";
    defer alsa.seq_port_info_free(port_info);
    alsa.seq_client_info_set_client(client_info, -1);
    while alsa.seq_query_next_client(seq, client_info) >= 0 {
        client := alsa.seq_client_info_get_client(client_info);
        if client == 0 || client == own_client continue;
        client_name := to_string(alsa.seq_client_info_get_name(client_info));
        alsa.seq_port_info_set_client(port_info, client);
        alsa.seq_port_info_set_port(port_info, -1);
        while alsa.seq_query_next_port(seq, port_info) >= 0 {
            caps := alsa.seq_port_info_get_capability(port_info);
            if (caps & (ALSA_CAP_READ | ALSA_CAP_SUBS_READ)) != (ALSA_CAP_READ | ALSA_CAP_SUBS_READ) || (caps & ALSA_CAP_NO_EXPORT) continue;
            port := alsa.seq_port_info_get_port(port_info);
            port_name := to_string(alsa.seq_port_info_get_name(port_info));
            name := ifx starts_with(port_name, client_name) then copy_string(port_name,, temp) else tprint("%: %", client_name, port_name);
            array_add(ports, .{name = name, id = ((cast(u64) client) << 8) | cast(u64) port, detail = tprint("%:%", client, port)});
        }
    }
    return "";
}

// The reader thread: waits for the sequencer, then turns each event into bytes for the input it came from.
alsa_reader :: (thread: *Thread) -> s64 {
    Posix :: #import "POSIX";
    a := cast(*Alsa_Midi) thread.data;
    fds: [4] Posix.pollfd;
    count := alsa.seq_poll_descriptors(a.seq, fds.data, fds.count, Posix.POLLIN);
    while !atomic_read(*a.stop) {
        Posix.poll(fds.data, xx count, 100);
        time := to_nanoseconds(current_time_monotonic());
        while true {
            ev: *Alsa_Seq_Event;
            r := alsa.seq_event_input(a.seq, *ev);
            if r == -ENOSPC { atomic_add(*a.live.backend_lost, 1); continue; }     // the sequencer's buffer overflowed; what's left reads on
            if r < 0 || !ev break;
            if ev.source_client == 0 {
                inputs: [] Midi_Input = a.live.inputs;
                inputs.count = MAX_MIDI_INPUTS;
                if alsa_announcement(ev, a.sources, inputs) atomic_write(*a.changed, 1);
                continue;
            }
            source := ((cast(s64) ev.source_client) << 8) | ev.source_port;
            input := *a.live.inputs[MAX_MIDI_INPUTS];
            for a.sources if atomic_read(*a.sources[it_index]) == source { input = *a.live.inputs[it_index]; break; }
            out: [12] u8;
            bytes := alsa_event_bytes(ev, *out, alsa_event_ext(ev));
            if bytes.count midi_input_bytes(input, bytes, time);
        }
    }
    return 0;
}


}
