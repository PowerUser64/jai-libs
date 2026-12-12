// The parts of the Audio Unit adapter that call nothing of Apple's themselves, only what the host or a test hands them: where
// each input's audio comes from, and the host's transport. They're apart from au/module.jai, which exists only on macOS, so that
// tests/au_parts.jai can run them on every platform. All of it runs in the host's render call or its main thread's, and
// none of it allocates.

#import "Basic";
#import "Math";
#import "audio-plugin";
C :: #import "audio-unit/c";

// audio-unit 0.1.0 has HostCallbackInfo's procedures as *void, and lacks what else this needs. Asked by type_info, and not by `#exists(C.name)`, which
// nobody has tried on the official compiler for a name in a module.
#assert #run type_info(C.HostCallbackInfo).members[1].type.type == .PROCEDURE "audio-plugin: the audio-unit library that this build found is too old. audio-plugin needs one newer than 0.1.0: get the current audio-unit from https://github.com/PowerUser64/jai-libs and put it in the old one's place.";

// The main input, and the sidechain.
MAX_INPUTS :: 2;

Input_Source :: enum u8 { NOTHING; CALLBACK; UNIT; }

// One input element: a callback or another unit gives it its audio, whichever the host set last, or nothing does. `source` says which. The
// host may disconnect it while the audio thread renders, so what was there stays then, as in Apple's AUInputElement: a render that's under
// way never sees a procedure without its data.
Au_Input :: struct {
    channels: u32;
    source: Input_Source;
    callback: C.AURenderCallbackStruct;
    connection: C.AudioUnitConnection;
    storage: [] float;              // channels * max_frames, while initialized, for the audio to go to
}

// How many input elements a plugin has, and each one's channels: the main input if it has one, then the sidechain.
input_elements :: (info: Plugin_Info) -> count: int, channels: [MAX_INPUTS] u32 {
    channels: [MAX_INPUTS] u32;
    if info.audio_inputs <= 0 return 0, channels;
    channels[0] = cast(u32) info.audio_inputs;
    if info.sidechain_inputs <= 0 return 1, channels;
    channels[1] = cast(u32) info.sidechain_inputs;
    return 2, channels;
}

// kAudioUnitProperty_SetRenderCallback: the host's callback for an element, in place of whatever gave it its audio. A null one leaves
// it with nothing, as in Apple's AUInputElement.
set_callback :: (input: *Au_Input, callback: *C.AURenderCallbackStruct) {
    if !callback || !callback.inputProc { input.source = .NOTHING; return; }
    input.callback = callback.*;
    input.source = .CALLBACK;
}

// kAudioUnitProperty_MakeConnection: the same with another unit's output. A null connection, or one with no unit, leaves it with nothing.
set_connection :: (input: *Au_Input, connection: *C.AudioUnitConnection) {
    if !connection || !connection.sourceAudioUnit { input.source = .NOTHING; return; }
    input.connection = connection.*;
    input.source = .UNIT;
}

// AudioUnitRender, or a test's own.
Render_Unit :: #type (unit: C.AudioUnit, flags: *C.AudioUnitRenderActionFlags, time: *C.AudioTimeStamp, bus: u32, frames: u32, io: *C.AudioBufferList) -> C.OSStatus #c_call;

// Asks for `frames` samples of input `element`, and gives a pointer for each channel: into our storage, or wherever the host put them
// instead. On an error, which is kAudioUnitErr_NoConnection for an element that nothing is connected to, `pointers` stay as they are.
pull_input :: (input: *Au_Input, element: u32, time: *C.AudioTimeStamp, frames: u32, max_frames: u32, pointers: [] *float, render: Render_Unit) -> C.OSStatus #no_context {
    // Room for an AudioBufferList of up to MAX_CHANNELS buffers.
    storage: [8 + MAX_CHANNELS * size_of(C.AudioBuffer)] u8 #align 8;
    list := cast(*C.AudioBufferList) storage.data;
    list.mNumberBuffers = input.channels;
    buffers := list.mBuffers.data;
    for 0..cast(int) input.channels - 1 buffers[it] = .{1, frames * 4, input.storage.data + it * cast(int) max_frames};
    flags: C.AudioUnitRenderActionFlags;
    status: C.OSStatus = C.kAudioUnitErr_NoConnection;
    source := input.source;
    if source == .CALLBACK   status = input.callback.inputProc(input.callback.inputProcRefCon, *flags, time, element, frames, list);
    else if source == .UNIT  status = render(input.connection.sourceAudioUnit, *flags, time, input.connection.sourceOutputNumber, frames, list);
    if status != C.noErr return status;
    for 0..cast(int) input.channels - 1 pointers[it] = cast(*float) buffers[it].mData;
    return C.noErr;
}

// kAudioUnitProperty_HostCallbacks: as much of the structure as the host gave. Its last procedure came in a later macOS, and a host
// built before that gives a shorter one. A pointer that's cut short isn't taken.
read_host_callbacks :: (data: *void, size: int) -> C.HostCallbackInfo {
    result: C.HostCallbackInfo;
    whole := min(size, size_of(C.HostCallbackInfo)) / size_of(*void) * size_of(*void);
    if data && whole > 0 memcpy(*result, data, whole);
    return result;
}

// Asks the host where its timeline is, at the first sample of the block that it's asking for: only from its render call, as Apple says.
// `known` is false if it answered nothing. An answer with an error, or that isn't a number, counts as not given.
transport_from_host :: (host: *C.HostCallbackInfo, sample_rate: float64) -> Plugin_Transport #no_context {
    result: Plugin_Transport;
    if host.beatAndTempoProc {
        beat, tempo: float64;
        if host.beatAndTempoProc(host.hostUserData, *beat, *tempo) == C.noErr {
            result.known = true;
            result.has_beats = is_number(beat);
            if result.has_beats result.beats = beat;
            result.has_tempo = is_tempo(tempo);
            if result.has_tempo result.tempo = tempo;
        }
    }
    if host.musicalTimeLocationProc {
        to_next_beat, denominator: u32;
        numerator: float32;
        bar: float64;
        if host.musicalTimeLocationProc(host.hostUserData, *to_next_beat, *numerator, *denominator, *bar) == C.noErr {
            result.known = true;
            result.has_bar = is_number(bar);
            if result.has_bar result.bar_start = bar;
            // The numerator is a float32 here, and a whole number everywhere else.
            if is_number(numerator) && numerator >= 1 && numerator <= 10000 && denominator >= 1 && denominator <= 10000 {
                result.has_time_signature = true;
                result.numerator = cast(s32) (numerator + 0.5);
                result.denominator = cast(s32) denominator;
            }
        }
    }
    // The second form also says whether it's recording. A host may have either, or both.
    playing, recording, changed, looping: C.Boolean;
    sample, loop_start, loop_end: float64;
    answered := false;
    if host.transportStateProc2 {
        answered = host.transportStateProc2(host.hostUserData, *playing, *recording, *changed, *sample, *looping, *loop_start, *loop_end) == C.noErr;
    }
    if !answered && host.transportStateProc {
        recording = 0;
        answered = host.transportStateProc(host.hostUserData, *playing, *changed, *sample, *looping, *loop_start, *loop_end) == C.noErr;
    }
    if answered {
        result.known = true;
        result.playing = playing != 0;
        result.recording = recording != 0;
        result.looping = looping != 0;
        if is_number(sample) && is_sample_rate(sample_rate) {
            result.has_seconds = true;
            result.seconds = sample / sample_rate;
        }
        // The ends mean something only while it loops.
        if looping && is_number(loop_start) && is_number(loop_end) {
            result.has_loop = true;
            result.loop_start = loop_start;
            result.loop_end = loop_end;
        }
    }
    return result;
}
