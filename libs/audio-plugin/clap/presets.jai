// CLAP's factory presets, for a plugin with `PRESETS`: the preset-discovery factory lists them and the preset-load
// extension loads them. They're inside the plugin, which the header calls CLAP_PRESET_DISCOVERY_LOCATION_PLUGIN: one
// location with a null path, no files and no file type, the plugin acting as the container, so each preset has a name
// and a load key. The key is the preset's name, which a project a host saved can keep across a new order of presets.

PRESET_PROVIDER_SUFFIX :: ".presets";

preset_provider_descriptor: C.clap_preset_discovery_provider_descriptor;
preset_names: [] *u8;       // C copies of the presets' names, which last until the library is unloaded

// The provider's descriptor and the names. From make_descriptor, in its allocator.
make_preset_descriptor :: () {
    if !class.presets.count return;
    preset_provider_descriptor.clap_version = C.CLAP_VERSION;
    preset_provider_descriptor.id = to_c_string(join(class.info.id, PRESET_PROVIDER_SUFFIX,, temp));
    preset_provider_descriptor.name = to_c_string(class.info.name);
    preset_provider_descriptor.vendor = to_c_string(class.info.vendor);
    preset_names = NewArray(class.presets.count, *u8);
    for class.presets preset_names[it_index] = to_c_string(it.name);
}

// One provider a host made, for one indexer. Its pointer to the first field is the host's pointer to it.
Preset_Provider :: struct {
    provider: C.clap_preset_discovery_provider;
    indexer: *C.clap_preset_discovery_indexer;
}

// Thread-safe, as the factory must be: what it reads was made in init, and doesn't change.
preset_discovery_factory := C.clap_preset_discovery_factory.{
    count = (f: *C.clap_preset_discovery_factory) -> u32 #c_call { return 1; },
    get_descriptor = (f: *C.clap_preset_discovery_factory, index: u32) -> *C.clap_preset_discovery_provider_descriptor #c_call {
        if index != 0 return null;
        return *preset_provider_descriptor;
    },
    create = (f: *C.clap_preset_discovery_factory, indexer: *C.clap_preset_discovery_indexer, id: *u8) -> *C.clap_preset_discovery_provider #c_call {
        if !indexer || !clap_id_is(id, to_string(preset_provider_descriptor.id)) return null;
        result: *C.clap_preset_discovery_provider;
        with_main_context(#code {
            p := New(Preset_Provider,, plugin_heap());
            p.indexer = indexer;
            p.provider = .{
                desc = *preset_provider_descriptor,
                provider_data = p,
                init = preset_provider_init,
                destroy = preset_provider_destroy,
                get_metadata = preset_provider_get_metadata,
                get_extension = (provider: *C.clap_preset_discovery_provider, id: *u8) -> *void #c_call { return null; },
            };
            result = *p.provider;
        });
        return result;
    },
};

preset_provider_init :: (provider: *C.clap_preset_discovery_provider) -> bool #c_call {
    p := cast(*Preset_Provider) provider.provider_data;
    location := C.clap_preset_discovery_location.{
        flags = xx C.clap_preset_discovery_flags.FACTORY_CONTENT,
        name = descriptor.name,
        kind = xx C.clap_preset_discovery_location_kind.PLUGIN,
        location = null,
    };
    return p.indexer.declare_location(p.indexer, *location);
}

preset_provider_destroy :: (provider: *C.clap_preset_discovery_provider) #c_call {
    p := cast(*Preset_Provider) provider.provider_data;
    with_main_context(#code { free(p,, plugin_heap()); });
}

preset_provider_get_metadata :: (provider: *C.clap_preset_discovery_provider, kind: u32, location: *u8, receiver: *C.clap_preset_discovery_metadata_receiver) -> bool #c_call {
    if !receiver || !is_our_preset_location(kind, location) return false;
    id := C.clap_universal_plugin_id.{abi = "clap".data, id = descriptor.id};
    for preset_names {
        if !receiver.begin_preset(receiver, it, it) return true;    // the receiver said to stop, as it may
        receiver.add_plugin_id(receiver, *id);
        receiver.add_creator(receiver, descriptor.vendor);
    }
    return true;
}

// PLUGIN, with no path, as the header says the location must be. Some hosts may pass an empty one for a null they stored.
is_our_preset_location :: (kind: u32, location: *u8) -> bool #no_context {
    return kind == xx C.clap_preset_discovery_location_kind.PLUGIN && (!location || location[0] == 0);
}

// --- preset-load

preset_load_extension := C.clap_plugin_preset_load.{
    from_location = (plugin: *C.clap_plugin, kind: u32, location: *u8, load_key: *u8) -> bool #c_call {
        p := from(plugin);
        message := "";
        with_main_context(#code {
            if !is_our_preset_location(kind, location) {
                message = "this plugin's presets are inside it, at no location";
            } else {
                index := ifx load_key then find_preset(class.presets, clap_string(load_key)) else -1;
                if !load_preset(p.instance, index) message = "this plugin has no such preset";
                else after_host_loaded_preset(p, index);
            }
            if message && p.host_preset_load && p.host_preset_load.on_error {
                p.host_preset_load.on_error(p.host, kind, location, load_key, 0, temp_c_string(message));
            }
        });
        if message return false;
        if p.host_params && p.host_params.rescan p.host_params.rescan(p.host, xx C.CLAP_PARAM_RESCAN.VALUES);
        if p.host_preset_load && p.host_preset_load.loaded p.host_preset_load.loaded(p.host, kind, location, load_key);
        return true;
    },
};

// An edit the editor made that the host hasn't heard yet mustn't arrive after the preset and undo it to the host, so it
// takes the preset's value. The gesture of a drag the preset interrupts closes with that value too. (A rescan
// has the host read every value, so it needn't hear of the others.)
after_host_loaded_preset :: (p: *Clap_Plugin, index: int) {
    for * slot, i: p.gui.slots {
        if !preset_sets(class.params[i]) continue;
        v := param_value(p.instance, i);
        atomic_store(*slot.value, (cast(*u64) *v).*);
        if atomic_load(*slot.open) {
            atomic_store(*slot.has_value, 1);
            mark_edit(p);
        }
    }
}

// The editor applied a preset: the host's preset browser follows.
editor_preset_chosen :: (data: *void, index: int) {
    p := cast(*Clap_Plugin) data;
    if p.host_preset_load && p.host_preset_load.loaded p.host_preset_load.loaded(p.host, xx C.clap_preset_discovery_location_kind.PLUGIN, null, preset_names[index]);
}
