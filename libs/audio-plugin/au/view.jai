// The Audio Unit's editor: kAudioUnitProperty_CocoaUI names this bundle and an Objective-C class conforming to
// AUCocoaUIBase, which the host creates to ask for an NSView. The class is Objective-C metadata written as module
// assembly into the plugin's image (see view_factory_asm); its uiViewForAudioUnit:withSize: finds this library's
// Au_Plugin through a private property and gives back the editor's view, which the host owns from then on.
//
// Edits go to the core at once, and to the host's listeners through AUParameterSet (the value) and
// AUEventListenerNotify (the begin and end of the gesture), as Apple's AUBase-based editors do.

#scope_export

// A property only this library's own code asks for: the Au_Plugin behind an AudioUnit, from the view factory.
PRIVATE_PROPERTY_PLUGIN :: 64000;

// Fills in the CocoaUI property: this bundle's location and the view factory class's name, both retained for the host.
cocoa_view_info :: (info: *C.AudioUnitCocoaViewInfo) -> bool {
    path := bundle_path();
    if !path return false;
    info.mCocoaAUViewBundleLocation = C.CFURLCreateFromFileSystemRepresentation(null, path.data, path.count, 1);
    // The .component's own copy of the class: build_plugin renamed it there (see build/module.jai).
    name := copy_string(view_factory_class_name(class.info),, temp);
    name[16] = #char "C";
    info.mCocoaAUViewClass[0] = cf_string(name);
    return info.mCocoaAUViewBundleLocation != null;
}

// The view factory's class name, unique to the plugin: hosts look it up by name, and two plugins with one name would
// share one class. Temporary.
view_factory_class_name :: (info: Plugin_Info) -> string {
    codes := au_codes(info);
    hash: u32 = 2166136261;
    for 0..info.id.count - 1 { hash ^= info.id[it]; hash *= 16777619; }
    return tprint("JaiAUViewFactory_%1%2_%3", codes.manufacturer, codes.subtype, formatInt(hash, base = 16, minimum_digits = 8));
}

// The view factory class as Objective-C metadata in this image, which the runtime registers when it loads it: an
// NSObject subclass conforming to AUCocoaUIBase, with interfaceVersion and uiViewForAudioUnit:withSize:, whose
// implementations are the two exported procedures `version_imp` and `view_imp`. A class made at run time would
// do, except that NSBundle's classNamed:, which hosts use to find it, only finds classes from the bundle's own image.
// This is what clang emits for an @implementation, written out for Mach-O on arm64 and x86_64. Runs at compile time.
view_factory_asm :: (info: Plugin_Info, version_imp: string, view_imp: string) -> string {
    name := view_factory_class_name(info);
    return tprint(#string ASM
	.section	__TEXT,__objc_classname,cstring_literals
L_jai_class_name:
	.asciz	"%1"
L_jai_protocol_name:
	.asciz	"AUCocoaUIBase"
	.section	__TEXT,__objc_methname,cstring_literals
L_jai_sel_version:
	.asciz	"interfaceVersion"
L_jai_sel_view:
	.asciz	"uiViewForAudioUnit:withSize:"
	.section	__TEXT,__objc_methtype,cstring_literals
L_jai_type_version:
	.asciz	"I16@0:8"
L_jai_type_view:
	.asciz	"@40@0:8^{ComponentInstanceRecord=}16{CGSize=dd}24"

	.section	__DATA,__objc_const
	.p2align	3
l_jai_protocol_methods:
	.long	24
	.long	2
	.quad	L_jai_sel_version
	.quad	L_jai_type_version
	.quad	0
	.quad	L_jai_sel_view
	.quad	L_jai_type_view
	.quad	0
l_jai_protocol_extended_types:
	.quad	L_jai_type_version
	.quad	L_jai_type_view

	.section	__DATA,__data
	.p2align	3
l_jai_protocol:
	.quad	0
	.quad	L_jai_protocol_name
	.quad	0
	.quad	l_jai_protocol_methods
	.quad	0
	.quad	0
	.quad	0
	.quad	0
	.long	96
	.long	0
	.quad	l_jai_protocol_extended_types
	.quad	0
	.quad	0

	.section	__DATA,__objc_protolist,coalesced,no_dead_strip
	.p2align	3
l_jai_protocol_label:
	.quad	l_jai_protocol

	.section	__DATA,__objc_const
	.p2align	3
l_jai_class_protocols:
	.quad	1
	.quad	l_jai_protocol
	.quad	0
l_jai_metaclass_ro:
	.long	1
	.long	40
	.long	40
	.long	0
	.quad	0
	.quad	L_jai_class_name
	.quad	0
	.quad	l_jai_class_protocols
	.quad	0
	.quad	0
	.quad	0
l_jai_methods:
	.long	24
	.long	2
	.quad	L_jai_sel_version
	.quad	L_jai_type_version
	.quad	_%2
	.quad	L_jai_sel_view
	.quad	L_jai_type_view
	.quad	_%3
l_jai_class_ro:
	.long	0
	.long	8
	.long	8
	.long	0
	.quad	0
	.quad	L_jai_class_name
	.quad	l_jai_methods
	.quad	l_jai_class_protocols
	.quad	0
	.quad	0
	.quad	0

	.section	__DATA,__objc_data
	.p2align	3
l_jai_metaclass:
	.quad	_OBJC_METACLASS_$_NSObject
	.quad	_OBJC_METACLASS_$_NSObject
	.quad	__objc_empty_cache
	.quad	0
	.quad	l_jai_metaclass_ro
l_jai_class:
	.quad	l_jai_metaclass
	.quad	_OBJC_CLASS_$_NSObject
	.quad	__objc_empty_cache
	.quad	0
	.quad	l_jai_class_ro

	.section	__DATA,__objc_classlist,regular,no_dead_strip
	.p2align	3
l_jai_classlist:
	.quad	l_jai_class

	.section	__DATA,__objc_imageinfo,regular,no_dead_strip
L_jai_image_info:
	.long	0
	.long	64
	.text
ASM, name, version_imp, view_imp);
}

// The same class as an object file for the linker, or "" if it couldn't be made, having reported an error. `cc` assembles it,
// which is there wherever a Mac can link at all. For the official compiler: it has run nowhere yet. Runs at compile time.
view_factory_object :: (info: Plugin_Info, version_imp: string, view_imp: string) -> string {
    Process :: #import "Process";
    o := get_build_options();
    dir := ifx o.intermediate_path then o.intermediate_path else o.output_path;
    source := tprint("%/au_view_factory.s", dir);
    object := tprint("%/au_view_factory.o", dir);
    if !write_entire_file(source, view_factory_asm(info, version_imp, view_imp)) {
        compiler_report(tprint("audio-plugin: couldn't write %", source));
        return "";
    }
    #if CPU == .ARM64 arch :: "arm64"; else arch :: "x86_64";
    result, out, err := Process.run_command("cc", "-c", "-arch", arch, "-o", object, source, capture_and_return_output = true);
    if result.type == .EXITED && result.exit_code == 0 return object;
    compiler_report(tprint("audio-plugin: cc couldn't assemble the Audio Unit's view factory (it comes with Xcode's command line tools):\n%\n%", out, err));
    return "";
}

// interfaceVersion, the IMP the class above names.
factory_interface_version :: (self: *void, _cmd: *void) -> u32 #c_call { return 0; }

// uiViewForAudioUnit:withSize:, the IMP the class above names: the editor's view for this library's Au_Plugin, found
// through the private property, autoreleased, as Cocoa's rules say.
factory_view :: (self: *void, _cmd: *void, unit: C.AudioUnit, size: NS_Size) -> *void #c_call {
    plugin: *Au_Plugin;
    bytes: u32 = size_of(*void);
    if C.AudioUnitGetProperty(unit, PRIVATE_PROPERTY_PLUGIN, C.kAudioUnitScope_Global, 0, *plugin, *bytes) != C.noErr || !plugin return null;
    view: *void;
    with_main_context(#code {
        e := create_editor(plugin.instance, .{plugin, editor_begin, editor_perform, editor_end, editor_value});
        e.ui.preset_chosen = editor_preset_chosen;
        view = make_detached_view(e);
        if !view destroy_editor(e);
        else send(view, "autorelease");
    });
    return view;
}

#scope_file

Dl_Info :: struct { dli_fname: *u8; dli_fbase: *void; dli_sname: *u8; dli_saddr: *void; }
dladdr :: (address: *void, info: *Dl_Info) -> s32 #foreign libc;
libc :: #system_library "libc";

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

// The editor applied a factory preset: the host's PresentPreset follows, as its listeners hear.
editor_preset_chosen :: (data: *void, index: int) {
    p := cast(*Au_Plugin) data;
    make_factory_presets();
    remember_preset(p, cast(s32) index, factory_presets[index].presetName);
    property_changed(p, C.kAudioUnitProperty_PresentPreset, C.kAudioUnitScope_Global, 0);
}

#scope_module

// Tells the host's parameter listeners that this parameter has a new value it didn't set.
notify_value_changed :: (p: *Au_Plugin, index: int) {
    notify(p, index, C.kAudioUnitEvent_ParameterValueChange);
}
