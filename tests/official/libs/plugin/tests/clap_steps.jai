// What a CLAP host does with the gain plugin, one step further in each test, so that the first failure names the step. In round 10 the five tests
// of clap.jai that make an instance ended with no result, and nothing said where.
// Each test runs in a process of its own. Before each call its name goes to standard error with write(2), which keeps nothing back: after a crash,
// the last "step:" line is the call that didn't return. Like entry.jai, this imports nothing of audio-plugin, so the test host isn't in it.
//
//   only a fails                   the factory's create_plugin
//   a passes, b fails              the plugin's init
//   b passes, c fails              the plugin calling back into the host
//   all pass, and clap.jai doesn't the test host, or a program that holds audio-plugin too
//
// It loads plugins/Gain.clap, as clap.jai does. Both files are to run once with the library as the compiler links it, which exports hundreds of names, and
// once with build_plugin's, which exports the entry points only. The official compiler's programs let libraries see their names (-export-dynamic), so a
// program that holds audio-plugin could lend its own procedures to the first. Not shown: if clap.jai fails with the first and passes with the second, that's it.
#import "Basic";
#import "Extensions/Testing";

#if OS == .LINUX  dl :: #system_library "libdl";
else              dl :: #system_library "libc";
libc :: #system_library "libc";
dlopen  :: (path: *u8, mode: s32) -> *void #foreign dl;
dlsym   :: (handle: *void, name: *u8) -> *void #foreign dl;
dlerror :: () -> *u8 #foreign dl;
dlclose :: (handle: *void) -> s32 #foreign dl;
write_now :: (file: s32, data: *void, count: u64) -> s64 #foreign libc "write";

step :: (name: string) {
    line := tprint("step: %\n", name);
    write_now(2, line.data, cast(u64) line.count);
}

// What CLAP's headers say, written out again.
Entry :: struct {
    major, minor, revision: u32;
    init: (path: *u8) -> bool #c_call;
    deinit: () #c_call;
    get_factory: (id: *u8) -> *void #c_call;
}
Host :: struct {
    major, minor, revision: u32;
    data: *void;
    name, vendor, url, version: *u8;
    get_extension: (host: *Host, id: *u8) -> *void #c_call;
    request_restart: (host: *Host) #c_call;
    request_process: (host: *Host) #c_call;
    request_callback: (host: *Host) #c_call;
}
Plugin :: struct {
    descriptor: *void;
    data: *void;
    init: (plugin: *Plugin) -> bool #c_call;
    destroy: (plugin: *Plugin) #c_call;
    activate: (plugin: *Plugin, sample_rate: float64, min_frames: u32, max_frames: u32) -> bool #c_call;
    deactivate: (plugin: *Plugin) #c_call;
    start_processing: (plugin: *Plugin) -> bool #c_call;
    stop_processing: (plugin: *Plugin) #c_call;
    reset: (plugin: *Plugin) #c_call;
    process: (plugin: *Plugin, process: *void) -> s32 #c_call;
    get_extension: (plugin: *Plugin, id: *u8) -> *void #c_call;
    on_main_thread: (plugin: *Plugin) #c_call;
}
Factory :: struct {
    get_plugin_count: (factory: *Factory) -> u32 #c_call;
    get_plugin_descriptor: (factory: *Factory, index: u32) -> *void #c_call;
    create_plugin: (factory: *Factory, host: *Host, id: *u8) -> *Plugin #c_call;
}
Param_Info :: struct {
    id, flags: u32;
    cookie: *void;
    name: [256] u8;
    module: [1024] u8;
    min_value, max_value, default_value: float64;
}
Params :: struct {
    count: (plugin: *Plugin) -> u32 #c_call;
    get_info: (plugin: *Plugin, index: u32, info: *Param_Info) -> bool #c_call;
}
Port_Info :: struct {
    id: u32;
    name: [256] u8;
    flags, channel_count: u32;
    port_type: *u8;
    in_place_pair: u32;
}
Ports :: struct {
    count: (plugin: *Plugin, is_input: bool) -> u32 #c_call;
    get: (plugin: *Plugin, index: u32, is_input: bool, info: *Port_Info) -> bool #c_call;
}

// Global, since the plugin keeps a pointer to the host.
host: Host;
library: *void;
entry: *Entry;
asked: s32;     // how often the plugin called the host's get_extension

no_extension :: (host: *Host, id: *u8) -> *void #c_call { asked += 1; return null; }

// Loads the library and makes a plugin, without its init. `callback` is whether the host has a get_extension.
create :: (callback: bool) -> *Plugin {
    host.major = 1; host.minor = 2;
    host.name = "steps".data; host.vendor = "jai-libs".data; host.url = "".data; host.version = "1".data;
    if callback host.get_extension = no_extension;
    host.request_restart  = (host: *Host) #c_call {};
    host.request_process  = (host: *Host) #c_call {};
    host.request_callback = (host: *Host) #c_call {};

    path := temp_c_string(tprint("%../plugins/Gain.clap", #filepath));
    step("dlopen");
    library = dlopen(path, 2);
    if !library { error := dlerror(); if error step(tprint("dlopen says %", to_string(error))); }
    require(library != null, "dlopen can't load the library");
    step("dlsym");
    entry = cast(*Entry) dlsym(library, "clap_entry".data);
    require(entry != null, "there's no clap_entry");
    step("clap_entry.init");
    require(entry.init(path), "clap_entry.init says no");
    step("clap_entry.get_factory");
    factory := cast(*Factory) entry.get_factory("clap.plugin-factory".data);
    require(factory != null, "there's no plugin factory");
    step("factory.create_plugin");
    plugin := factory.create_plugin(factory, *host, "org.jai-libs.audio-plugin.gain".data);
    require(plugin != null, "create_plugin gives nothing");
    return plugin;
}

create_and_init :: (callback := true) -> *Plugin {
    plugin := create(callback);
    step(ifx callback then "plugin.init, the host has a get_extension" else "plugin.init, the host has no get_extension");
    require(plugin.init(plugin), "init says no");
    return plugin;
}

look_at_extensions :: (plugin: *Plugin) {
    step("plugin.get_extension clap.params");
    params := cast(*Params) plugin.get_extension(plugin, "clap.params".data);
    step("plugin.get_extension clap.state");
    expect(plugin.get_extension(plugin, "clap.state".data) != null, "there's no clap.state");
    step("plugin.get_extension clap.audio-ports");
    ports := cast(*Ports) plugin.get_extension(plugin, "clap.audio-ports".data);
    step("plugin.get_extension clap.note-ports");
    expect(plugin.get_extension(plugin, "clap.note-ports".data) == null, "a gain has note ports");
    require(params != null && ports != null, "an extension is missing");
    step("params.count");
    require(params.count(plugin) == 1, "there isn't one parameter");
    info: Param_Info;
    step("params.get_info");
    require(params.get_info(plugin, 0, *info), "get_info says no");
    expect_equal(to_string(info.name.data), "Gain");
    expect_equal(info.min_value, -60.0);
    expect_equal(info.max_value, 24.0);
    for is_input: bool.[true, false] {
        step("audio_ports.count");
        require(ports.count(plugin, is_input) == 1, "there isn't one port");
        port: Port_Info;
        step("audio_ports.get");
        require(ports.get(plugin, 0, is_input, *port), "get says no");
        expect_equal(port.channel_count, 2);
    }
}

start :: (plugin: *Plugin) {
    step("plugin.activate");
    require(plugin.activate(plugin, 48000, 1, 512), "activate says no");
    step("plugin.start_processing");
    require(plugin.start_processing(plugin), "start_processing says no");
}

stop_and_destroy :: (plugin: *Plugin) {
    step("plugin.stop_processing");
    plugin.stop_processing(plugin);
    step("plugin.deactivate");
    plugin.deactivate(plugin);
    step("plugin.destroy");
    plugin.destroy(plugin);
    step("clap_entry.deinit");
    entry.deinit();
}

a_create_plugin :: (t: *Test) {
    create(true);
    step("done");
} @test

b_init_without_calling_back :: (t: *Test) {
    create_and_init(false);
    expect_equal(asked, 0);
    step("done");
} @test

c_init_calls_back :: (t: *Test) {
    create_and_init();
    expect(asked > 0, "init never asked the host for an extension");
    step("done");
} @test

d_extensions :: (t: *Test) {
    look_at_extensions(create_and_init());
    step("done");
} @test

e_activate_and_start :: (t: *Test) {
    plugin := create_and_init();
    look_at_extensions(plugin);
    start(plugin);
    step("done");
} @test

f_stop_and_destroy :: (t: *Test) {
    plugin := create_and_init();
    look_at_extensions(plugin);
    start(plugin);
    stop_and_destroy(plugin);
    step("done");
} @test

g_close_the_library :: (t: *Test) {
    plugin := create_and_init();
    look_at_extensions(plugin);
    start(plugin);
    stop_and_destroy(plugin);
    step("dlclose");
    expect_equal(dlclose(library), 0);
    step("done");
} @test
