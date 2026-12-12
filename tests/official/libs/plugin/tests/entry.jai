// The entry points of the gain plugin's libraries, one library for each format, found with dlsym and called as a host in C would. This
// imports nothing of audio-plugin, so a failure here is the library's, and a success says nothing about the test host.
#import "Basic";
#import "Extensions/Testing";

#if OS == .LINUX  dl :: #system_library "libdl";
else              dl :: #system_library "libc";
dlopen  :: (path: *u8, mode: s32) -> *void #foreign dl;
dlsym   :: (handle: *void, name: *u8) -> *void #foreign dl;
dlerror :: () -> *u8 #foreign dl;

// The library in libraries/<format>/, loaded with RTLD_NOW, as hosts do.
open :: (t: *Test, format: string) -> *void {
    path := tprint("%../libraries/%/Gain.so", #filepath, format);
    handle := dlopen(temp_c_string(path), 2);
    if !handle {
        error := dlerror();
        print("dlopen: %\n", ifx error then to_string(error) else "no error text");  // it goes to .out/messages/
    }
    require(handle != null, "dlopen can't load the library");
    return handle;
}

// What CLAP's entry.h says, written out again.
Clap_Entry :: struct {
    major, minor, revision: u32;
    init: (path: *u8) -> bool #c_call;
    deinit: () #c_call;
    get_factory: (id: *u8) -> *void #c_call;
}
Clap_Factory :: struct {
    get_plugin_count: (factory: *Clap_Factory) -> u32 #c_call;
    get_plugin_descriptor: (factory: *Clap_Factory, index: u32) -> *Clap_Descriptor #c_call;
}
Clap_Descriptor :: struct {
    major, minor, revision: u32;
    id: *u8;
    name: *u8;
}

clap_entry_is_found_and_filled_in :: (t: *Test) {
    entry := cast(*Clap_Entry) dlsym(open(t, "clap"), "clap_entry".data);
    require(entry != null, "dlsym finds no clap_entry");
    expect_equal(entry.major, 1);
    expect_equal(entry.minor, 2);
    expect(entry.init != null, "init is null");
    expect(entry.deinit != null, "deinit is null");
    expect(entry.get_factory != null, "get_factory is null");
} @test

clap_entry_gives_the_plugin :: (t: *Test) {
    entry := cast(*Clap_Entry) dlsym(open(t, "clap"), "clap_entry".data);
    require(entry != null && entry.init != null && entry.get_factory != null && entry.deinit != null, "clap_entry isn't usable");
    require(entry.init("/nowhere/Gain.clap".data), "init says no");
    expect(entry.get_factory("no such factory".data) == null, "a factory nobody knows isn't null");
    factory := cast(*Clap_Factory) entry.get_factory("clap.plugin-factory".data);
    require(factory != null, "there's no plugin factory");
    expect_equal(factory.get_plugin_count(factory), 1);
    descriptor := factory.get_plugin_descriptor(factory, 0);
    require(descriptor != null, "there's no descriptor");
    expect_equal(to_string(descriptor.id), "org.jai-libs.audio-plugin.gain");
    expect_equal(to_string(descriptor.name), "Jai Gain");
    entry.deinit();
} @test

// The start of every VST3 interface, and IPluginFactory's fifth method.
Factory_Methods :: struct {
    query_interface: *void;
    add_ref: (this: *Vst3_Factory) -> u32 #c_call;
    release: (this: *Vst3_Factory) -> u32 #c_call;
    get_factory_info: *void;
    count_classes: (this: *Vst3_Factory) -> s32 #c_call;
}
Vst3_Factory :: struct { methods: *Factory_Methods; }

vst3_entry_points_work :: (t: *Test) {
    library := open(t, "vst3");
    module_entry := cast(#type (library: *void) -> bool #c_call) dlsym(library, "ModuleEntry".data);
    module_exit  := cast(#type () -> bool #c_call) dlsym(library, "ModuleExit".data);
    get_factory  := cast(#type () -> *Vst3_Factory #c_call) dlsym(library, "GetPluginFactory".data);
    require(module_entry != null && module_exit != null && get_factory != null, "an entry point is missing");
    expect(module_entry(library), "ModuleEntry says no");
    factory := get_factory();
    require(factory != null && factory.methods != null, "GetPluginFactory gives nothing");
    require(factory.methods.count_classes != null, "its methods aren't filled in");
    expect_equal(factory.methods.count_classes(factory), 1);
    factory.methods.release(factory);
    expect(module_exit(), "ModuleExit says no");
} @test

Lv2_Descriptor :: struct { uri: *u8; instantiate, connect_port, activate, run, deactivate, cleanup, extension_data: *void; }

lv2_entry_points_work :: (t: *Test) {
    library := open(t, "lv2");
    get    := cast(#type (index: u32) -> *Lv2_Descriptor #c_call) dlsym(library, "lv2_descriptor".data);
    get_ui := cast(#type (index: u32) -> *Lv2_Descriptor #c_call) dlsym(library, "lv2ui_descriptor".data);
    require(get != null && get_ui != null, "an entry point is missing");
    plugin := get(0);
    require(plugin != null, "lv2_descriptor(0) is null");
    expect_equal(to_string(plugin.uri), "urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.gain");
    expect(plugin.instantiate != null && plugin.run != null && plugin.extension_data != null, "its procedures aren't filled in");
    expect(get(1) == null, "there's a second plugin");
    expect(get_ui(0) != null, "lv2ui_descriptor(0) is null");
} @test
