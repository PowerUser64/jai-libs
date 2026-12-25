// The VST3 adapter: turns VST3's factory, component, audio processor and edit controller calls into calls on the
// audio-plugin core. Authors never import this; [export_plugin] does, and exports GetPluginFactory and the module
// entry procedures of each platform (see export_vst3.jai).
//
// One object is the component, the audio processor and the edit controller: a "single component" plugin, as the
// SDK's SingleComponentEffect and iPlug2's VST3 builds are. `getControllerClassId` says there's no separate
// controller, so hosts query the component for IEditController. Both halves then read and write the same core
// instance, whose parameter values already cross between threads atomically.
//
// Threads, as VST3 says: the factory, IComponent, IEditController and setupProcessing are on the main thread;
// process is on the audio thread, in the core's audio context. setProcessing may come from either, and only sets a
// flag. Reference counts are atomic.

#import "Basic";
#import "Atomics";
#import "String";
#import "audio-plugin";
#import "audio-plugin/gui";
#import "Math";
#import "vst3";

// ---- Entry points, called from export_vst3.jai --------------------------------------------------------------------

// GetPluginFactory: the one factory, made on the first call. `get_class` gives the plugin's class.
get_plugin_factory :: (get_class: () -> *Plugin_Class #c_call) -> *Vst3.IPluginFactory3 #c_call {
    if !class {
        c := get_class();
        ok := false;
        with_main_context(#code {
            ok = make_class_data(c);
            if ok setup_vtables();
        });
        if !ok return null;
        class = c;
        factory.lpVtbl = *factory_vtable;
    }
    add_s32(*factory_refs, 1);
    return *factory.iface;
}

// ModuleEntry, bundleEntry and InitDll: once per load, before GetPluginFactory. Nothing needs doing here.
module_entry :: () -> bool #c_call {
    add_s32(*module_entries, 1);
    return true;
}

// ModuleExit, bundleExit and ExitDll.
module_exit :: () -> bool #c_call {
    if load_s32(*module_entries) <= 0 return false;
    add_s32(*module_entries, -1);
    return true;
}

// ---- Shared with the build: class id, categories, moduleinfo.json -------------------------------------------------

// The plugin's 16-byte class id: `info.vst3_class_id` (32 hex digits) when given, else made from `info.id`, as four
// FNV-1a hashes of "vst3-<n>:<id>" for n 0 to 3. Changing either changes the plugin hosts see. `ok` is false when
// vst3_class_id is set but isn't 32 hex digits.
vst3_class_id :: (info: Plugin_Info) -> Tuid, ok: bool {
    if info.vst3_class_id { result, ok := tuid_from_text(info.vst3_class_id); return result, ok; }
    words: [4] u32;
    for * words it.* = fnv1a(tprint("vst3-%:%", it_index, info.id));
    return make_tuid(words[0], words[1], words[2], words[3]), true;
}

// The class's VST3 subcategories, "|"-separated: "Fx" or "Instrument" from `info.kind`, then what `info.features`
// translate to (CLAP's feature words, as audio-plugin uses them). At most 127 bytes. Temporary storage.
vst3_subcategories :: (info: Plugin_Info) -> string {
    parts: [..] string;
    parts.allocator = temp;
    if info.kind == {
        case .INSTRUMENT;  array_add(*parts, "Instrument");
        case .ANALYZER;    array_add(*parts, "Fx", "Analyzer");
        case;              array_add(*parts, "Fx");
    }
    for feature: info.features {
        word := "";
        for FEATURE_WORDS if it[0] == feature word = it[1];
        if !word continue;
        duplicate := false;
        for parts if it == word duplicate = true;
        if !duplicate array_add(*parts, word);
    }
    result := join(..parts, "|",, temp);
    if result.count > 127 result.count = 127;
    return result;
}

// CLAP's feature words, and the VST3 subcategory each becomes.
FEATURE_WORDS :: [2] string.[
    .["synthesizer", "Synth"], .["sampler", "Sampler"], .["drum", "Drum"], .["drum-machine", "Drum"],
    .["filter", "Filter"], .["phaser", "Modulation"], .["equalizer", "EQ"], .["deesser", "Dynamics"],
    .["phase-vocoder", "Pitch Shift"], .["granular", "Generator"], .["frequency-shifter", "Pitch Shift"],
    .["pitch-shifter", "Pitch Shift"], .["distortion", "Distortion"], .["transient-shaper", "Dynamics"],
    .["compressor", "Dynamics"], .["expander", "Dynamics"], .["gate", "Dynamics"], .["limiter", "Dynamics"],
    .["flanger", "Modulation"], .["chorus", "Modulation"], .["delay", "Delay"], .["reverb", "Reverb"],
    .["tremolo", "Modulation"], .["glitch", "Modulation"], .["utility", "Tools"], .["pitch-correction", "Pitch Shift"],
    .["restoration", "Restoration"], .["multi-effects", "Tools"], .["mixing", "Tools"], .["mastering", "Mastering"],
    .["mono", "Mono"], .["stereo", "Stereo"], .["surround", "Surround"], .["ambisonic", "Ambisonics"],
    .["analyzer", "Analyzer"],
];

// moduleinfo.json for a library named `module_name` holding the plugin `info`, in the layout of the SDK's
// moduleinfotool (JSON, as hosts parse it). Temporary storage.
vst3_moduleinfo :: (info: Plugin_Info, module_name: string) -> string {
    id, ok := vst3_class_id(info);
    assert(ok, "audio-plugin.vst3: % has vst3_class_id \"%\"; it needs 32 hex digits", info.name, info.vst3_class_id);
    subcategories: [..] string;
    subcategories.allocator = temp;
    for split(vst3_subcategories(info), "|",, temp) array_add(*subcategories, tprint("\"%\"", json_escape(it)));
    return tprint(#string JSON
{
  "Name": "%1",
  "Version": "%2",
  "Factory Info": {
    "Vendor": "%3",
    "URL": "%4",
    "E-Mail": "%5",
    "Flags": {
      "Unicode": true,
      "Classes Discardable": false,
      "Component Non Discardable": false
    }
  },
  "Compatibility": [],
  "Classes": [
    {
      "CID": "%6",
      "Category": "%7",
      "Name": "%8",
      "Vendor": "%3",
      "Version": "%2",
      "SDKVersion": "%9",
      "Sub Categories": [%10],
      "Class Flags": 0,
      "Cardinality": 2147483647,
      "Snapshots": []
    }
  ]
}
JSON, json_escape(module_name), json_escape(info.version), json_escape(info.vendor), json_escape(info.url),
        json_escape(support_email(info)), tuid_to_text(id), VST3_AUDIO_EFFECT_CLASS, json_escape(info.name),
        Vst3.SDKVersionString, join(..subcategories, ", ",, temp));
}

// ---- What follows is the adapter's own ----------------------------------------------------------------------------

#scope_module

class: *Plugin_Class;
class_id: Tuid;
factory_email: string;
param_ids: [] u32;          // each parameter's VST3 id: its core id with the top bit cleared, as VST3 wants
module_entries: s32;

// An email address for the factory, if support_url is a mailto: link.
support_email :: (info: Plugin_Info) -> string {
    if begins_with(info.support_url, "mailto:") return slice(info.support_url, 7, info.support_url.count - 7);
    return "";
}

fnv1a :: (s: string) -> u32 {
    h: u32 = 0x811C9DC5;
    for 0..s.count - 1 {
        h ^= s[it];
        h *= 0x01000193;
    }
    return h;
}

json_escape :: (s: string) -> string {
    b: String_Builder;
    b.allocator = temp;
    for 0..s.count - 1 {
        c := s[it];
        if c == #char "\"" || c == #char "\\" { append(*b, #char "\\"); append(*b, c); }
        else if c < 0x20 print_to_builder(*b, "\\u%", formatInt(c, base = 16, minimum_digits = 4));
        else append(*b, c);
    }
    return builder_to_string(*b,, temp);
}

make_class_data :: (c: *Plugin_Class) -> bool {
    id, ok := vst3_class_id(c.info);
    if !ok {
        print("audio-plugin.vst3: % has vst3_class_id \"%\", which isn't 32 hex digits\n", c.info.name, c.info.vst3_class_id, to_standard_error = true);
        return false;
    }
    class_id = id;
    factory_email = copy_string(support_email(c.info),, plugin_heap());
    ids := NewArray(c.params.count, u32,, plugin_heap());
    for param, index: c.params {
        ids[index] = param.id & 0x7FFF_FFFF;
        if c.info.midi_controllers && is_midi_param(ids[index]) {
            print("audio-plugin.vst3: parameter %'s VST3 id % is one midi_controllers keeps; give it an id= below %\n", param.field, ids[index], MIDI_PARAM_BASE, to_standard_error = true);
            return false;
        }
        for j: 0..index - 1 if ids[j] == ids[index] {
            print("audio-plugin.vst3: parameters % and % have the same VST3 id %; give one an id= below 2^31\n", c.params[j].field, param.field, ids[j], to_standard_error = true);
            return false;
        }
    }
    param_ids = ids;
    return true;
}

index_of :: (id: Vst3.ParamID) -> int #no_context {
    for param_ids if it == id return it_index;
    return -1;
}

takes_notes :: () -> bool #no_context {
    return class.info.note_input || class.info.kind == .INSTRUMENT || class.info.kind == .NOTE_EFFECT;
}

sends_notes :: () -> bool #no_context {
    return class.info.note_output || class.info.kind == .NOTE_EFFECT;
}

// Atomic adds and loads that need no context, for #c_call code: compare_and_swap is built in, and gives the value it
// found when it fails.
add_s32 :: (p: *s32, delta: s32) -> s32 #no_context {
    old := load_s32(p);
    while true {
        ok, found := compare_and_swap(p, old, old + delta);
        if ok return old;
        old = found;
    }
    return 0;
}

load_s32 :: (p: *s32) -> s32 #no_context {
    _, found := compare_and_swap(p, 0, 0);
    return found;
}

// ---- Normalized values: VST3's 0 to 1, from the core's ranges ------------------------------------------------------

// Steps for a stepped parameter, as VST3's stepCount; 0 for a continuous one.
step_count :: (p: Param_Info) -> s32 #no_context {
    if !(p.flags & .STEPPED) return 0;
    return cast(s32) (p.max - p.min);
}

// Through the parameter's scale (params.jai), so a log parameter's automation lane is logarithmic; stepped takes
// equal shares of 0 to 1, as the SDK's RangeParameter::toPlain does.
to_normalized :: (p: Param_Info, plain: float64) -> float64 #no_context {
    return param_to_normalized(p, plain);
}

to_plain :: (p: Param_Info, normalized: float64) -> float64 #no_context {
    return param_from_normalized(p, normalized);
}

floor_f64 :: (x: float64) -> float64 #no_context {
    t := cast(float64) cast(s64) x;
    if t > x t -= 1;
    return t;
}

// ---- The factory ---------------------------------------------------------------------------------------------------

Factory :: struct {
    #as using iface: Vst3.IPluginFactory3;
}

factory: Factory;
factory_vtable: Vst3.IPluginFactory3Vtbl;
factory_refs: s32;
host_context: *Vst3.FUnknown;

factory_methods :: () -> Vst3_Methods(Vst3.IPluginFactory3Vtbl, Factory) {
    m: Vst3_Methods(Vst3.IPluginFactory3Vtbl, Factory);
    m.queryInterface = (this: *Factory, iid: *Tuid, obj: **void) -> Vst3.tresult #c_call {
        if !obj return Vst3.kInvalidArgument;
        if tuid_equal(iid, Vst3.FUnknown_iid) || tuid_equal(iid, Vst3.IPluginFactory_iid) || tuid_equal(iid, Vst3.IPluginFactory2_iid) || tuid_equal(iid, Vst3.IPluginFactory3_iid) {
            add_s32(*factory_refs, 1);
            obj.* = this;
            return Vst3.kResultOk;
        }
        obj.* = null;
        return Vst3.kNoInterface;
    };
    // The factory is static: counting keeps COM's rules for what the host sees, and the last release frees nothing.
    m.addRef = (this: *Factory) -> u32 #c_call { return cast(u32) (add_s32(*factory_refs, 1) + 1); };
    m.release = (this: *Factory) -> u32 #c_call {
        if load_s32(*factory_refs) <= 0 return 0;
        return cast(u32) (add_s32(*factory_refs, -1) - 1);
    };
    m.getFactoryInfo = (this: *Factory, info: *Vst3.PFactoryInfo) -> Vst3.tresult #c_call {
        if !info return Vst3.kInvalidArgument;
        info.* = .{};
        write_c_string(info.vendor, class.info.vendor);
        write_c_string(info.url, class.info.url);
        write_c_string(info.email, factory_email);
        info.flags = cast(s32) Vst3.PFactoryInfo_FactoryFlags.kUnicode;
        return Vst3.kResultOk;
    };
    m.countClasses = (this: *Factory) -> s32 #c_call { return 1; };
    m.getClassInfo = (this: *Factory, index: s32, info: *Vst3.PClassInfo) -> Vst3.tresult #c_call {
        if index != 0 || !info return Vst3.kInvalidArgument;
        info.* = .{};
        info.cid = class_id;
        info.cardinality = cast(s32) Vst3.PClassInfo_ClassCardinality.kManyInstances;
        write_c_string(info.category, VST3_AUDIO_EFFECT_CLASS);
        write_c_string(info.name, class.info.name);
        return Vst3.kResultOk;
    };
    m.getClassInfo2 = (this: *Factory, index: s32, info: *Vst3.PClassInfo2) -> Vst3.tresult #c_call {
        if index != 0 || !info return Vst3.kInvalidArgument;
        info.* = .{};
        info.cid = class_id;
        info.cardinality = cast(s32) Vst3.PClassInfo_ClassCardinality.kManyInstances;
        write_c_string(info.category, VST3_AUDIO_EFFECT_CLASS);
        write_c_string(info.name, class.info.name);
        info.classFlags = 0;
        with_main_context(#code { write_c_string(info.subCategories, vst3_subcategories(class.info)); });
        write_c_string(info.vendor, class.info.vendor);
        write_c_string(info.version, class.info.version);
        write_c_string(info.sdkVersion, Vst3.SDKVersionString);
        return Vst3.kResultOk;
    };
    m.getClassInfoUnicode = (this: *Factory, index: s32, info: *Vst3.PClassInfoW) -> Vst3.tresult #c_call {
        if index != 0 || !info return Vst3.kInvalidArgument;
        info.* = .{};
        info.cid = class_id;
        info.cardinality = cast(s32) Vst3.PClassInfo_ClassCardinality.kManyInstances;
        write_c_string(info.category, VST3_AUDIO_EFFECT_CLASS);
        write_utf16(info.name, class.info.name);
        info.classFlags = 0;
        with_main_context(#code { write_c_string(info.subCategories, vst3_subcategories(class.info)); });
        write_utf16(info.vendor, class.info.vendor);
        write_utf16(info.version, class.info.version);
        write_utf16(info.sdkVersion, Vst3.SDKVersionString);
        return Vst3.kResultOk;
    };
    m.createInstance = (this: *Factory, cid: *u8, iid: *u8, obj: **void) -> Vst3.tresult #c_call {
        if !obj return Vst3.kInvalidArgument;
        obj.* = null;
        if !tuid_equal(cid, class_id) || !iid return Vst3.kNoInterface;
        p: *Vst3_Plugin;
        with_main_context(#code { p = create_plugin(); });
        wanted := cast(*Tuid) iid;
        result := query(p, wanted, obj);
        release_plugin(p);      // the query holds the one reference now, or the plugin is gone
        return result;
    };
    m.setHostContext = (this: *Factory, context_: *Vst3.FUnknown) -> Vst3.tresult #c_call {
        host_context = context_;
        return Vst3.kResultOk;
    };
    return m;
}

// ---- The plugin object ---------------------------------------------------------------------------------------------

MAX_PENDING :: 4096;    // events and parameter points one process call can take; more are dropped

// One instance as hosts see it: four interfaces, each with its own vtable pointer. `component` is its identity.
Vst3_Plugin :: struct {
    component: Vst3.IComponent;
    processor: Vst3.IAudioProcessor;
    controller: Vst3.IEditController;
    requirements: Vst3.IProcessContextRequirements;
    midi_mapping: Vst3.IMidiMapping;

    refs: s32;
    instance: *Plugin_Instance;
    handler: *Vst3.IComponentHandler;
    initialized: s32;
    sample_rate: float64 = 44100;
    max_frames: s32 = 1024;
    processing: bool;
    pending: [] Pending;    // the audio thread's sorting space, from activation
    sidechain_active: bool; // the host turned on the sidechain bus
    latency_told: bool;     // restartComponent(kLatencyChanged) was called since activation
    midi_values: [MIDI_PARAM_COUNT] u64;    // what each mapped MIDI parameter was last set to, normalized: a float64's bits, atomic, since both threads set them
}

Pending :: struct {
    event: Plugin_Event;
    order: s32;
}

component_vtable: Vst3.IComponentVtbl;
processor_vtable: Vst3.IAudioProcessorVtbl;
controller_vtable: Vst3.IEditControllerVtbl;
requirements_vtable: Vst3.IProcessContextRequirementsVtbl;
midi_mapping_vtable: Vst3.IMidiMappingVtbl;

create_plugin :: () -> *Vst3_Plugin {
    p := New(Vst3_Plugin,, plugin_heap());
    p.component.lpVtbl = *component_vtable;
    p.processor.lpVtbl = *processor_vtable;
    p.controller.lpVtbl = *controller_vtable;
    p.requirements.lpVtbl = *requirements_vtable;
    p.midi_mapping.lpVtbl = *midi_mapping_vtable;
    for * p.midi_values {
        v := midi_param_default(MIDI_PARAM_BASE + cast(u32) it_index);
        it.* = (cast(*u64) *v).*;
    }
    p.refs = 1;
    p.instance = create_instance(class);
    return p;
}

destroy_plugin :: (p: *Vst3_Plugin) {
    if p.handler p.handler.lpVtbl.release(p.handler);
    destroy_instance(p.instance);
    array_free(p.pending,, plugin_heap());
    free(p,, plugin_heap());
}

query :: (p: *Vst3_Plugin, iid: *Tuid, obj: **void) -> Vst3.tresult #no_context {
    if !obj return Vst3.kInvalidArgument;
    found: *void;
    if tuid_equal(iid, Vst3.FUnknown_iid) || tuid_equal(iid, Vst3.IPluginBase_iid) || tuid_equal(iid, Vst3.IComponent_iid) found = *p.component;
    else if tuid_equal(iid, Vst3.IAudioProcessor_iid) found = *p.processor;
    else if tuid_equal(iid, Vst3.IEditController_iid) found = *p.controller;
    else if tuid_equal(iid, Vst3.IProcessContextRequirements_iid) found = *p.requirements;
    else if tuid_equal(iid, Vst3.IMidiMapping_iid) && class.info.midi_controllers found = *p.midi_mapping;
    obj.* = found;
    if !found return Vst3.kNoInterface;
    add_s32(*p.refs, 1);
    return Vst3.kResultOk;
}

add_ref_plugin :: (p: *Vst3_Plugin) -> u32 #no_context {
    return cast(u32) (add_s32(*p.refs, 1) + 1);
}

release_plugin :: (p: *Vst3_Plugin) -> u32 #c_call {
    refs := add_s32(*p.refs, -1) - 1;
    if refs == 0 with_main_context(#code { destroy_plugin(p); });
    return cast(u32) ifx refs < 0 then 0 else refs;
}

// The FUnknown methods of one interface field of Vst3_Plugin, as code for a Vst3_Methods(..., Face).
unknown_methods :: (m: *Vst3_Methods($V, $Face), $field: string) {
    m.queryInterface = (this: *Face, iid: *Tuid, obj: **void) -> Vst3.tresult #c_call { return query(owner_of(this, Vst3_Plugin, field), iid, obj); };
    m.addRef = (this: *Face) -> u32 #c_call { return add_ref_plugin(owner_of(this, Vst3_Plugin, field)); };
    m.release = (this: *Face) -> u32 #c_call { return release_plugin(owner_of(this, Vst3_Plugin, field)); };
}

plugin_initialize :: (p: *Vst3_Plugin, host_context: *Vst3.FUnknown) -> Vst3.tresult #c_call {
    // The host may initialize the component and then the controller it got from it: the same object, so count.
    add_s32(*p.initialized, 1);
    // The host's name, from its IHostApplication, if the context has one: the instance's Plugin_Host.
    if host_context && host_context.lpVtbl && p.instance.host.name == "" {
        with_main_context(#code {
            application: *Vst3.IHostApplication;
            iid := Vst3.IHostApplication_iid;
            if host_context.lpVtbl.queryInterface(host_context, *iid, cast(**void) *application) == Vst3.kResultOk && application {
                name: Vst3.String128;
                got := application.lpVtbl.getName(application, *name) == Vst3.kResultOk;
                set_host(p.instance, "VST3", ifx got then read_utf16(name,, temp) else "");
                application.lpVtbl.release(application);
            }
        });
    }
    if p.instance.host.format == "" with_main_context(#code { set_host(p.instance, "VST3"); });
    return Vst3.kResultOk;
}

plugin_terminate :: (p: *Vst3_Plugin) -> Vst3.tresult #c_call {
    if load_s32(*p.initialized) <= 0 return Vst3.kResultOk;
    if add_s32(*p.initialized, -1) == 1 {
        with_main_context(#code {
            if p.instance.active deactivate(p.instance);
            if p.handler { p.handler.lpVtbl.release(p.handler); p.handler = null; }
        });
    }
    return Vst3.kResultOk;
}

// ---- IComponent ---------------------------------------------------------------------------------------------------

component_methods :: () -> Vst3_Methods(Vst3.IComponentVtbl, Vst3.IComponent) {
    m: Vst3_Methods(Vst3.IComponentVtbl, Vst3.IComponent);
    unknown_methods(*m, "component");
    m.initialize = (this: *Vst3.IComponent, context_: *Vst3.FUnknown) -> Vst3.tresult #c_call { return plugin_initialize(owner_of(this, Vst3_Plugin, "component"), context_); };
    m.terminate = (this: *Vst3.IComponent) -> Vst3.tresult #c_call { return plugin_terminate(owner_of(this, Vst3_Plugin, "component")); };
    // No separate controller class: this object is its own controller.
    m.getControllerClassId = (this: *Vst3.IComponent, class_id: *Tuid) -> Vst3.tresult #c_call { return Vst3.kNotImplemented; };
    m.setIoMode = (this: *Vst3.IComponent, mode: Vst3.IoMode) -> Vst3.tresult #c_call { return Vst3.kNotImplemented; };
    m.getBusCount = (this: *Vst3.IComponent, type: Vst3.MediaType, dir: Vst3.BusDirection) -> s32 #c_call {
        n: s32 = ifx bus_channels(type, dir) > 0 then cast(s32) 1 else 0;
        if has_sidechain_bus(type, dir) n += 1;
        return n;
    };
    m.getBusInfo = (this: *Vst3.IComponent, type: Vst3.MediaType, dir: Vst3.BusDirection, index: s32, bus: *Vst3.BusInfo) -> Vst3.tresult #c_call {
        if !bus return Vst3.kInvalidArgument;
        if index == 1 && has_sidechain_bus(type, dir) {
            // Off until a host or its user turns it on, which is when it means anything.
            bus.* = .{};
            bus.mediaType = type;
            bus.direction = dir;
            bus.channelCount = class.info.sidechain_inputs;
            write_utf16(bus.name, "Sidechain");
            bus.busType = cast(s32) Vst3.BusTypes.kAux;
            return Vst3.kResultOk;
        }
        channels := bus_channels(type, dir);
        if index != 0 || channels <= 0 return Vst3.kInvalidArgument;
        bus.* = .{};
        bus.mediaType = type;
        bus.direction = dir;
        bus.channelCount = channels;
        input := dir == cast(s32) Vst3.BusDirections.kInput;
        if type == cast(s32) Vst3.MediaTypes.kAudio write_utf16(bus.name, ifx input then "Input" else "Output");
        else write_utf16(bus.name, ifx input then "Notes in" else "Notes out");
        bus.busType = cast(s32) Vst3.BusTypes.kMain;
        bus.flags = cast(u32) Vst3.BusInfo_BusFlags.kDefaultActive;
        return Vst3.kResultOk;
    };
    m.getRoutingInfo = (this: *Vst3.IComponent, in_info: *Vst3.RoutingInfo, out_info: *Vst3.RoutingInfo) -> Vst3.tresult #c_call { return Vst3.kNotImplemented; };
    m.activateBus = (this: *Vst3.IComponent, type: Vst3.MediaType, dir: Vst3.BusDirection, index: s32, state: Vst3.TBool) -> Vst3.tresult #c_call {
        if index == 1 && has_sidechain_bus(type, dir) {
            owner_of(this, Vst3_Plugin, "component").sidechain_active = state != 0;
            return Vst3.kResultOk;
        }
        if index != 0 || bus_channels(type, dir) <= 0 return Vst3.kInvalidArgument;
        return Vst3.kResultOk;
    };
    m.setActive = (this: *Vst3.IComponent, state: Vst3.TBool) -> Vst3.tresult #c_call {
        p := owner_of(this, Vst3_Plugin, "component");
        with_main_context(#code {
            if state {
                push_allocator(plugin_heap());
                if !p.pending.count p.pending = NewArray(MAX_PENDING, Pending, false);
                activate(p.instance, p.sample_rate, p.max_frames);
                p.latency_told = false;
            } else {
                deactivate(p.instance);
            }
        });
        return Vst3.kResultOk;
    };
    m.setState = (this: *Vst3.IComponent, state: *Vst3.IBStream) -> Vst3.tresult #c_call {
        p := owner_of(this, Vst3_Plugin, "component");
        result := load_from_stream(p, state);
        // Tell the controller side, which is this object, that values changed under it.
        if result == Vst3.kResultOk && p.handler p.handler.lpVtbl.restartComponent(p.handler, cast(s32) Vst3.RestartFlags.kParamValuesChanged);
        tell_host_of_latency(p);
        return result;
    };
    m.getState = (this: *Vst3.IComponent, state: *Vst3.IBStream) -> Vst3.tresult #c_call {
        p := owner_of(this, Vst3_Plugin, "component");
        if !state return Vst3.kInvalidArgument;
        result := Vst3.kResultOk;
        with_main_context(#code {
            bytes: [..] u8;
            bytes.allocator = temp;
            save_state(p.instance, *bytes);
            // A stream may take fewer bytes than offered: keep writing until all are taken.
            written := 0;
            while written < bytes.count {
                n: s32;
                r := state.lpVtbl.write(state, bytes.data + written, cast(s32) (bytes.count - written), *n);
                if r != Vst3.kResultOk || n <= 0 { result = Vst3.kResultFalse; break; }
                written += n;
            }
        });
        return result;
    };
    return m;
}

// Channels of the bus of `type` and `dir`, or 0 if there's none. An event bus has 16, MIDI's channels.
bus_channels :: (type: Vst3.MediaType, dir: Vst3.BusDirection) -> s32 #no_context {
    input := dir == cast(s32) Vst3.BusDirections.kInput;
    if type == cast(s32) Vst3.MediaTypes.kAudio return ifx input then class.info.audio_inputs else class.info.audio_outputs;
    if type == cast(s32) Vst3.MediaTypes.kEvent {
        has := ifx input then takes_notes() else sends_notes();
        return ifx has then cast(s32) 16 else 0;
    }
    return 0;
}

// Whether `type` and `dir` have the second, auxiliary audio input.
has_sidechain_bus :: (type: Vst3.MediaType, dir: Vst3.BusDirection) -> bool #no_context {
    return class.info.sidechain_inputs > 0 && class.info.audio_inputs > 0 && type == cast(s32) Vst3.MediaTypes.kAudio && dir == cast(s32) Vst3.BusDirections.kInput;
}

MAX_STATE_BYTES :: 1 << 24;

load_from_stream :: (p: *Vst3_Plugin, state: *Vst3.IBStream) -> Vst3.tresult #c_call {
    if !state return Vst3.kInvalidArgument;
    result := Vst3.kResultFalse;
    with_main_context(#code {
        bytes: [..] u8;
        bytes.allocator = temp;
        chunk: [4096] u8;
        failed := false;
        while true {
            n: s32;
            r := state.lpVtbl.read(state, chunk.data, chunk.count, *n);
            // Streams end with 0 bytes read, or with kResultFalse: either is the end, and the state then says if it's whole.
            if r != Vst3.kResultOk || n <= 0 break;
            if bytes.count + n > MAX_STATE_BYTES { failed = true; break; }
            array_add(*bytes, ..array_view(chunk, 0, n));
        }
        if !failed && load_state(p.instance, bytes) == "" result = Vst3.kResultOk;
    });
    return result;
}

// On the main thread, where VST3 wants restartComponent: if report_latency changed the latency, tells the host, which
// asks getLatencySamples and restarts the plugin. Called wherever a host or the editor calls in on that thread.
tell_host_of_latency :: (p: *Vst3_Plugin) #no_context {
    if p.latency_told || !p.handler || !p.instance.active || !latency_changed(p.instance) return;
    p.latency_told = true;
    p.handler.lpVtbl.restartComponent(p.handler, cast(s32) Vst3.RestartFlags.kLatencyChanged);
}

// ---- IAudioProcessor ----------------------------------------------------------------------------------------------

// A speaker arrangement of `channels`: mono, stereo, or the first `channels` speakers.
arrangement_for :: (channels: s32) -> Vst3.SpeakerArrangement #no_context {
    if channels <= 0 return Vst3.SpeakerArr_kEmpty;
    if channels == 1 return Vst3.SpeakerArr_kMono;
    if channels == 2 return Vst3.SpeakerArr_kStereo;
    return ((cast(u64) 1) << cast(u64) channels) - 1;
}

speaker_count :: (arrangement: Vst3.SpeakerArrangement) -> s32 #no_context {
    n: s32;
    a := arrangement;
    while a { n += cast(s32) (a & 1); a >>= 1; }
    return n;
}

processor_methods :: () -> Vst3_Methods(Vst3.IAudioProcessorVtbl, Vst3.IAudioProcessor) {
    m: Vst3_Methods(Vst3.IAudioProcessorVtbl, Vst3.IAudioProcessor);
    unknown_methods(*m, "processor");
    // Only the arrangements the plugin has: the host then asks for those with getBusArrangement.
    m.setBusArrangements = (this: *Vst3.IAudioProcessor, inputs: *Vst3.SpeakerArrangement, num_ins: s32, outputs: *Vst3.SpeakerArrangement, num_outs: s32) -> Vst3.tresult #c_call {
        want_ins := ifx class.info.audio_inputs > 0 then 1 else 0;
        want_outs := ifx class.info.audio_outputs > 0 then 1 else 0;
        with_sidechain := want_ins > 0 && class.info.sidechain_inputs > 0;
        if with_sidechain want_ins = 2;
        if num_ins != want_ins || num_outs != want_outs return Vst3.kResultFalse;
        if with_sidechain && (!inputs || speaker_count(inputs[1]) != class.info.sidechain_inputs) return Vst3.kResultFalse;
        if num_ins && (!inputs || speaker_count(inputs[0]) != class.info.audio_inputs) return Vst3.kResultFalse;
        if num_outs && (!outputs || speaker_count(outputs[0]) != class.info.audio_outputs) return Vst3.kResultFalse;
        return Vst3.kResultTrue;
    };
    m.getBusArrangement = (this: *Vst3.IAudioProcessor, dir: Vst3.BusDirection, index: s32, arr: *Vst3.SpeakerArrangement) -> Vst3.tresult #c_call {
        if !arr return Vst3.kInvalidArgument;
        if index == 1 && has_sidechain_bus(cast(s32) Vst3.MediaTypes.kAudio, dir) {
            arr.* = arrangement_for(class.info.sidechain_inputs);
            return Vst3.kResultOk;
        }
        channels := bus_channels(cast(s32) Vst3.MediaTypes.kAudio, dir);
        if index != 0 || channels <= 0 return Vst3.kInvalidArgument;
        arr.* = arrangement_for(channels);
        return Vst3.kResultOk;
    };
    m.canProcessSampleSize = (this: *Vst3.IAudioProcessor, size: s32) -> Vst3.tresult #c_call {
        return ifx size == cast(s32) Vst3.SymbolicSampleSizes.kSample32 then Vst3.kResultTrue else Vst3.kResultFalse;
    };
    // The value from activation once active; before that, at the rate setupProcessing gave.
    m.getLatencySamples = (this: *Vst3.IAudioProcessor) -> u32 #c_call {
        p := owner_of(this, Vst3_Plugin, "processor");
        latency := 0;
        with_main_context(#code { latency = plugin_latency(p.instance, p.sample_rate); });
        return ifx latency > 0xFFFF_FFFF then 0xFFFF_FFFF else cast(u32) latency;
    };
    m.setupProcessing = (this: *Vst3.IAudioProcessor, setup: *Vst3.ProcessSetup) -> Vst3.tresult #c_call {
        p := owner_of(this, Vst3_Plugin, "processor");
        if !setup || !is_sample_rate(setup.sampleRate) || setup.maxSamplesPerBlock <= 0 return Vst3.kInvalidArgument;
        if setup.symbolicSampleSize != cast(s32) Vst3.SymbolicSampleSizes.kSample32 return Vst3.kResultFalse;
        p.sample_rate = setup.sampleRate;
        p.max_frames = setup.maxSamplesPerBlock;
        set_offline(p.instance, setup.processMode == cast(s32) Vst3.ProcessModes.kOffline);
        return Vst3.kResultOk;
    };
    m.setProcessing = (this: *Vst3.IAudioProcessor, state: Vst3.TBool) -> Vst3.tresult #c_call {
        owner_of(this, Vst3_Plugin, "processor").processing = state != 0;
        return Vst3.kResultOk;
    };
    m.process = plugin_process;
    m.getTailSamples = (this: *Vst3.IAudioProcessor) -> u32 #c_call {
        return tail_samples(class.info, owner_of(this, Vst3_Plugin, "processor").sample_rate);   // kNoTail is 0, kInfiniteTail all ones
    };
    return m;
}

// One host block: parameter points and events are merged in time order, and the core's runner splits the block at
// each, so every change lands on its sample. A point sets the value at its sample; VST3's ramp between two points
// becomes a step at each.
plugin_process :: (this: *Vst3.IAudioProcessor, data: *Vst3.ProcessData) -> Vst3.tresult #c_call {
    p := owner_of(this, Vst3_Plugin, "processor");
    instance := p.instance;
    if !data return Vst3.kInvalidArgument;
    if !instance.active || !p.pending.count return Vst3.kNotInitialized;
    if data.numSamples > 0 && data.symbolicSampleSize != cast(s32) Vst3.SymbolicSampleSizes.kSample32 return Vst3.kInvalidArgument;
    // Each call says its mode. kPrefetch counts as real time, as JUCE has it: what's fetched ahead is still played.
    set_offline(instance, data.processMode == cast(s32) Vst3.ProcessModes.kOffline);
    with_audio_context(instance, #code {
        inputs: [MAX_CHANNELS] *float;
        outputs: [MAX_CHANNELS] *float;
        sidechain: [MAX_CHANNELS] *float;
        input_count := bus_pointers(data.inputs, data.numInputs, *inputs);
        output_count := bus_pointers(data.outputs, data.numOutputs, *outputs);
        sidechain_count := ifx p.sidechain_active then bus_pointers(data.inputs, data.numInputs, *sidechain, 1) else 0;
        for 0..data.numOutputs - 1 data.outputs[it].silenceFlags = 0;

        // Gathered first, then sorted by time; ties keep the order they came in: parameters, then events.
        count := 0;
        changes := data.inputParameterChanges;
        if changes {
            queues := changes.lpVtbl.getParameterCount(changes);
            for q: 0..queues - 1 {
                queue := changes.lpVtbl.getParameterData(changes, q);
                if !queue continue;
                id := queue.lpVtbl.getParameterId(queue);
                if class.info.midi_controllers && is_midi_param(id) {
                    points := queue.lpVtbl.getPointCount(queue);
                    for 0..points - 1 {
                        offset: s32;
                        value: float64;
                        if queue.lpVtbl.getPoint(queue, it, *offset, *value) != Vst3.kResultOk || !is_number(value) continue;
                        set_midi_value(p, id, value);
                        add_pending(p, *count, .{kind = .MIDI, time = offset, midi = midi_from_param(id, value)});
                    }
                    continue;
                }
                index := index_of(id);
                if index < 0 continue;
                points := queue.lpVtbl.getPointCount(queue);
                for 0..points - 1 {
                    offset: s32;
                    value: float64;
                    // A NaN is no change; to_plain would make it the range's minimum.
                    if queue.lpVtbl.getPoint(queue, it, *offset, *value) != Vst3.kResultOk || !(value == value) continue;
                    add_pending(p, *count, .{kind = .PARAM, time = offset, param_index = cast(s32) index, value = to_plain(class.params[index], value)});
                }
            }
        }
        events := data.inputEvents;
        if events {
            n := events.lpVtbl.getEventCount(events);
            for 0..n - 1 {
                e: Vst3.Event;
                if events.lpVtbl.getEvent(events, it, *e) != Vst3.kResultOk continue;
                converted, ok := from_vst3(*e);
                if ok add_pending(p, *count, converted);
            }
        }
        sort_pending(array_view(p.pending, 0, count));

        output: Event_Output;
        output.data = data.outputEvents;
        if data.outputEvents output.push = push_event;
        steady: s64 = -1;
        if data.processContext && (data.processContext.state & cast(u32) Vst3.ProcessContext_StatesAndFlags.kContTimeValid) steady = data.processContext.continousTimeSamples;

        runner := begin_block(instance, max(data.numSamples, 0), array_view(inputs, 0, input_count), array_view(outputs, 0, output_count), *output, steady, array_view(sidechain, 0, sidechain_count), transport_from_vst3(data.processContext));
        for 0..count - 1 {
            e := *p.pending[it].event;
            advance(*runner, e.time);
            deliver(*runner, e);
        }
        finish_block(*runner);
    });
    return Vst3.kResultOk;
}

add_pending :: (p: *Vst3_Plugin, count: *int, e: Plugin_Event) {
    if count.* >= p.pending.count return;
    p.pending[count.*] = .{e, cast(s32) count.*};
    count.* += 1;
}

bus_pointers :: (buses: *Vst3.AudioBusBuffers, count: s32, out: *[MAX_CHANNELS] *float, bus := 0) -> int {
    if !buses || count <= bus || !buses[bus].channelBuffers32 return 0;
    n := min(cast(int) buses[bus].numChannels, MAX_CHANNELS);
    for 0..n - 1 out.*[it] = buses[bus].channelBuffers32[it];
    return n;
}

// VST3's process context as the core's transport: `known` false if the host gives no context.
transport_from_vst3 :: (c: *Vst3.ProcessContext) -> Plugin_Transport {
    result: Plugin_Transport;
    if !c return result;
    has :: (state: u32, flag: Vst3.ProcessContext_StatesAndFlags) -> bool #no_context { return (state & cast(u32) flag) != 0; }
    result.known = true;
    result.playing = has(c.state, .kPlaying);
    result.recording = has(c.state, .kRecording);
    result.looping = has(c.state, .kCycleActive);
    result.has_tempo = has(c.state, .kTempoValid) && is_tempo(c.tempo);
    result.has_beats = has(c.state, .kProjectTimeMusicValid) && is_number(c.projectTimeMusic);
    result.has_time_signature = has(c.state, .kTimeSigValid);
    if result.has_tempo result.tempo = c.tempo;
    if result.has_beats result.beats = c.projectTimeMusic;
    result.has_bar = has(c.state, .kBarPositionValid) && is_number(c.barPositionMusic);
    if result.has_bar result.bar_start = c.barPositionMusic;
    result.has_loop = has(c.state, .kCycleValid) && is_number(c.cycleStartMusic) && is_number(c.cycleEndMusic);
    if result.has_loop {
        result.loop_start = c.cycleStartMusic;
        result.loop_end = c.cycleEndMusic;
    }
    if is_sample_rate(c.sampleRate) {
        result.has_seconds = true;
        result.seconds = c.projectTimeSamples / c.sampleRate;
    }
    if result.has_time_signature {
        result.numerator = c.timeSigNumerator;
        result.denominator = c.timeSigDenominator;
    }
    return result;
}

// ---- MIDI controllers, for plugins with Plugin_Info.midi_controllers. VST3 has no controller events: a host turns a
// controller, channel pressure or pitch bend into a parameter that IMidiMapping names, so every plugin that wants them
// keeps a range of hidden parameters for them, 16 channels of 130, at the top of VST3's ids. nih-plug, JUCE and DPF do
// the same.

MIDI_PARAM_COUNT :: 16 * cast(u32) Vst3.ControllerNumbers.kCountCtrlNumber;
MIDI_PARAM_BASE :: 0x8000_0000 - MIDI_PARAM_COUNT;

is_midi_param :: (id: u32) -> bool #no_context {
    return id >= MIDI_PARAM_BASE && id < MIDI_PARAM_BASE + MIDI_PARAM_COUNT;
}

// The MIDI message a mapped parameter's value stands for. Pitch bend is 14 bits, with 0.5 at rest.
midi_from_param :: (id: u32, value: float64) -> [3] u8 {
    per_channel :: cast(u32) Vst3.ControllerNumbers.kCountCtrlNumber;
    slot := id - MIDI_PARAM_BASE;
    channel := cast(u8) (slot / per_channel);
    controller := slot % per_channel;
    v := clamp(value, 0, 1);
    if controller == cast(u32) Vst3.ControllerNumbers.kPitchBend {
        bend := cast(int) (v * 16383 + 0.5);
        return .[0xE0 | channel, cast(u8) (bend & 0x7F), cast(u8) (bend >> 7)];
    }
    seven := cast(u8) (v * 127 + 0.5);
    if controller == cast(u32) Vst3.ControllerNumbers.kAfterTouch return .[0xD0 | channel, seven, 0];
    return .[0xB0 | channel, cast(u8) controller, seven];
}

sort_pending :: (pending: [] Pending) {
    // Insertion sort: each parameter queue and the event list are already in time order, so this is nearly sorted.
    for i: 1..pending.count - 1 {
        j := i;
        while j > 0 && (pending[j - 1].event.time > pending[j].event.time || (pending[j - 1].event.time == pending[j].event.time && pending[j - 1].order > pending[j].order)) {
            pending[j - 1], pending[j] = pending[j], pending[j - 1];
            j -= 1;
        }
    }
}

// A VST3 event as a core event: note on and off, poly pressure as a PRESSURE expression, and a kDataEvent of kMidiSysEx
// that's one whole message as a SYSEX, whose bytes are the host's, valid for this process call. False for the rest.
from_vst3 :: (e: *Vst3.Event) -> Plugin_Event, bool {
    result: Plugin_Event;
    result.time = e.sampleOffset;
    if cast(Vst3.Event_EventTypes) e.type == {
        case .kNoteOnEvent;
            n := e.noteOn;
            result.kind = .NOTE_ON;
            result.note = .{n.noteId, cast(s16) e.busIndex, n.channel, n.pitch, n.velocity};
        case .kNoteOffEvent;
            n := e.noteOff;
            result.kind = .NOTE_OFF;
            result.note = .{n.noteId, cast(s16) e.busIndex, n.channel, n.pitch, n.velocity};
        case .kPolyPressureEvent;
            n := e.polyPressure;
            result.kind = .NOTE_EXPRESSION;
            result.expression = .PRESSURE;
            result.note = .{n.noteId, cast(s16) e.busIndex, n.channel, n.pitch, 0};
            result.value = n.pressure;
        case .kDataEvent;
            d := e.data;
            bytes: [] u8 = .{cast(s64) d.size, d.bytes};
            if d.type != cast(u32) Vst3.DataEvent_DataTypes.kMidiSysEx || !d.bytes || !is_sysex(bytes) return result, false;
            result.kind = .SYSEX;
            result.sysex = bytes;
            result.midi_port = cast(u16) e.busIndex;
        case;
            return result, false;
    }
    return result, true;
}

// Sends a core event to the host: notes as VST3 note events, MIDI notes likewise, and MIDI controllers, pressure,
// pitch bend and program changes as VST3's legacy MIDI CC output events, SysEx as a kDataEvent of kMidiSysEx, whose bytes
// the core keeps until the next block. NOTE_END and NOTE_CHOKE have no VST3 form.
push_event :: (data: *void, event: *Plugin_Event) -> bool {
    list := cast(*Vst3.IEventList) data;
    e: Vst3.Event;
    e.busIndex = 0;
    e.sampleOffset = event.time;
    if event.kind == {
        case .NOTE_ON;
            e.type = cast(u16) Vst3.Event_EventTypes.kNoteOnEvent;
            e.noteOn = .{channel = event.note.channel, pitch = event.note.key, velocity = cast(float32) event.note.velocity, noteId = event.note.note_id};
        case .NOTE_OFF;
            e.type = cast(u16) Vst3.Event_EventTypes.kNoteOffEvent;
            e.noteOff = .{channel = event.note.channel, pitch = event.note.key, velocity = cast(float32) event.note.velocity, noteId = event.note.note_id};
        case .MIDI;
            status := event.midi[0] & 0xF0;
            channel := cast(s16) (event.midi[0] & 0x0F);
            if status == 0x90 && event.midi[2] > 0 {
                e.type = cast(u16) Vst3.Event_EventTypes.kNoteOnEvent;
                e.noteOn = .{channel = channel, pitch = cast(s16) event.midi[1], velocity = event.midi[2] / 127.0, noteId = -1};
            } else if status == 0x80 || status == 0x90 {
                e.type = cast(u16) Vst3.Event_EventTypes.kNoteOffEvent;
                e.noteOff = .{channel = channel, pitch = cast(s16) event.midi[1], velocity = event.midi[2] / 127.0, noteId = -1};
            } else {
                cc: Vst3.LegacyMIDICCOutEvent;
                cc.channel = cast(s8) channel;
                if status == {
                    case 0xB0; cc.controlNumber = event.midi[1]; cc.value = cast(s8) event.midi[2];
                    case 0xD0; cc.controlNumber = cast(u8) Vst3.ControllerNumbers.kAfterTouch; cc.value = cast(s8) event.midi[1];
                    case 0xE0; cc.controlNumber = cast(u8) Vst3.ControllerNumbers.kPitchBend; cc.value = cast(s8) event.midi[1]; cc.value2 = cast(s8) event.midi[2];
                    case 0xC0; cc.controlNumber = cast(u8) Vst3.ControllerNumbers.kCtrlProgramChange; cc.value = cast(s8) event.midi[1];
                    case; return false;
                }
                e.type = cast(u16) Vst3.Event_EventTypes.kLegacyMIDICCOutEvent;
                e.midiCCOut = cc;
            }
        case .SYSEX;
            e.type = cast(u16) Vst3.Event_EventTypes.kDataEvent;
            e.data = .{size = cast(u32) event.sysex.count, type = cast(u32) Vst3.DataEvent_DataTypes.kMidiSysEx, bytes = event.sysex.data};
        case;
            return false;
    }
    return list.lpVtbl.addEvent(list, *e) == Vst3.kResultOk;
}

// ---- IEditController ----------------------------------------------------------------------------------------------

controller_methods :: () -> Vst3_Methods(Vst3.IEditControllerVtbl, Vst3.IEditController) {
    m: Vst3_Methods(Vst3.IEditControllerVtbl, Vst3.IEditController);
    unknown_methods(*m, "controller");
    m.initialize = (this: *Vst3.IEditController, context_: *Vst3.FUnknown) -> Vst3.tresult #c_call { return plugin_initialize(owner_of(this, Vst3_Plugin, "controller"), context_); };
    m.terminate = (this: *Vst3.IEditController) -> Vst3.tresult #c_call { return plugin_terminate(owner_of(this, Vst3_Plugin, "controller")); };
    // The component's state, which hosts give the controller to show: here they're one, so loading again changes nothing.
    m.setComponentState = (this: *Vst3.IEditController, state: *Vst3.IBStream) -> Vst3.tresult #c_call {
        return load_from_stream(owner_of(this, Vst3_Plugin, "controller"), state);
    };
    // The controller keeps nothing of its own beyond the component's state.
    m.setState = (this: *Vst3.IEditController, state: *Vst3.IBStream) -> Vst3.tresult #c_call { return Vst3.kResultOk; };
    m.getState = (this: *Vst3.IEditController, state: *Vst3.IBStream) -> Vst3.tresult #c_call { return Vst3.kResultOk; };
    m.getParameterCount = (this: *Vst3.IEditController) -> s32 #c_call {
        return cast(s32) (class.params.count + ifx class.info.midi_controllers then cast(int) MIDI_PARAM_COUNT else 0);
    };
    m.getParameterInfo = (this: *Vst3.IEditController, index: s32, info: *Vst3.ParameterInfo) -> Vst3.tresult #c_call {
        if class.info.midi_controllers && index >= class.params.count && index < class.params.count + cast(int) MIDI_PARAM_COUNT && info {
            id := MIDI_PARAM_BASE + cast(u32) (index - class.params.count);
            info.* = .{};
            info.id = id;
            with_main_context(#code { write_utf16(info.title, tprint("MIDI %", id - MIDI_PARAM_BASE)); });
            info.flags = cast(s32) Vst3.ParameterInfo_ParameterFlags.kIsHidden;
            info.defaultNormalizedValue = midi_param_default(id);
            return Vst3.kResultOk;
        }
        if index < 0 || index >= class.params.count || !info return Vst3.kInvalidArgument;
        param := *class.params[index];
        info.* = .{};
        info.id = param_ids[index];
        write_utf16(info.title, param.name);
        write_utf16(info.shortTitle, param.name);
        write_utf16(info.units, param.unit);
        info.stepCount = step_count(param);
        info.defaultNormalizedValue = to_normalized(param, param.default_value);
        info.unitId = Vst3.kRootUnitId;
        flags: u32;
        if param.flags & .AUTOMATABLE flags |= cast(u32) Vst3.ParameterInfo_ParameterFlags.kCanAutomate;
        if param.flags & .READ_ONLY   flags |= cast(u32) Vst3.ParameterInfo_ParameterFlags.kIsReadOnly;
        if param.flags & .HIDDEN      flags |= cast(u32) Vst3.ParameterInfo_ParameterFlags.kIsHidden;
        if param.flags & .ENUM        flags |= cast(u32) Vst3.ParameterInfo_ParameterFlags.kIsList;
        if param.flags & .BYPASS      flags |= cast(u32) Vst3.ParameterInfo_ParameterFlags.kIsBypass;
        info.flags = cast(s32) flags;
        return Vst3.kResultOk;
    };
    m.getParamStringByValue = (this: *Vst3.IEditController, id: Vst3.ParamID, normalized: float64, text: *Vst3.String128) -> Vst3.tresult #c_call {
        if class.info.midi_controllers && is_midi_param(id) && text {
            with_main_context(#code { write_utf16(text.*, tprint("%", formatFloat(normalized, trailing_width = 3, zero_removal = .NO))); });
            return Vst3.kResultOk;
        }
        index := index_of(id);
        if index < 0 || !text return Vst3.kInvalidArgument;
        with_main_context(#code { write_utf16(text.*, param_to_text(class.params[index], to_plain(class.params[index], normalized))); });
        return Vst3.kResultOk;
    };
    m.getParamValueByString = (this: *Vst3.IEditController, id: Vst3.ParamID, text: *u16, normalized: *float64) -> Vst3.tresult #c_call {
        if class.info.midi_controllers && is_midi_param(id) && text && normalized {
            ok := false;
            with_main_context(#code {
                value, parsed := string_to_float64(read_utf16(text,, temp));
                if parsed && is_number(value) { normalized.* = clamp(value, 0, 1); ok = true; }
            });
            return ifx ok then Vst3.kResultOk else Vst3.kResultFalse;
        }
        index := index_of(id);
        if index < 0 || !text || !normalized return Vst3.kInvalidArgument;
        ok := false;
        with_main_context(#code {
            value: float64;
            value, ok = text_to_param(class.params[index], read_utf16(text,, temp));
            if ok normalized.* = to_normalized(class.params[index], value);
        });
        return ifx ok then Vst3.kResultOk else Vst3.kResultFalse;
    };
    m.normalizedParamToPlain = (this: *Vst3.IEditController, id: Vst3.ParamID, normalized: float64) -> float64 #c_call {
        if class.info.midi_controllers && is_midi_param(id) return normalized;
        index := index_of(id);
        if index < 0 return 0;
        return to_plain(class.params[index], normalized);
    };
    m.plainParamToNormalized = (this: *Vst3.IEditController, id: Vst3.ParamID, plain: float64) -> float64 #c_call {
        if class.info.midi_controllers && is_midi_param(id) return plain;
        index := index_of(id);
        if index < 0 return 0;
        return to_normalized(class.params[index], plain);
    };
    m.getParamNormalized = (this: *Vst3.IEditController, id: Vst3.ParamID) -> float64 #c_call {
        p := owner_of(this, Vst3_Plugin, "controller");
        if class.info.midi_controllers && is_midi_param(id) {
            bits := atomic_load(*p.midi_values[id - MIDI_PARAM_BASE]);
            return (cast(*float64) *bits).*;
        }
        index := index_of(id);
        if index < 0 return 0;
        return to_normalized(class.params[index], param_value(p.instance, index));
    };
    m.setParamNormalized = (this: *Vst3.IEditController, id: Vst3.ParamID, normalized: float64) -> Vst3.tresult #c_call {
        p := owner_of(this, Vst3_Plugin, "controller");
        if class.info.midi_controllers && is_midi_param(id) {
            if !is_number(normalized) return Vst3.kInvalidArgument;
            set_midi_value(p, id, normalized);
            return Vst3.kResultOk;
        }
        index := index_of(id);
        if index < 0 || !(normalized == normalized) return Vst3.kInvalidArgument;
        with_main_context(#code { request_param(p.instance, index, to_plain(class.params[index], normalized)); });
        tell_host_of_latency(p);
        return Vst3.kResultOk;
    };
    m.setComponentHandler = (this: *Vst3.IEditController, handler: *Vst3.IComponentHandler) -> Vst3.tresult #c_call {
        p := owner_of(this, Vst3_Plugin, "controller");
        if handler == p.handler return Vst3.kResultTrue;
        if p.handler p.handler.lpVtbl.release(p.handler);
        p.handler = handler;
        if handler handler.lpVtbl.addRef(handler);
        return Vst3.kResultTrue;
    };
    m.createView = (this: *Vst3.IEditController, name: *u8) -> *Vst3.IPlugView #c_call { return create_view(owner_of(this, Vst3_Plugin, "controller"), name); };
    return m;
}

set_midi_value :: (p: *Vst3_Plugin, id: u32, value: float64) #no_context {
    v := value;
    atomic_store(*p.midi_values[id - MIDI_PARAM_BASE], (cast(*u64) *v).*);
}

midi_param_default :: (id: u32) -> float64 #no_context {
    return ifx (id - MIDI_PARAM_BASE) % cast(u32) Vst3.ControllerNumbers.kCountCtrlNumber == cast(u32) Vst3.ControllerNumbers.kPitchBend then 0.5 else 0.0;
}

midi_mapping_methods :: () -> Vst3_Methods(Vst3.IMidiMappingVtbl, Vst3.IMidiMapping) {
    m: Vst3_Methods(Vst3.IMidiMappingVtbl, Vst3.IMidiMapping);
    unknown_methods(*m, "midi_mapping");
    m.getMidiControllerAssignment = (this: *Vst3.IMidiMapping, bus: s32, channel: s16, controller: Vst3.CtrlNumber, id: *Vst3.ParamID) -> Vst3.tresult #c_call {
        per_channel :: cast(s16) Vst3.ControllerNumbers.kCountCtrlNumber;
        if bus != 0 || channel < 0 || channel >= 16 || controller < 0 || controller >= per_channel || !id return Vst3.kResultFalse;
        id.* = MIDI_PARAM_BASE + cast(u32) channel * cast(u32) per_channel + cast(u32) controller;
        return Vst3.kResultTrue;
    };
    return m;
}

requirements_methods :: () -> Vst3_Methods(Vst3.IProcessContextRequirementsVtbl, Vst3.IProcessContextRequirements) {
    m: Vst3_Methods(Vst3.IProcessContextRequirementsVtbl, Vst3.IProcessContextRequirements);
    unknown_methods(*m, "requirements");
    // The core's steady time is VST3's continuous time.
    m.getProcessContextRequirements = (this: *Vst3.IProcessContextRequirements) -> u32 #c_call {
        F :: Vst3.IProcessContextRequirements_Flags;
        // One at a time: `cast(u32) A | cast(u32) B` with enum members doesn't compile on the official compiler (round 10).
        needs: u32;
        needs |= cast(u32) F.kNeedContinousTimeSamples;
        needs |= cast(u32) F.kNeedProjectTimeMusic;
        needs |= cast(u32) F.kNeedBarPositionMusic;
        needs |= cast(u32) F.kNeedCycleMusic;
        needs |= cast(u32) F.kNeedTempo;
        needs |= cast(u32) F.kNeedTimeSignature;
        needs |= cast(u32) F.kNeedTransportState;
        return needs;
    };
    return m;
}

setup_vtables :: () {
    factory_vtable = vtable(factory_methods());
    component_vtable = vtable(component_methods());
    processor_vtable = vtable(processor_methods());
    controller_vtable = vtable(controller_methods());
    requirements_vtable = vtable(requirements_methods());
    midi_mapping_vtable = vtable(midi_mapping_methods());
}

#load "view.jai";
