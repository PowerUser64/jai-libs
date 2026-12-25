// The Audio Unit (v2) adapter, macOS only: an AudioComponent factory, and the property, parameter, render and MIDI
// calls of an AudioUnit, turned into calls on the audio-plugin core. Authors never import this; export_plugin does
// when `.AU` is among the formats, and only on macOS.
//
// The component's codes, which build_plugin writes into the .component's Info.plist, come from Plugin_Info by
// [au_codes]. Render, ScheduleParameters, MIDIEvent and Reset run in the core's audio context; the rest in a main one.

#import "Basic";
#import "String";
#import "File";
#import "Compiler";
#import "audio-plugin";
#import "audio-unit";
#import "audio-plugin/gui";
#import,file "parts.jai";
C :: #import "audio-unit/c";

// What an Audio Unit is called to the system.
Au_Codes :: struct {
    type: string;           // "aufx", "aumf", "aumu" or "aumi"
    subtype: string;
    manufacturer: string;
    version: u32;           // major << 16 | minor << 8 | patch, from Plugin_Info.version
    name: string;           // "Vendor: Name", as AU hosts list it
}

// The factory's exported name, which Info.plist names.
AU_FACTORY_NAME :: "AudioPluginAUFactory";

// The codes for a plugin, derived from its Plugin_Info so that they never change while `id` and `vendor` don't:
// - type: "aumu" for an INSTRUMENT, "aumi" for a NOTE_EFFECT, "aumf" for an effect with note_input, else "aufx";
// - manufacturer: the vendor's first four letters or digits, the first upper-cased and the rest lower-cased, padded
//   with "x": "jai-libs" gives "Jail". Apple keeps all-lower-case codes for itself;
// - subtype: FNV-1a (32-bit) of `id`, written as four base-36 digits, 0-9 then a-z, least significant first.
// Result is temporary.
au_codes :: (info: Plugin_Info) -> Au_Codes {
    c: Au_Codes;
    if info.kind == .INSTRUMENT       c.type = "aumu";
    else if info.kind == .NOTE_EFFECT c.type = "aumi";
    else if info.note_input           c.type = "aumf";
    else                              c.type = "aufx";

    m := talloc_string(4);
    n := 0;
    for i: 0..info.vendor.count - 1 {
        ch := info.vendor[i];
        is_letter := (ch >= #char "a" && ch <= #char "z") || (ch >= #char "A" && ch <= #char "Z");
        is_digit := ch >= #char "0" && ch <= #char "9";
        if !is_letter && !is_digit continue;
        if n == 0 && ch >= #char "a" && ch <= #char "z" ch -= 32;
        if n > 0 && ch >= #char "A" && ch <= #char "Z" ch += 32;
        m[n] = ch;
        n += 1;
        if n == 4 break;
    }
    while n < 4 { m[n] = cast(u8) (ifx n == 0 then #char "X" else #char "x"); n += 1; }
    c.manufacturer = m;

    DIGITS :: "0123456789abcdefghijklmnopqrstuvwxyz";
    hash: u32 = 2166136261;
    for 0..info.id.count - 1 { hash ^= info.id[it]; hash *= 16777619; }
    s := talloc_string(4);
    h := hash;
    for 0..3 { s[it] = DIGITS[h % 36]; h /= 36; }
    c.subtype = s;

    parts := split(info.version, ".",, temp);
    for 0..2 {
        if it >= parts.count break;
        v, ok := string_to_int(parts[it]);
        if ok c.version |= (cast(u32) clamp(v, 0, 255)) << (16 - 8 * it);
    }
    c.name = tprint("%: %", info.vendor, info.name);
    return c;
}

// Where a plugin's own compile leaves files for build_plugin and the linker, or "" when it makes no library, as a type check does, or
// was given no folder. Runs at compile time.
compile_folder :: () -> string {
    o := get_build_options();
    if o.output_type != .DYNAMIC_LIBRARY return "";
    return ifx o.intermediate_path then o.intermediate_path else o.output_path;
}

// Writes the plugin's entry for Info.plist's AudioComponents array to the build's intermediate folder, where
// build_plugin finds it. Runs at compile time, from export_au.jai.
write_component_entry :: (info: Plugin_Info) {
    c := au_codes(info);
    dir := compile_folder();
    if !dir return;
    text := tprint(#string XML
		<dict>
			<key>type</key>
			<string>%1</string>
			<key>subtype</key>
			<string>%2</string>
			<key>manufacturer</key>
			<string>%3</string>
			<key>name</key>
			<string>%4</string>
			<key>description</key>
			<string>%5</string>
			<key>version</key>
			<integer>%6</integer>
			<key>factoryFunction</key>
			<string>%7</string>
			<key>sandboxSafe</key>
			<true/>
		</dict>
XML, c.type, c.subtype, c.manufacturer, xml(c.name), xml(info.description), c.version, AU_FACTORY_NAME);
    write_entire_file(tprint("%/AudioComponents.plist", dir), text);
    write_entire_file(tprint("%/AUViewClass.txt", dir), view_factory_class_name(info));
}

// The factory the system calls for each new instance.
factory :: (description: *void, get_class: () -> *Plugin_Class #c_call) -> *void #c_call {
    if !class class = get_class();
    p: *Au_Plugin;
    with_main_context(#code {
        p = New(Au_Plugin,, plugin_heap());
        p.interface = .{Open = au_open, Close = au_close, Lookup = au_lookup};
        count, channels := input_elements(class.info);
        p.input_count = count;
        for channels p.inputs[it_index].channels = it;
        p.in_channels = channels[0];
        p.out_channels = cast(u32) class.info.audio_outputs;
        p.in_place = ifx p.in_channels == p.out_channels then cast(u32) 1 else 0;
    });
    return *p.interface;
}

#scope_module

class: *Plugin_Class;

MAX_LISTENERS :: 32;
MAX_EVENTS :: 1024;
RAMP_STEP :: 16;            // a ramp becomes a parameter change every this many samples

Listener :: struct {
    property: C.AudioUnitPropertyID;
    proc: C.AudioUnitPropertyListenerProc;
    user: *void;
}

Notify :: struct {
    proc: C.AURenderCallback;
    user: *void;
}

// One Audio Unit instance. `interface` comes first: the system's `self` is a pointer to it.
Au_Plugin :: struct {
    interface: C.AudioComponentPlugInInterface;
    component: C.AudioComponentInstance;
    instance: *Plugin_Instance;
    initialized: bool;
    sample_rate: float64 = 44100;
    max_frames: u32 = 1156;
    inputs: [MAX_INPUTS] Au_Input;  // the main one, then the sidechain
    input_count: int;
    in_channels: u32;               // the main input's
    out_channels: u32;
    listeners: [MAX_LISTENERS] Listener;
    notifies: [8] Notify;
    bypass: u32;
    in_place: u32 = 1;
    should_allocate: u32 = 1;
    host_callbacks: C.HostCallbackInfo;
    preset_number: s32 = -1;
    preset_name: C.CFStringRef;
    last_error: s32;

    events: [MAX_EVENTS] Plugin_Event; // for the next render, in time order
    event_count: int;

    output_storage: [] float;        // out_channels * max_frames, for outputs the host leaves to us
}

me :: (self: *void) -> *Au_Plugin #expand { return cast(*Au_Plugin) self; }

au_open :: (self: *void, component: C.AudioComponentInstance) -> C.OSStatus #c_call {
    p := me(self);
    p.component = component;
    with_main_context(#code { p.instance = create_instance(class); });
    return C.noErr;
}

au_close :: (self: *void) -> C.OSStatus #c_call {
    p := me(self);
    with_main_context(#code {
        uninitialize(p);
        destroy_instance(p.instance);
        if p.preset_name C.CFRelease(p.preset_name);
        free(p,, plugin_heap());
    });
    return C.noErr;
}

au_lookup :: (selector: s16) -> C.AudioComponentMethod #c_call {
    if selector == {
        case C.kAudioUnitInitializeSelect;         return cast(*void) au_initialize;
        case C.kAudioUnitUninitializeSelect;       return cast(*void) au_uninitialize;
        case C.kAudioUnitGetPropertyInfoSelect;    return cast(*void) au_get_property_info;
        case C.kAudioUnitGetPropertySelect;        return cast(*void) au_get_property;
        case C.kAudioUnitSetPropertySelect;        return cast(*void) au_set_property;
        case C.kAudioUnitGetParameterSelect;       return cast(*void) au_get_parameter;
        case C.kAudioUnitSetParameterSelect;       return cast(*void) au_set_parameter;
        case C.kAudioUnitScheduleParametersSelect; return cast(*void) au_schedule_parameters;
        case C.kAudioUnitResetSelect;              return cast(*void) au_reset;
        case C.kAudioUnitRenderSelect;             return cast(*void) au_render;
        case C.kAudioUnitAddPropertyListenerSelect;    return cast(*void) au_add_listener;
        case C.kAudioUnitRemovePropertyListenerSelect; return cast(*void) au_remove_listener;
        case C.kAudioUnitRemovePropertyListenerWithUserDataSelect; return cast(*void) au_remove_listener_with_user_data;
        case C.kAudioUnitAddRenderNotifySelect;    return cast(*void) au_add_render_notify;
        case C.kAudioUnitRemoveRenderNotifySelect; return cast(*void) au_remove_render_notify;
        case C.kMusicDeviceMIDIEventSelect;
            if takes_midi() return cast(*void) au_midi_event;
        case C.kMusicDeviceSysExSelect;
            if takes_midi() return cast(*void) au_sysex;
    }
    return null;
}

takes_midi :: () -> bool #no_context {
    return class.info.note_input || class.info.kind == .INSTRUMENT || class.info.kind == .NOTE_EFFECT;
}

is_effect :: () -> bool #no_context {
    return class.info.kind == .EFFECT || class.info.kind == .ANALYZER;
}

// --- lifecycle

au_initialize :: (self: *void) -> C.OSStatus #c_call {
    p := me(self);
    if p.initialized return C.noErr;
    with_main_context(#code {
        activate(p.instance, p.sample_rate, p.max_frames);
        push_allocator(plugin_heap());
        for * p.inputs it.storage = NewArray(it.channels * p.max_frames, float);
        p.output_storage = NewArray(p.out_channels * p.max_frames, float);
    });
    p.event_count = 0;
    p.initialized = true;
    return C.noErr;
}

au_uninitialize :: (self: *void) -> C.OSStatus #c_call {
    p := me(self);
    with_main_context(#code { uninitialize(p); });
    return C.noErr;
}

uninitialize :: (p: *Au_Plugin) {
    if !p.initialized return;
    p.initialized = false;
    deactivate(p.instance);
    push_allocator(plugin_heap());
    for * p.inputs { array_free(it.storage); it.storage = .[]; }
    array_free(p.output_storage);
    p.output_storage = .[];
}

au_reset :: (self: *void, scope: C.AudioUnitScope, element: C.AudioUnitElement) -> C.OSStatus #c_call {
    p := me(self);
    p.event_count = 0;
    with_audio_context(p.instance, #code { reset(p.instance); });
    return C.noErr;
}

// --- listeners

au_add_listener :: (self: *void, property: C.AudioUnitPropertyID, proc: C.AudioUnitPropertyListenerProc, user: *void) -> C.OSStatus #c_call {
    p := me(self);
    for * p.listeners if !it.proc { it.* = .{property, proc, user}; return C.noErr; }
    return C.kAudio_ParamError;
}

au_remove_listener :: (self: *void, property: C.AudioUnitPropertyID, proc: C.AudioUnitPropertyListenerProc) -> C.OSStatus #c_call {
    p := me(self);
    for * p.listeners if it.property == property && it.proc == proc it.* = .{};
    return C.noErr;
}

au_remove_listener_with_user_data :: (self: *void, property: C.AudioUnitPropertyID, proc: C.AudioUnitPropertyListenerProc, user: *void) -> C.OSStatus #c_call {
    p := me(self);
    for * p.listeners if it.property == property && it.proc == proc && it.user == user it.* = .{};
    return C.noErr;
}

property_changed :: (p: *Au_Plugin, property: C.AudioUnitPropertyID, scope: C.AudioUnitScope, element: C.AudioUnitElement) #no_context {
    for p.listeners if it.proc && it.property == property it.proc(it.user, p.component, property, scope, element);
}

au_add_render_notify :: (self: *void, proc: C.AURenderCallback, user: *void) -> C.OSStatus #c_call {
    p := me(self);
    for * p.notifies if !it.proc { it.* = .{proc, user}; return C.noErr; }
    return C.kAudio_ParamError;
}

au_remove_render_notify :: (self: *void, proc: C.AURenderCallback, user: *void) -> C.OSStatus #c_call {
    p := me(self);
    for * p.notifies if it.proc == proc && it.user == user it.* = .{};
    return C.noErr;
}

// --- parameters

param_index :: (id: C.AudioUnitParameterID) -> int #no_context {
    return find_param(class.params, id);
}

au_get_parameter :: (self: *void, id: C.AudioUnitParameterID, scope: C.AudioUnitScope, element: C.AudioUnitElement, out: *C.AudioUnitParameterValue) -> C.OSStatus #c_call {
    p := me(self);
    if scope != C.kAudioUnitScope_Global return C.kAudioUnitErr_InvalidScope;
    index := param_index(id);
    if index < 0 return C.kAudioUnitErr_InvalidParameter;
    if !out return C.kAudio_ParamError;
    out.* = cast(float32) param_value(p.instance, index);
    return C.noErr;
}

au_set_parameter :: (self: *void, id: C.AudioUnitParameterID, scope: C.AudioUnitScope, element: C.AudioUnitElement, value: C.AudioUnitParameterValue, offset: u32) -> C.OSStatus #c_call {
    p := me(self);
    if scope != C.kAudioUnitScope_Global return C.kAudioUnitErr_InvalidScope;
    index := param_index(id);
    if index < 0 return C.kAudioUnitErr_InvalidParameter;
    with_main_context(#code { request_param(p.instance, index, value); });
    return C.noErr;
}

au_schedule_parameters :: (self: *void, events: *C.AudioUnitParameterEvent, count: u32) -> C.OSStatus #c_call {
    p := me(self);
    status: C.OSStatus = C.noErr;
    with_main_context(#code { status = schedule(p, events, count); });
    return status;
}

schedule :: (p: *Au_Plugin, events: *C.AudioUnitParameterEvent, count: u32) -> C.OSStatus {
    for 0..cast(int) count - 1 {
        e := *events[it];
        if e.scope != C.kAudioUnitScope_Global return C.kAudioUnitErr_InvalidScope;
        index := param_index(e.parameter);
        if index < 0 return C.kAudioUnitErr_InvalidParameter;
        if e.eventType == C.kParameterEvent_Immediate {
            queue(p, .{kind = .PARAM, time = cast(s32) e.eventValues.immediate.bufferOffset, param_index = cast(s32) index, value = e.eventValues.immediate.value});
        } else if e.eventType == C.kParameterEvent_Ramped {
            // Points along the ramp, every RAMP_STEP samples, then its end, within this buffer.
            r := e.eventValues.ramp;
            duration := cast(s64) r.durationInFrames;
            start := cast(s64) r.startBufferOffset;
            if duration <= 0 {
                queue(p, .{kind = .PARAM, time = cast(s32) max(start, 0), param_index = cast(s32) index, value = r.endValue});
                continue;
            }
            t := max(start, 0);
            while t <= start + duration && t < p.max_frames {
                fraction := cast(float64) (t - start) / cast(float64) duration;
                v := ramp_value(class.params[index], r.startValue, r.endValue, fraction);
                queue(p, .{kind = .PARAM, time = cast(s32) t, param_index = cast(s32) index, value = v});
                if t == start + duration break;
                t = min(t + RAMP_STEP, start + duration);
            }
        } else {
            return C.kAudio_ParamError;
        }
    }
    return C.noErr;
}

// Adds an event for the next render, keeping time order, and events at one time in the order they came.
queue :: (p: *Au_Plugin, e: Plugin_Event) #no_context {
    if p.event_count >= MAX_EVENTS return;
    i := p.event_count;
    while i > 0 && p.events[i - 1].time > e.time { p.events[i] = p.events[i - 1]; i -= 1; }
    p.events[i] = e;
    p.event_count += 1;
}

// --- MIDI

au_midi_event :: (self: *void, status: u32, data1: u32, data2: u32, offset: u32) -> C.OSStatus #c_call {
    p := me(self);
    with_main_context(#code { midi_event(p, status, data1, data2, offset); });
    return C.noErr;
}

midi_event :: (p: *Au_Plugin, status: u32, data1: u32, data2: u32, offset: u32) {
    kind := status & 0xF0;
    channel := cast(s16) (status & 0x0F);
    e: Plugin_Event;
    e.time = cast(s32) offset;
    // Notes become note events, so a plugin can handle notes the same way in every format; the rest stays MIDI.
    if kind == 0x90 && data2 > 0 {
        e.kind = .NOTE_ON;
        e.note = .{-1, 0, channel, cast(s16) data1, data2 / 127.0};
    } else if kind == 0x80 || (kind == 0x90 && data2 == 0) {
        e.kind = .NOTE_OFF;
        e.note = .{-1, 0, channel, cast(s16) data1, data2 / 127.0};
    } else {
        e.kind = .MIDI;
        e.midi = .[cast(u8) status, cast(u8) data1, cast(u8) data2];
    }
    queue(p, e);
}

au_sysex :: (self: *void, data: *u8, length: u32) -> C.OSStatus #c_call {
    return C.noErr;   // taken and ignored: the core has no sysex events
}

// --- render

au_render :: (self: *void, flags: *C.AudioUnitRenderActionFlags, time: *C.AudioTimeStamp, bus: u32, frames: u32, io: *C.AudioBufferList) -> C.OSStatus #c_call {
    p := me(self);
    if !p.initialized return C.kAudioUnitErr_Uninitialized;
    if bus != 0 return C.kAudioUnitErr_InvalidElement;
    if frames > p.max_frames return C.kAudioUnitErr_TooManyFramesToProcess;
    if !io || io.mNumberBuffers != p.out_channels return C.kAudio_ParamError;

    pre: C.AudioUnitRenderActionFlags = C.kAudioUnitRenderAction_PreRender;
    for p.notifies if it.proc { pre = C.kAudioUnitRenderAction_PreRender; it.proc(it.user, *pre, time, bus, frames, io); }

    inputs: [MAX_CHANNELS] *float;
    outputs: [MAX_CHANNELS] *float;
    if p.in_channels > 0 {
        status := pull_input(*p.inputs[0], 0, time, frames, p.max_frames, inputs, C.AudioUnitRender);
        if status != C.noErr return status;
    }
    // A sidechain that gives nothing, or fails, is one that isn't connected: the main signal goes on without it.
    sidechain: [MAX_CHANNELS] *float;
    sidechain_count := 0;
    if p.input_count > 1 && pull_input(*p.inputs[1], 1, time, frames, p.max_frames, sidechain, C.AudioUnitRender) == C.noErr {
        sidechain_count = cast(int) p.inputs[1].channels;
    }
    out_buffers := io.mBuffers.data;
    for 0..cast(int) p.out_channels - 1 {
        // Given no buffer, render in place into the input's when processing in place, as reported, else into ours.
        if !out_buffers[it].mData {
            if p.in_place && it < cast(int) p.in_channels && inputs[it] out_buffers[it].mData = inputs[it];
            else out_buffers[it].mData = p.output_storage.data + it * cast(int) p.max_frames;
        }
        out_buffers[it].mDataByteSize = frames * 4;
        outputs[it] = cast(*float) out_buffers[it].mData;
    }

    if p.bypass && is_effect() {
        for c: 0..cast(int) p.out_channels - 1 {
            for i: 0..cast(int) frames - 1 outputs[c][i] = ifx c < cast(int) p.in_channels && inputs[c] then inputs[c][i] else 0;
        }
        p.event_count = 0;
    } else {
        instance := p.instance;
        transport := transport_from_host(*p.host_callbacks, p.sample_rate);
        with_audio_context(instance, #code {
            steady := ifx time && (time.mFlags & C.kAudioTimeStampSampleTimeValid) then cast(s64) time.mSampleTime else -1;
            runner := begin_block(instance, frames, array_view(inputs, 0, p.in_channels), array_view(outputs, 0, p.out_channels), null, steady, array_view(sidechain, 0, sidechain_count), transport);
            for 0..p.event_count - 1 {
                e := *p.events[it];
                advance(*runner, e.time);
                deliver(*runner, e);
            }
            finish_block(*runner);
        });
        p.event_count = 0;
    }

    for p.notifies if it.proc { post: C.AudioUnitRenderActionFlags = C.kAudioUnitRenderAction_PostRender; it.proc(it.user, *post, time, bus, frames, io); }
    return C.noErr;
}

// --- properties

// What GetPropertyInfo reports, and whether the property exists at this scope and element.
Info :: struct { size: u32; writable: bool; status: C.OSStatus; }

property_info :: (p: *Au_Plugin, id: C.AudioUnitPropertyID, scope: C.AudioUnitScope, element: C.AudioUnitElement) -> Info #no_context {
    G :: C.kAudioUnitScope_Global;
    I :: C.kAudioUnitScope_Input;
    O :: C.kAudioUnitScope_Output;
    bad_scope := Info.{status = C.kAudioUnitErr_InvalidScope};
    if id == {
        case C.kAudioUnitProperty_ClassInfo;
            if scope != G return bad_scope;
            return .{size_of(C.CFPropertyListRef), true, 0};
        case C.kAudioUnitProperty_MakeConnection;
            if scope != I || p.in_channels == 0 return bad_scope;
            if element >= p.input_count return .{status = C.kAudioUnitErr_InvalidElement};
            return .{size_of(C.AudioUnitConnection), true, 0};
        case C.kAudioUnitProperty_SampleRate;
            if !has_element(p, scope, element) return bad_element(scope);
            return .{size_of(float64), true, 0};
        case C.kAudioUnitProperty_ParameterList;
            count := ifx scope == G then class.params.count else 0;
            return .{cast(u32) (count * size_of(C.AudioUnitParameterID)), false, 0};
        case C.kAudioUnitProperty_ParameterInfo;
            if scope != G return bad_scope;
            if param_index(element) < 0 return .{status = C.kAudioUnitErr_InvalidParameter};
            return .{size_of(C.AudioUnitParameterInfo), false, 0};
        case C.kAudioUnitProperty_StreamFormat;
            if !has_element(p, scope, element) return bad_element(scope);
            return .{size_of(C.AudioStreamBasicDescription), true, 0};
        case C.kAudioUnitProperty_ElementCount;
            return .{size_of(u32), false, 0};
        case C.kAudioUnitProperty_ElementName;
            if scope != I && scope != O return bad_scope;
            if !has_element(p, scope, element) return bad_element(scope);
            return .{size_of(C.CFStringRef), false, 0};
        case C.kAudioUnitProperty_Latency; #through;
        case C.kAudioUnitProperty_TailTime;
            if scope != G return bad_scope;
            return .{size_of(float64), false, 0};
        case C.kAudioUnitProperty_SupportedNumChannels;
            if scope != G return bad_scope;
            return .{size_of(C.AUChannelInfo), false, 0};
        case C.kAudioUnitProperty_MaximumFramesPerSlice;
            if scope != G return bad_scope;
            return .{size_of(u32), true, 0};
        case C.kAudioUnitProperty_ParameterValueStrings;
            if scope != G return bad_scope;
            index := param_index(element);
            if index < 0 || !(class.params[index].flags & .ENUM) return .{status = C.kAudioUnitErr_InvalidProperty};
            return .{size_of(C.CFArrayRef), false, 0};
        case C.kAudioUnitProperty_BypassEffect;
            if scope != G return bad_scope;
            if !is_effect() return .{status = C.kAudioUnitErr_InvalidProperty};
            return .{size_of(u32), true, 0};
        case C.kAudioUnitProperty_LastRenderError;
            if scope != G return bad_scope;
            return .{size_of(C.OSStatus), false, 0};
        case C.kAudioUnitProperty_SetRenderCallback;
            if scope != I || p.in_channels == 0 return bad_scope;
            if element >= p.input_count return .{status = C.kAudioUnitErr_InvalidElement};
            return .{size_of(C.AURenderCallbackStruct), true, 0};
        case C.kAudioUnitProperty_HostCallbacks;
            if scope != G return bad_scope;
            return .{size_of(C.HostCallbackInfo), true, 0};
        case C.kAudioUnitProperty_InPlaceProcessing;
            if scope != G return bad_scope;
            return .{size_of(u32), true, 0};
        case C.kAudioUnitProperty_ShouldAllocateBuffer;
            if !has_element(p, scope, element) return bad_element(scope);
            return .{size_of(u32), true, 0};
        case C.kAudioUnitProperty_ParameterStringFromValue;
            if scope != G return bad_scope;
            return .{size_of(C.AudioUnitParameterStringFromValue), false, 0};
        case C.kAudioUnitProperty_ParameterValueFromString;
            if scope != G return bad_scope;
            return .{size_of(C.AudioUnitParameterValueFromString), false, 0};
        case C.kAudioUnitProperty_PresentPreset;
            if scope != G return bad_scope;
            return .{size_of(C.AUPreset), true, 0};
        case C.kAudioUnitProperty_FactoryPresets;
            if !class.presets.count return .{status = C.kAudioUnitErr_InvalidProperty};
            if scope != G return bad_scope;
            return .{size_of(C.CFArrayRef), false, 0};
        case C.kMusicDeviceProperty_InstrumentCount;
            if scope != G || class.info.kind != .INSTRUMENT return .{status = C.kAudioUnitErr_InvalidProperty};
            return .{size_of(u32), false, 0};
        case C.kAudioUnitProperty_CocoaUI;
            if scope != G return bad_scope;
            return .{size_of(C.AudioUnitCocoaViewInfo), false, 0};
        case PRIVATE_PROPERTY_PLUGIN;
            if scope != G return bad_scope;
            return .{size_of(*void), false, 0};
    }
    return .{status = C.kAudioUnitErr_InvalidProperty};
}

has_element :: (p: *Au_Plugin, scope: C.AudioUnitScope, element: C.AudioUnitElement) -> bool #no_context {
    if scope == C.kAudioUnitScope_Global return element == 0;
    if scope == C.kAudioUnitScope_Input return element < p.input_count;
    if scope == C.kAudioUnitScope_Output return element == 0;
    return false;
}

bad_element :: (scope: C.AudioUnitScope) -> Info #no_context {
    if scope > C.kAudioUnitScope_Output return .{status = C.kAudioUnitErr_InvalidScope};
    return .{status = C.kAudioUnitErr_InvalidElement};
}

au_get_property_info :: (self: *void, id: C.AudioUnitPropertyID, scope: C.AudioUnitScope, element: C.AudioUnitElement, size: *u32, writable: *C.Boolean) -> C.OSStatus #c_call {
    info := property_info(me(self), id, scope, element);
    if info.status != C.noErr return info.status;
    if size size.* = info.size;
    if writable writable.* = xx info.writable;
    return C.noErr;
}

stream_format :: (p: *Au_Plugin, channels: u32) -> C.AudioStreamBasicDescription #no_context {
    return .{
        mSampleRate = p.sample_rate,
        mFormatID = C.kAudioFormatLinearPCM,
        mFormatFlags = C.kAudioFormatFlagsNativeFloatPacked | C.kAudioFormatFlagIsNonInterleaved,
        mBytesPerPacket = 4, mFramesPerPacket = 1, mBytesPerFrame = 4,
        mChannelsPerFrame = channels, mBitsPerChannel = 32,
    };
}

au_get_property :: (self: *void, id: C.AudioUnitPropertyID, scope: C.AudioUnitScope, element: C.AudioUnitElement, data: *void, size: *u32) -> C.OSStatus #c_call {
    p := me(self);
    info := property_info(p, id, scope, element);
    if info.status != C.noErr return info.status;
    if !data || !size return C.kAudio_ParamError;
    if size.* < info.size && id != C.kAudioUnitProperty_ParameterList return C.kAudio_ParamError;
    status: C.OSStatus;
    with_main_context(#code { status = get_property(p, id, scope, element, data, size, info); });
    return status;
}

get_property :: (p: *Au_Plugin, id: C.AudioUnitPropertyID, scope: C.AudioUnitScope, element: C.AudioUnitElement, data: *void, size: *u32, info: Info) -> C.OSStatus {
        if id == {
            case C.kAudioUnitProperty_ClassInfo;
                (cast(*C.CFPropertyListRef) data).* = class_info(p);
            case C.kAudioUnitProperty_MakeConnection;
                connection: C.AudioUnitConnection;
                if p.inputs[element].source == .UNIT connection = p.inputs[element].connection;
                (cast(*C.AudioUnitConnection) data).* = connection;
            case C.kAudioUnitProperty_SampleRate;
                (cast(*float64) data).* = p.sample_rate;
            case C.kAudioUnitProperty_ParameterList;
                if scope == C.kAudioUnitScope_Global {
                    if size.* < info.size return C.kAudio_ParamError;
                    ids := cast(*C.AudioUnitParameterID) data;
                    for class.params ids[it_index] = it.id;
                }
            case C.kAudioUnitProperty_ParameterInfo;
                parameter_info(class.params[param_index(element)], cast(*C.AudioUnitParameterInfo) data);
            case C.kAudioUnitProperty_StreamFormat;
                channels := ifx scope == C.kAudioUnitScope_Input then p.inputs[element].channels else p.out_channels;
                (cast(*C.AudioStreamBasicDescription) data).* = stream_format(p, channels);
            case C.kAudioUnitProperty_ElementCount;
                count: u32 = 1;
                if scope == C.kAudioUnitScope_Input count = cast(u32) p.input_count;
                if scope > C.kAudioUnitScope_Output count = 0;
                (cast(*u32) data).* = count;
            case C.kAudioUnitProperty_ElementName;    // the host releases it
                name := "Output";
                if scope == C.kAudioUnitScope_Input name = ifx element == 1 then "Sidechain" else "Input";
                (cast(*C.CFStringRef) data).* = cf_string(name);
            case C.kAudioUnitProperty_Latency;
                // In seconds: the value from activation once initialized, else at the rate set now.
                (cast(*float64) data).* = (cast(float64) plugin_latency(p.instance, p.sample_rate)) / p.sample_rate;
            case C.kAudioUnitProperty_TailTime;   // seconds; AU has no "for ever", so that's a day
                (cast(*float64) data).* = ifx class.info.tail_seconds < 0 then 86400.0 else class.info.tail_seconds;
            case C.kAudioUnitProperty_SupportedNumChannels;
                (cast(*C.AUChannelInfo) data).* = .{cast(s16) p.in_channels, cast(s16) p.out_channels};
            case C.kAudioUnitProperty_MaximumFramesPerSlice;
                (cast(*u32) data).* = p.max_frames;
            case C.kAudioUnitProperty_ParameterValueStrings;
                param := class.params[param_index(element)];
                strings := NewArray(param.enum_names.count, *void,, temp);
                for param.enum_names strings[it_index] = cf_string(it);
                array := C.CFArrayCreate(null, strings.data, strings.count, *C.kCFTypeArrayCallBacks);
                for strings C.CFRelease(it);
                (cast(*C.CFArrayRef) data).* = array;
            case C.kAudioUnitProperty_BypassEffect;
                (cast(*u32) data).* = p.bypass;
            case C.kAudioUnitProperty_LastRenderError;
                (cast(*C.OSStatus) data).* = p.last_error;
                p.last_error = 0;
            case C.kAudioUnitProperty_SetRenderCallback;
                callback: C.AURenderCallbackStruct;
                if p.inputs[element].source == .CALLBACK callback = p.inputs[element].callback;
                (cast(*C.AURenderCallbackStruct) data).* = callback;
            case C.kAudioUnitProperty_HostCallbacks;
                (cast(*C.HostCallbackInfo) data).* = p.host_callbacks;
            case C.kAudioUnitProperty_InPlaceProcessing;
                (cast(*u32) data).* = p.in_place;
            case C.kAudioUnitProperty_ShouldAllocateBuffer;
                (cast(*u32) data).* = p.should_allocate;
            case C.kAudioUnitProperty_ParameterStringFromValue;
                s := cast(*C.AudioUnitParameterStringFromValue) data;
                index := param_index(s.inParamID);
                if index < 0 return C.kAudioUnitErr_InvalidParameter;
                value := ifx s.inValue then cast(float64) s.inValue.* else param_value(p.instance, index);
                s.outString = cf_string(param_to_text(class.params[index], value));
            case C.kAudioUnitProperty_ParameterValueFromString;
                s := cast(*C.AudioUnitParameterValueFromString) data;
                index := param_index(s.inParamID);
                if index < 0 return C.kAudioUnitErr_InvalidParameter;
                value, ok := text_to_param(class.params[index], from_cf_string(s.inString));
                if !ok return C.kAudioUnitErr_InvalidPropertyValue;
                s.outValue = cast(float32) value;
            case C.kAudioUnitProperty_PresentPreset;
                preset := cast(*C.AUPreset) data;
                preset.presetNumber = p.preset_number;
                if p.preset_name { C.CFRetain(p.preset_name); preset.presetName = p.preset_name; }
                else preset.presetName = cf_string("Untitled");
            case C.kAudioUnitProperty_FactoryPresets;
                (cast(*C.CFArrayRef) data).* = factory_presets_array();
            case C.kMusicDeviceProperty_InstrumentCount;
                (cast(*u32) data).* = 0;
            case C.kAudioUnitProperty_CocoaUI;
                if !cocoa_view_info(cast(*C.AudioUnitCocoaViewInfo) data) return C.kAudioUnitErr_InvalidProperty;
            case PRIVATE_PROPERTY_PLUGIN;
                (cast(**void) data).* = p;
        }
        size.* = info.size;
        return C.noErr;
}

au_set_property :: (self: *void, id: C.AudioUnitPropertyID, scope: C.AudioUnitScope, element: C.AudioUnitElement, data: *void, size: u32) -> C.OSStatus #c_call {
    p := me(self);
    info := property_info(p, id, scope, element);
    if info.status != C.noErr return info.status;
    if !info.writable return C.kAudioUnitErr_PropertyNotWritable;
    // A null SetRenderCallback, MakeConnection or HostCallbacks clears it.
    if !data && id != C.kAudioUnitProperty_SetRenderCallback && id != C.kAudioUnitProperty_MakeConnection && id != C.kAudioUnitProperty_HostCallbacks return C.kAudio_ParamError;
    // A host built before macOS had all of HostCallbackInfo gives a shorter one.
    if data && size < info.size && id != C.kAudioUnitProperty_HostCallbacks return C.kAudio_ParamError;
    status: C.OSStatus;
    rate := p.sample_rate;
    with_main_context(#code { status = set_property(p, id, scope, element, data, size); });
    // A connection says itself which input it's for, and may bring another sample rate.
    at := element;
    if data && id == C.kAudioUnitProperty_MakeConnection at = (cast(*C.AudioUnitConnection) data).destInputNumber;
    new_rate := id == C.kAudioUnitProperty_MakeConnection && rate != p.sample_rate; // no NaN: is_sample_rate refuses it
    if status == C.noErr property_changed(p, id, scope, at);
    if status == C.noErr && new_rate property_changed(p, C.kAudioUnitProperty_StreamFormat, scope, at);
    // A plugin's latency in seconds can follow its sample rate.
    if status == C.noErr && class.latency && (id == C.kAudioUnitProperty_SampleRate || id == C.kAudioUnitProperty_StreamFormat || new_rate) {
        property_changed(p, C.kAudioUnitProperty_Latency, C.kAudioUnitScope_Global, 0);
    }
    return status;
}

set_property :: (p: *Au_Plugin, id: C.AudioUnitPropertyID, scope: C.AudioUnitScope, element: C.AudioUnitElement, data: *void, size: u32) -> C.OSStatus {
        if id == {
            case C.kAudioUnitProperty_ClassInfo;
                return set_class_info(p, (cast(*C.CFPropertyListRef) data).*);
            case C.kAudioUnitProperty_MakeConnection;
                // The connection itself says which input it's for, which Apple's own base class goes by too.
                c := cast(*C.AudioUnitConnection) data;
                at := ifx c then c.destInputNumber else element;
                if at >= p.input_count return C.kAudioUnitErr_InvalidElement;
                if c && c.sourceAudioUnit {
                    // The input takes the source's format, as in Apple's base class, or refuses the connection: one with other channels would
                    // only fail at each render.
                    format: C.AudioStreamBasicDescription;
                    bytes: u32 = size_of(C.AudioStreamBasicDescription);
                    status := C.AudioUnitGetProperty(c.sourceAudioUnit, C.kAudioUnitProperty_StreamFormat, C.kAudioUnitScope_Output, c.sourceOutputNumber, *format, *bytes);
                    if status == C.noErr status = set_property(p, C.kAudioUnitProperty_StreamFormat, C.kAudioUnitScope_Input, at, *format, bytes);
                    if status != C.noErr return status;
                }
                set_connection(*p.inputs[at], c);
            case C.kAudioUnitProperty_SampleRate;
                rate := (cast(*float64) data).*;
                if !is_sample_rate(rate) return C.kAudioUnitErr_InvalidPropertyValue;
                if p.initialized && rate != p.sample_rate return C.kAudioUnitErr_Initialized; // no NaN: is_sample_rate refuses it
                p.sample_rate = rate;
            case C.kAudioUnitProperty_StreamFormat;
                f := cast(*C.AudioStreamBasicDescription) data;
                channels := ifx scope == C.kAudioUnitScope_Input then p.inputs[element].channels else p.out_channels;
                wanted := C.kAudioFormatFlagIsFloat | C.kAudioFormatFlagIsNonInterleaved;
                if f.mFormatID != C.kAudioFormatLinearPCM || (f.mFormatFlags & wanted) != wanted || f.mBitsPerChannel != 32 || f.mChannelsPerFrame != channels || !is_sample_rate(f.mSampleRate) {
                    return C.kAudioUnitErr_FormatNotSupported;
                }
                if p.initialized && f.mSampleRate != p.sample_rate return C.kAudioUnitErr_Initialized; // no NaN: is_sample_rate refuses it
                p.sample_rate = f.mSampleRate;
            case C.kAudioUnitProperty_MaximumFramesPerSlice;
                frames := (cast(*u32) data).*;
                if frames == 0 return C.kAudioUnitErr_InvalidPropertyValue;
                if p.initialized && frames != p.max_frames return C.kAudioUnitErr_Initialized;
                p.max_frames = frames;
            case C.kAudioUnitProperty_BypassEffect;
                p.bypass = ifx (cast(*u32) data).* then cast(u32) 1 else 0;
            case C.kAudioUnitProperty_SetRenderCallback;
                set_callback(*p.inputs[element], cast(*C.AURenderCallbackStruct) data);
            case C.kAudioUnitProperty_HostCallbacks;
                p.host_callbacks = read_host_callbacks(data, size);
            case C.kAudioUnitProperty_InPlaceProcessing;
                p.in_place = (cast(*u32) data).*;
            case C.kAudioUnitProperty_ShouldAllocateBuffer;
                p.should_allocate = (cast(*u32) data).*;
            case C.kAudioUnitProperty_PresentPreset;
                preset := cast(*C.AUPreset) data;
                // A factory preset, which this plugin must have; a negative number is the host naming a user's preset.
                if class.presets.count && preset.presetNumber >= 0 return set_factory_preset(p, preset.presetNumber);
                remember_preset(p, preset.presetNumber, preset.presetName);
        }
        return C.noErr;
}

// --- parameter info

parameter_info :: (param: Param_Info, out: *C.AudioUnitParameterInfo) {
    out.* = .{};
    count := min(param.name.count, out.name.count - 1);
    memcpy(out.name.data, param.name.data, count);
    out.cfNameString = cached_cf_string(param.name);
    out.flags = C.kAudioUnitParameterFlag_IsReadable | C.kAudioUnitParameterFlag_HasCFNameString;
    if param.flags & .READ_ONLY out.flags |= C.kAudioUnitParameterFlag_MeterReadOnly;
    else out.flags |= C.kAudioUnitParameterFlag_IsWritable;
    if param.flags & .HIDDEN out.flags |= C.kAudioUnitParameterFlag_ExpertMode;
    if param.flags & .ENUM out.flags |= C.kAudioUnitParameterFlag_ValuesHaveStrings;
    if !(param.flags & .STEPPED) out.flags |= C.kAudioUnitParameterFlag_CanRamp;
    // Apple's display curves are only hints for generic views; log is the one that matches a scale exactly.
    if param.scale == .LOG out.flags |= C.kAudioUnitParameterFlag_DisplayLogarithmic;
    // AU has no "not automatable"; hosts (JUCE's among them) read NonRealTime as that.
    if !(param.flags & .AUTOMATABLE) out.flags |= C.kAudioUnitParameterFlag_NonRealTime;
    out.unit = C.kAudioUnitParameterUnit_Generic;
    if param.kind == .BOOL out.unit = C.kAudioUnitParameterUnit_Boolean;
    else if param.kind == .ENUM out.unit = C.kAudioUnitParameterUnit_Indexed;
    else if param.unit == "dB" out.unit = C.kAudioUnitParameterUnit_Decibels;
    else if param.unit == "Hz" out.unit = C.kAudioUnitParameterUnit_Hertz;
    else if param.unit == "%" out.unit = C.kAudioUnitParameterUnit_Percent;
    else if param.unit == "s" out.unit = C.kAudioUnitParameterUnit_Seconds;
    else if param.unit == "ms" out.unit = C.kAudioUnitParameterUnit_Milliseconds;
    else if param.unit {
        out.unit = C.kAudioUnitParameterUnit_CustomUnit;
        out.unitName = cached_cf_string(param.unit);
    } else if param.kind == .INT out.unit = C.kAudioUnitParameterUnit_Indexed;
    out.minValue = cast(float32) param.min;
    out.maxValue = cast(float32) param.max;
    out.defaultValue = cast(float32) param.default_value;
}

// CFStrings for names and units, made once and kept until the library is unloaded, since hosts don't release them.
cached_strings: [..] struct { text: string; cf: C.CFStringRef; };

cached_cf_string :: (text: string) -> C.CFStringRef {
    for cached_strings if it.text == text return it.cf;
    push_allocator(plugin_heap());
    s := cf_string(text);
    array_add(*cached_strings, .{copy_string(text), s});
    return s;
}

// --- state

class_info :: (p: *Au_Plugin) -> C.CFPropertyListRef {
    codes := au_codes(class.info);
    d := C.CFDictionaryCreateMutable(null, 0, *C.kCFTypeDictionaryKeyCallBacks, *C.kCFTypeDictionaryValueCallBacks);
    put_number(d, "version", cast(s32) codes.version);
    put_number(d, "type", cast(s32) four_char_code(codes.type));
    put_number(d, "subtype", cast(s32) four_char_code(codes.subtype));
    put_number(d, "manufacturer", cast(s32) four_char_code(codes.manufacturer));
    // "name" is the present preset's name, which hosts expect a saved state to keep.
    key := cf_string("name");
    name := ifx p.preset_name then C.CFRetain(p.preset_name) else cf_string("Untitled");
    C.CFDictionarySetValue(d, key, name);
    C.CFRelease(key);
    C.CFRelease(name);
    bytes: [..] u8;
    bytes.allocator = temp;
    save_state(p.instance, *bytes);
    data := C.CFDataCreate(null, bytes.data, bytes.count);
    key = cf_string("data");
    C.CFDictionarySetValue(d, key, data);
    C.CFRelease(key);
    C.CFRelease(data);
    return d;
}

put_number :: (d: C.CFMutableDictionaryRef, name: string, value: s32) {
    key := cf_string(name);
    v := value;
    number := C.CFNumberCreate(null, C.kCFNumberSInt32Type, *v);
    C.CFDictionarySetValue(d, key, number);
    C.CFRelease(key);
    C.CFRelease(number);
}

get_number :: (d: C.CFDictionaryRef, name: string) -> s32, bool {
    key := cf_string(name);
    defer C.CFRelease(key);
    n := C.CFDictionaryGetValue(d, key);
    if !n || C.CFGetTypeID(n) != C.CFNumberGetTypeID() return 0, false;
    v: s32;
    C.CFNumberGetValue(n, C.kCFNumberSInt32Type, *v);
    return v, true;
}

set_class_info :: (p: *Au_Plugin, list: C.CFPropertyListRef) -> C.OSStatus {
    if !list || C.CFGetTypeID(list) != C.CFDictionaryGetTypeID() return C.kAudioUnitErr_InvalidPropertyValue;
    codes := au_codes(class.info);
    for name, i: string.["type", "subtype", "manufacturer"] {
        code := ifx i == 0 then codes.type else ifx i == 1 then codes.subtype else codes.manufacturer;
        v, ok := get_number(list, name);
        if ok && cast(u32) v != four_char_code(code) return C.kAudioUnitErr_InvalidPropertyValue;
    }
    key := cf_string("data");
    data := C.CFDictionaryGetValue(list, key);
    C.CFRelease(key);
    if !data || C.CFGetTypeID(data) != C.CFDataGetTypeID() return C.kAudioUnitErr_InvalidPropertyValue;
    bytes: [] u8;
    bytes.data = C.CFDataGetBytePtr(data);
    bytes.count = C.CFDataGetLength(data);
    if load_state(p.instance, bytes) != "" return C.kAudioUnitErr_InvalidPropertyValue;
    name_key := cf_string("name");
    name := C.CFDictionaryGetValue(list, name_key);
    C.CFRelease(name_key);
    if name && C.CFGetTypeID(name) == C.CFStringGetTypeID() {
        if p.preset_name C.CFRelease(p.preset_name);
        p.preset_name = C.CFRetain(name);
        p.preset_number = -1;
    }
    return C.noErr;
}

xml :: (s: string) -> string {
    r := replace(s, "&", "&amp;");
    r = replace(r, "<", "&lt;");
    return replace(r, ">", "&gt;");
}

// --- factory presets

// The presets as AUPreset structures, with names that last until the library is unloaded, as the array's users don't own them.
factory_presets: [] C.AUPreset;

make_factory_presets :: () {
    if factory_presets.count return;
    push_allocator(plugin_heap());
    list := NewArray(class.presets.count, C.AUPreset);
    for class.presets list[it_index] = .{presetNumber = cast(s32) it_index, presetName = cached_cf_string(it.name)};
    factory_presets = list;
}

// kAudioUnitProperty_FactoryPresets: a new array of pointers to AUPresets, which the host releases, as Apple's header says.
factory_presets_array :: () -> C.CFArrayRef {
    make_factory_presets();
    pointers := NewArray(factory_presets.count, *void,, temp);
    for * factory_presets pointers[it_index] = it;
    return C.CFArrayCreate(null, pointers.data, pointers.count, null);
}

// kAudioUnitProperty_PresentPreset is now this, kept for a host to ask, with a retain of our own.
remember_preset :: (p: *Au_Plugin, number: s32, name: C.CFStringRef) {
    if name C.CFRetain(name);
    if p.preset_name C.CFRelease(p.preset_name);
    p.preset_number = number;
    p.preset_name = name;
}

// The host set a factory preset: load it, and tell its listeners each parameter's new value.
set_factory_preset :: (p: *Au_Plugin, number: s32) -> C.OSStatus {
    if !load_preset(p.instance, number) return C.kAudioUnitErr_InvalidPropertyValue;
    make_factory_presets();
    remember_preset(p, number, factory_presets[number].presetName);
    for class.params if preset_sets(it) notify_value_changed(p, it_index);
    return C.noErr;
}

#load "view.jai";
