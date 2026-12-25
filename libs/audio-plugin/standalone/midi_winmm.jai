// Live MIDI input on Windows, through WinMM's midiIn procedures (winmm.dll, part of Windows). Each open device calls
// back on a thread of the system's, which is its input's producer: short messages and SysEx buffers go through the
// input's parser like any bytes. WinMM tells nothing of devices coming and going without a window, so the inputs are
// listed again once a second.
//
// The structures are mmsystem.h's, which packs them to 1 byte (pshpack1.h): MIDIHDR's lpNext is at 28, not 32. The
// sizes and offsets below were checked against mingw-w64's headers (12.0.0) with clang's static asserts.

// MIDIINCAPSW: 76 bytes.
// Not public: what a user of the standalone has is its command line (see STANDALONE.md). tests/live_midi.jai #loads
// this file to test it.
#scope_module

Midi_In_Caps :: struct {
    mid: u16;
    pid: u16;
    driver_version: u32;
    name: [32] u16;             // szPname, ended by a 0 unless it fills all 32
    support: u32;
}
#assert size_of(Midi_In_Caps) == 76;

// MIDIHDR, packed: 112 bytes on x64. The pointers after dwFlags aren't 8-byte aligned, so they're held as halves.
Midi_Hdr :: struct {
    data: *u8;                  // 0: lpData
    buffer_length: u32;         // 8
    bytes_recorded: u32;        // 12
    user: u64;                  // 16
    flags: u32;                 // 24
    next: [2] u32;              // 28: lpNext
    reserved: [2] u32;          // 36
    offset: u32;                // 44
    reserved_8: [16] u32;       // 48: dwReserved[8]
}
#assert size_of(Midi_Hdr) == 112;

MIM_CLOSE :: 0x3C2;
MIM_DATA :: 0x3C3;
MIM_LONGDATA :: 0x3C4;
MIM_ERROR :: 0x3C5;
MIM_LONGERROR :: 0x3C6;
MIM_MOREDATA :: 0x3CC;
MIDIERR_STILLPLAYING :: 65;
CALLBACK_FUNCTION :: 0x30000;

// The bytes of a short message as WinMM packs it: status in the low byte, then the data bytes; only as many as the
// status has.
winmm_short_bytes :: (packed: u64, out: *[3] u8) -> [] u8 {
    status := cast(u8) (packed & 0xff);
    out.*[0] = status;
    out.*[1] = cast(u8) ((packed >> 8) & 0xff);
    out.*[2] = cast(u8) ((packed >> 16) & 0xff);
    result: [] u8;
    result.data = out.data;
    result.count = ifx status < 0x80 then 0 else 1 + Midi.data_byte_count(status);
    return result;
}

// What WinMM's callback does with a message, but call WinMM: it parses short messages and SysEx buffers into the
// input, counts a SysEx buffer WinMM says is bad (MIM_LONGERROR: its bytes are dropped, and the parser starts
// afresh), and marks the input lost when the device closes without being asked to. Returns the SysEx buffer to give
// back to WinMM with midiInAddBuffer, or null: a buffer not given back is one fewer for good.
winmm_message :: (input: *Midi_Input, message: u32, param1: u64, time: s64, closing: bool) -> give_back: *Midi_Hdr {
    if message == MIM_DATA || message == MIM_MOREDATA {
        out: [3] u8;
        bytes := winmm_short_bytes(param1, *out);
        if bytes.count midi_input_bytes(input, bytes, time);
    } else if message == MIM_LONGDATA || message == MIM_LONGERROR {
        header := cast(*Midi_Hdr) param1;
        if message == MIM_LONGERROR {
            atomic_add(*input.dropped_sysex, 1);
            Midi.reset(*input.parser);
        } else {
            bytes: [] u8;
            bytes.data = header.data;
            bytes.count = header.bytes_recorded;
            if bytes.count midi_input_bytes(input, bytes, time);
        }
        if !closing return header;
    } else if message == MIM_CLOSE {
        if !closing atomic_write(*input.lost, 1);
    }
    return null;
}

#if OS == .WINDOWS {

// Opens WinMM as the platform's [Midi_Backend].
open_winmm_midi :: (live: *Live_Midi, client_name: string) -> Midi_Backend, error: string {
    b: Midi_Backend;
    b.data = New(Winmm_Midi);
    b.name = "WinMM";
    b.list = (data: *void, ports: *[..] Midi_Port) -> string {
        Utf8 :: #import "Windows_Utf8";
        for 0..cast(int) winmm_count() - 1 {
            caps: Midi_In_Caps;
            if winmm_caps(cast(u64) it, *caps, size_of(Midi_In_Caps)) != 0 continue;
            n := 0;
            while n < caps.name.count && caps.name[n] n += 1;
            name := Utf8.wide_to_utf8(caps.name.data, cast(s32) n,, temp);
            array_add(ports, .{name = name, id = cast(u64) it, detail = tprint("device %", it)});
        }
        return "";
    };
    b.open = (data: *void, port: Midi_Port, input: *Midi_Input) -> string {
        w := New(Winmm_Input);
        w.input = input;
        r := winmm_open(*w.handle, cast(u32) port.id, cast(*void) winmm_callback, cast(u64) w, CALLBACK_FUNCTION);
        if r != 0 { free(w); return tprint("midiInOpen gave %", r); }
        for * w.headers {
            it.data = w.buffers[it_index].data;
            it.buffer_length = SYSEX_BUFFER_BYTES;
            winmm_prepare(w.handle, it, size_of(Midi_Hdr));
            winmm_add_buffer(w.handle, it, size_of(Midi_Hdr));
        }
        input.backend_data = w;
        if winmm_start(w.handle) != 0 { close_winmm_input(w); input.backend_data = null; return "midiInStart failed"; }
        return "";
    };
    b.close = (data: *void, input: *Midi_Input) {
        w := cast(*Winmm_Input) input.backend_data;
        if !w return;
        close_winmm_input(w);
        input.backend_data = null;
    };
    b.changed = (data: *void) -> bool { return atomic_exchange(*(cast(*Winmm_Midi) data).changed, 0) != 0; };
    b.shut = (data: *void) { free(data); };
    winmm_backend = cast(*Winmm_Midi) b.data;
    return b, "";
}

}

#scope_file

#if OS == .WINDOWS {

winmm :: #system_library "winmm";
winmm_count :: () -> u32 #foreign winmm "midiInGetNumDevs";
winmm_caps :: (id: u64, caps: *Midi_In_Caps, size: u32) -> u32 #foreign winmm "midiInGetDevCapsW";
winmm_open :: (handle: **void, id: u32, callback: *void, instance: u64, flags: u32) -> u32 #foreign winmm "midiInOpen";
winmm_start :: (handle: *void) -> u32 #foreign winmm "midiInStart";
winmm_stop :: (handle: *void) -> u32 #foreign winmm "midiInStop";
winmm_reset :: (handle: *void) -> u32 #foreign winmm "midiInReset";
winmm_close :: (handle: *void) -> u32 #foreign winmm "midiInClose";
winmm_prepare :: (handle: *void, header: *Midi_Hdr, size: u32) -> u32 #foreign winmm "midiInPrepareHeader";
winmm_unprepare :: (handle: *void, header: *Midi_Hdr, size: u32) -> u32 #foreign winmm "midiInUnprepareHeader";
winmm_add_buffer :: (handle: *void, header: *Midi_Hdr, size: u32) -> u32 #foreign winmm "midiInAddBuffer";

SYSEX_BUFFERS :: 4;
SYSEX_BUFFER_BYTES :: 1024;     // a longer SysEx arrives in several; the parser joins them

Winmm_Input :: struct {
    handle: *void;
    input: *Midi_Input;
    closing: u32;       // 1 while closing (u32 for the official compiler's Atomics)
    headers: [SYSEX_BUFFERS] Midi_Hdr;
    buffers: [SYSEX_BUFFERS] [SYSEX_BUFFER_BYTES] u8;
}

Winmm_Midi :: struct {
    changed: u32;
}

winmm_backend: *Winmm_Midi;

// Closes the device and frees `w`, unless WinMM won't let go of it: then `w` is left allocated, since the driver may
// still hold its buffers, and false is returned.
close_winmm_input :: (w: *Winmm_Input) -> bool {
    atomic_write(*w.closing, 1);     // the callback stops giving buffers back
    winmm_stop(w.handle);
    winmm_reset(w.handle);              // returns every buffer, through the callback
    // A buffer the callback gave back just before `closing` was seen is still queued: reset again and retry.
    ok := true;
    for * w.headers {
        r := winmm_unprepare(w.handle, it, size_of(Midi_Hdr));
        tries := 0;
        while r == MIDIERR_STILLPLAYING && tries < 50 {
            winmm_reset(w.handle);
            sleep_milliseconds(2);
            r = winmm_unprepare(w.handle, it, size_of(Midi_Hdr));
            tries += 1;
        }
        if r != 0 ok = false;
    }
    if winmm_close(w.handle) != 0 ok = false;
    if ok free(w);
    return ok;
}

// On WinMM's thread. Calls nothing of WinMM's but midiInAddBuffer, which gives a SysEx buffer back.
winmm_callback :: (handle: *void, message: u32, instance: u64, param1: u64, param2: u64) #c_call {
    w := cast(*Winmm_Input) instance;
    fresh: #Context;
    push_context fresh {
        time := to_nanoseconds(current_time_monotonic());
        give_back := winmm_message(w.input, message, param1, time, atomic_read(*w.closing) != 0);
        if give_back winmm_add_buffer(handle, give_back, size_of(Midi_Hdr));
        if message == MIM_CLOSE && winmm_backend atomic_write(*winmm_backend.changed, 1);
    }
}


}
