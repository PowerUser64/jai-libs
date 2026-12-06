// The Audio Unit's editor: kAudioUnitProperty_CocoaUI names this bundle and an Objective-C class conforming to
// AUCocoaUIBase, which the host creates to ask for an NSView. The class is made at run time through the Objective-C
// runtime, named after this library's address; its uiViewForAudioUnit:withSize: finds this library's Au_Plugin
// through a private property and gives back the editor's view, which the host owns from then on.
//
// Edits go to the core at once, and to the host's listeners through AUParameterSet (the value) and
// AUEventListenerNotify (the begin and end of the gesture), as Apple's AUBase-based editors do.

// A property only this library's own code asks for: the Au_Plugin behind an AudioUnit, from the view factory.
PRIVATE_PROPERTY_PLUGIN :: 64000;

// Fills in the CocoaUI property: this bundle's location and the factory class's name, both retained for the host.
cocoa_view_info :: (info: *C.AudioUnitCocoaViewInfo) -> bool {
    if !make_factory_class() return false;
    path := bundle_path();
    if !path return false;
    info.mCocoaAUViewBundleLocation = C.CFURLCreateFromFileSystemRepresentation(null, path.data, path.count, 1);
    info.mCocoaAUViewClass[0] = cf_string(factory_class_name);
    return info.mCocoaAUViewBundleLocation != null;
}

#scope_file

factory_class: *void;
factory_class_name: string;

Dl_Info :: struct { dli_fname: *u8; dli_fbase: *void; dli_sname: *u8; dli_saddr: *void; }
dladdr :: (address: *void, info: *Dl_Info) -> s32 #foreign libc;
libc :: #system_library "c";

// The .component bundle this library was loaded from: three levels above its executable, Contents/MacOS/<name>.
bundle_path :: () -> string {
    info: Dl_Info;
    if !dladdr(cast(*void) bundle_path, *info) || !info.dli_fname return "";
    path := copy_string(to_string(info.dli_fname),, temp);
    for 1..3 {
        slash := find_index_from_right(path, "/");
        if slash <= 0 return "";
        path.count = slash;
    }
    return path;
}

make_factory_class :: () -> bool {
    if factory_class return true;
    factory_class_name = sprint("JaiAudioPluginAUViewFactory_%", formatInt(cast(u64) cast(*void) make_factory_class, base = 16),, plugin_heap());
    c := objc_allocateClassPair(cls("NSObject"), temp_c_string(factory_class_name), 0);
    if !c {
        factory_class = objc_lookUpClass(temp_c_string(factory_class_name));
        return factory_class != null;
    }
    // AUCocoaUIBase, from CoreAudioKit; made here if nothing has loaded it yet, with the same two methods.
    protocol := objc_getProtocol("AUCocoaUIBase");
    if !protocol {
        protocol = objc_allocateProtocol("AUCocoaUIBase");
        if protocol {
            protocol_addMethodDescription(protocol, sel("interfaceVersion"), "I@:", 1, 1);
            protocol_addMethodDescription(protocol, sel("uiViewForAudioUnit:withSize:"), "@@:^{ComponentInstanceRecord=}{CGSize=dd}", 1, 1);
            objc_registerProtocol(protocol);
        }
    }
    if protocol class_addProtocol(c, protocol);
    class_addMethod(c, sel("interfaceVersion"), cast(*void) factory_interface_version, "I@:");
    class_addMethod(c, sel("uiViewForAudioUnit:withSize:"), cast(*void) factory_view, "@@:^{ComponentInstanceRecord=}{CGSize=dd}");
    objc_registerClassPair(c);
    factory_class = c;
    return true;
}

factory_interface_version :: (self: *void, _cmd: *void) -> u32 #c_call { return 0; }

factory_view :: (self: *void, _cmd: *void, unit: C.AudioUnit, size: NS_Size) -> *void #c_call {
    plugin: *Au_Plugin;
    bytes: u32 = size_of(*void);
    if C.AudioUnitGetProperty(unit, PRIVATE_PROPERTY_PLUGIN, C.kAudioUnitScope_Global, 0, *plugin, *bytes) != C.noErr || !plugin return null;
    view: *void;
    with_main_context(#code {
        e := create_editor(plugin.instance, .{plugin, editor_begin, editor_perform, editor_end, editor_value});
        view = make_detached_view(e);
        if !view destroy_editor(e);
        else send(view, "autorelease");     // the host retains what it keeps, as Cocoa's rules say
    });
    return view;
}

parameter :: (p: *Au_Plugin, index: int) -> C.AudioUnitParameter {
    return .{p.component, class.params[index].id, C.kAudioUnitScope_Global, 0};
}

notify :: (p: *Au_Plugin, index: int, type: u32) {
    e: C.AudioUnitEvent;
    e.mEventType = type;
    e.mArgument.mParameter = parameter(p, index);
    C.AUEventListenerNotify(null, null, *e);
}

editor_value :: (data: *void, index: int) -> float64 {
    return param_value((cast(*Au_Plugin) data).instance, index);
}

editor_begin :: (data: *void, index: int) {
    notify(cast(*Au_Plugin) data, index, C.kAudioUnitEvent_BeginParameterChangeGesture);
}

editor_perform :: (data: *void, index: int, value: float64) {
    p := cast(*Au_Plugin) data;
    request_param(p.instance, index, value);
    param := parameter(p, index);
    C.AUParameterSet(null, null, *param, cast(float32) param_value(p.instance, index), 0);
}

editor_end :: (data: *void, index: int) {
    notify(cast(*Au_Plugin) data, index, C.kAudioUnitEvent_EndParameterChangeGesture);
}
