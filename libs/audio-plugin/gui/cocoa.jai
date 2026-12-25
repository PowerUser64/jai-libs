// The Objective-C runtime and Core Graphics calls an editor needs on macOS, declared here. Messages go through
// objc_msgSend cast to each method's C type, as clang does.

objc_lib :: #system_library,link_always,no_dll "libobjc";   // also for the metadata in module assembly, which names NSObject
appkit :: #system_library,link_always,no_dll "AppKit";     // for NSView, NSTimer and NSGraphicsContext, reached by name
core_graphics :: #system_library "CoreGraphics";

NS_Point :: struct { x: float64; y: float64; }
NS_Size :: struct { width: float64; height: float64; }
NS_Rect :: struct { origin: NS_Point; size: NS_Size; }

// NSViewWidthSizable and NSViewHeightSizable: a view that grows and shrinks with the one it's in.
VIEW_SIZABLE :: 2 | 16;

objc_getClass :: (name: *u8) -> *void #foreign objc_lib;
objc_lookUpClass :: (name: *u8) -> *void #foreign objc_lib;
objc_allocateClassPair :: (superclass: *void, name: *u8, extra: u64) -> *void #foreign objc_lib;
objc_registerClassPair :: (cls: *void) #foreign objc_lib;
objc_getProtocol :: (name: *u8) -> *void #foreign objc_lib;
objc_allocateProtocol :: (name: *u8) -> *void #foreign objc_lib;
objc_registerProtocol :: (proto: *void) #foreign objc_lib;
protocol_addMethodDescription :: (proto: *void, sel: *void, types: *u8, required: s8, instance: s8) #foreign objc_lib;
class_addMethod :: (cls: *void, sel: *void, imp: *void, types: *u8) -> s8 #foreign objc_lib;
class_addIvar :: (cls: *void, name: *u8, size: u64, alignment: u8, types: *u8) -> s8 #foreign objc_lib;
class_addProtocol :: (cls: *void, proto: *void) -> s8 #foreign objc_lib;
class_conformsToProtocol :: (cls: *void, proto: *void) -> s8 #foreign objc_lib;
class_getInstanceVariable :: (cls: *void, name: *u8) -> *void #foreign objc_lib;
object_getIvar :: (obj: *void, ivar: *void) -> *void #foreign objc_lib;
object_setIvar :: (obj: *void, ivar: *void, value: *void) #foreign objc_lib;
object_getClass :: (obj: *void) -> *void #foreign objc_lib;
sel_registerName :: (name: *u8) -> *void #foreign objc_lib;
objc_msgSend :: () #foreign objc_lib;

CGColorSpaceCreateDeviceRGB :: () -> *void #foreign core_graphics;
CGColorSpaceRelease :: (cs: *void) #foreign core_graphics;
CGDataProviderCreateWithData :: (info: *void, data: *void, size: u64, release: *void) -> *void #foreign core_graphics;
CGDataProviderRelease :: (p: *void) #foreign core_graphics;
CGImageCreate :: (w: u64, h: u64, bits_per_component: u64, bits_per_pixel: u64, bytes_per_row: u64, space: *void, bitmap_info: u32, provider: *void, decode: *float64, interpolate: s8, intent: s32) -> *void #foreign core_graphics;
CGImageRelease :: (image: *void) #foreign core_graphics;
CGContextDrawImage :: (ctx: *void, rect: NS_Rect, image: *void) #foreign core_graphics;

// kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst: B, G, R, X in memory, which is a Canvas.
CANVAS_BITMAP_INFO :: (2 << 12) | 6;

sel :: (name: string) -> *void { return sel_registerName(temp_c_string(name)); }
cls :: (name: string) -> *void { return objc_getClass(temp_c_string(name)); }

// objc_msgSend as each shape of call: the receiver, the selector, then the method's arguments.
send :: (receiver: *void, selector: string) -> *void {
    f := cast(#type (r: *void, s: *void) -> *void #c_call) cast(*void) objc_msgSend;
    return f(receiver, sel(selector));
}
send :: (receiver: *void, selector: string, a: *void) -> *void {
    f := cast(#type (r: *void, s: *void, a: *void) -> *void #c_call) cast(*void) objc_msgSend;
    return f(receiver, sel(selector), a);
}
send_rect :: (receiver: *void, selector: string, r: NS_Rect) -> *void {
    f := cast(#type (r: *void, s: *void, a: NS_Rect) -> *void #c_call) cast(*void) objc_msgSend;
    return f(receiver, sel(selector), r);
}
// A message that gives back an NSRect, such as "frame". On x64 a struct of 32 bytes comes back through memory, from a call of its own.
send_for_rect :: (receiver: *void, selector: string) -> NS_Rect {
    #if CPU == .X64 {
        f := cast(#type (out: *NS_Rect, r: *void, s: *void) #c_call) cast(*void) objc_msgSend_stret;
        rect: NS_Rect;
        f(*rect, receiver, sel(selector));
        return rect;
    } else {
        f := cast(#type (r: *void, s: *void) -> NS_Rect #c_call) cast(*void) objc_msgSend;
        return f(receiver, sel(selector));
    }
}
objc_msgSend_stret :: () #foreign objc_lib;     // not there on arm64
send_bool :: (receiver: *void, selector: string, b: bool) {
    f := cast(#type (r: *void, s: *void, a: s8) #c_call) cast(*void) objc_msgSend;
    f(receiver, sel(selector), xx b);
}
send_s8 :: (receiver: *void, selector: string) -> s8 {
    f := cast(#type (r: *void, s: *void) -> s8 #c_call) cast(*void) objc_msgSend;
    return f(receiver, sel(selector));
}
send_f64 :: (receiver: *void, selector: string) -> float64 {
    f := cast(#type (r: *void, s: *void) -> float64 #c_call) cast(*void) objc_msgSend;
    return f(receiver, sel(selector));
}
send_point :: (receiver: *void, selector: string) -> NS_Point {
    f := cast(#type (r: *void, s: *void) -> NS_Point #c_call) cast(*void) objc_msgSend;
    return f(receiver, sel(selector));
}
send_convert_point :: (receiver: *void, p: NS_Point, from: *void) -> NS_Point {
    f := cast(#type (r: *void, s: *void, p: NS_Point, v: *void) -> NS_Point #c_call) cast(*void) objc_msgSend;
    return f(receiver, sel("convertPoint:fromView:"), p, from);
}
send_size :: (receiver: *void, selector: string, size: NS_Size) {
    f := cast(#type (r: *void, s: *void, a: NS_Size) #c_call) cast(*void) objc_msgSend;
    f(receiver, sel(selector), size);
}
scheduled_timer :: (interval: float64, target: *void, selector: string) -> *void {
    f := cast(#type (r: *void, s: *void, t: float64, target: *void, sel: *void, info: *void, repeats: s8) -> *void #c_call) cast(*void) objc_msgSend;
    return f(cls("NSTimer"), sel("scheduledTimerWithTimeInterval:target:selector:userInfo:repeats:"), interval, target, sel(selector), null, 1);
}
