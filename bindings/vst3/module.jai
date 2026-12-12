// VST3: Steinberg's plugin interface, from its C API (vst3_c_api.h, VST SDK 3.8.1). VST3 is a set of COM-style
// interfaces: an object is a pointer to a table of procedures, found through `queryInterface` by a 16-byte ID. This
// module gives the interfaces, structs and constants as Jai declarations under [Vst3], interface IDs in the right
// byte order for the platform, UTF-16 string helpers, and [Vst3_Methods], for writing an interface's procedures in
// Jai with a typed `this`.
//
// ```jai
// id := iid_of(Vst3.IPluginFactory);
// assert(tuid_to_text(id) == "7A4D811C52114A1FAED9D2EE0B43BF9F");
// assert(tuid_equal(id, Vst3.IPluginFactory_iid));
//
// name: Vst3.String128;
// write_utf16(name, "Gain");
// assert(read_utf16(name,, temp) == "Gain");
// ```
//
// There is nothing to link: the header holds only types and constants, so this module has no archive and allocates
// nothing of its own. Procedures that return text say where it comes from.
//
// The raw declarations are all in [Vst3], so `Vst3.IAudioProcessor` and `Vst3.kResultOk` are what the header calls
// `Steinberg_Vst_IAudioProcessor` and `Steinberg_kResultOk`, without the `Steinberg_` and `Steinberg_Vst_` prefixes.
// The same module is `#import "vst3/c"`. Enum members drop their enum's name: `Vst3.MediaTypes.kAudio`. Members of
// anonymous unions drop their struct's name: `event.noteOn`, `buffers.channelBuffers32`.

#import "Basic";

#scope_module
C :: #import,file "c/module.jai";
#scope_export

// Every declaration in vst3_c_api.h: interfaces (`Vst3.IComponent`, whose `lpVtbl` points to a `Vst3.IComponentVtbl`),
// structs, enums, constants and interface IDs (`Vst3.IComponent_iid`). Calling convention: every vtable entry is
// `#c_call`, which on Windows x64 is the same as the header's `__stdcall`.
Vst3 :: C;

// A 16-byte class or interface ID, as VST3 stores and compares it. The bytes' order depends on the platform: see
// [make_tuid].
Tuid :: C.TUID;

// The class string a host looks for in a factory's class list for an audio processor component (the SDK's
// `kVstAudioEffectClass`). Static.
VST3_AUDIO_EFFECT_CLASS :: "Audio Module Class";
// The class string for an edit controller (the SDK's `kVstComponentControllerClass`). Static.
VST3_COMPONENT_CONTROLLER_CLASS :: "Component Controller Class";

// ---- IDs ------------------------------------------------------------------------------------------------------------

// Makes an ID from its four 32-bit words, as the SDK's `SMTG_INLINE_UID` and `DECLARE_CLASS_IID` do. On Windows the
// bytes are in COM's GUID order, so the first word is stored little-endian; elsewhere all four are big-endian. The text
// form, [tuid_to_text], is the same everywhere. Usable in `#run`.
//
// ```jai
// id := make_tuid(0x00000000, 0x00000000, 0xC0000000, 0x00000046);
// assert(tuid_equal(id, Vst3.FUnknown_iid));
// ```
make_tuid :: (l1: u32, l2: u32, l3: u32, l4: u32) -> Tuid #no_context {
    return C.inline_uid(l1, l2, l3, l4);
} @UseResult

// The four 32-bit words an ID was made from by [make_tuid].
tuid_words :: (id: Tuid) -> [4] u32 #no_context {
    be :: (id: Tuid, at: int) -> u32 #no_context {
        return ((cast(u32) id[at]) << 24) | ((cast(u32) id[at + 1]) << 16) | ((cast(u32) id[at + 2]) << 8) | cast(u32) id[at + 3];
    }
    words: [4] u32;
    #if C.SMTG_COM_COMPATIBLE {
        words[0] = (cast(u32) id[0]) | ((cast(u32) id[1]) << 8) | ((cast(u32) id[2]) << 16) | ((cast(u32) id[3]) << 24);
        words[1] = ((cast(u32) id[5]) << 24) | ((cast(u32) id[4]) << 16) | ((cast(u32) id[7]) << 8) | cast(u32) id[6];
    } else {
        words[0] = be(id, 0);
        words[1] = be(id, 4);
    }
    words[2] = be(id, 8);
    words[3] = be(id, 12);
    return words;
} @UseResult

// The ID as 32 uppercase hex digits, its four words in order: the form the SDK's `FUID::toString` and moduleinfo.json
// use, the same on every platform. Temporary storage.
tuid_to_text :: (id: Tuid) -> string {
    words := tuid_words(id);
    return tprint("%1%2%3%4", hex8(words[0]), hex8(words[1]), hex8(words[2]), hex8(words[3]));
}

// Reads an ID written by [tuid_to_text]: 32 hex digits, either case. `ok` is false for anything else.
tuid_from_text :: (text: string) -> Tuid, ok: bool {
    if text.count != 32 return .{}, false;
    words: [4] u32;
    for i: 0..31 {
        c := text[i];
        digit: u32;
        if c >= #char "0" && c <= #char "9" digit = c - #char "0";
        else if c >= #char "a" && c <= #char "f" digit = c - #char "a" + 10;
        else if c >= #char "A" && c <= #char "F" digit = c - #char "A" + 10;
        else return .{}, false;
        words[i / 8] = (words[i / 8] << 4) | digit;
    }
    return make_tuid(words[0], words[1], words[2], words[3]), true;
}

// Whether two IDs are the same 16 bytes.
tuid_equal :: (a: Tuid, b: Tuid) -> bool #no_context {
    return memcmp(a.data, b.data, 16) == 0;
} @UseResult

// Whether the ID `a` points to equals `b`: the form `queryInterface` receives. False when `a` is null.
tuid_equal :: (a: *Tuid, b: Tuid) -> bool #no_context {
    return a != null && memcmp(a.data, b.data, 16) == 0;
} @UseResult

// Whether the 16 bytes at `a` equal `b`: the form `createInstance` receives its class and interface IDs in (`FIDString`,
// a `*u8`). False when `a` is null.
tuid_equal :: (a: *u8, b: Tuid) -> bool #no_context {
    return a != null && memcmp(a, b.data, 16) == 0;
} @UseResult

// The interface ID of an interface type, such as `iid_of(Vst3.IComponent)`: the header's `Steinberg_Vst_IComponent_iid`.
iid_of :: ($T: Type) -> Tuid #no_context
#modify {
    info := cast(*Type_Info) T;
    if info.type == .STRUCT {
        s := cast(*Type_Info_Struct) info;
        if s.members.count == 1 && s.members[0].name == "lpVtbl" return true;
    }
    return false, tprint("vst3.iid_of: % isn't a VST3 interface; pass one such as Vst3.IComponent", T);
} {
    #insert #run tprint("return C.%_iid;", (cast(*Type_Info_Struct) type_info(T)).name);
} @UseResult

// ---- Strings --------------------------------------------------------------------------------------------------------

// Writes UTF-8 `text` into a UTF-16 buffer such as a `Vst3.String128`, ending it with a zero and zeroing the rest.
// Text that doesn't fit is cut at a character boundary, leaving room for the zero, and `fitted` is false. Invalid
// UTF-8 is written as U+FFFD.
write_utf16 :: (dest: [] u16, text: string) -> fitted: bool #no_context {
    if dest.count == 0 return text.count == 0;
    at := 0;
    fitted := true;
    i := 0;
    while i < text.count {
        code, next := decode_utf8(text, i);
        units := ifx code >= 0x10000 then 2 else 1;
        if at + units > dest.count - 1 {
            fitted = false;
            break;
        }
        if units == 2 {
            v := code - 0x10000;
            dest[at] = cast(u16) (0xD800 + (v >> 10));
            dest[at + 1] = cast(u16) (0xDC00 + (v & 0x3FF));
        } else {
            dest[at] = cast(u16) code;
        }
        at += units;
        i = next;
    }
    for at..dest.count - 1 dest[it] = 0;
    return fitted;
}

// Reads UTF-16 from a buffer such as a `Vst3.String128`, up to its first zero or its end, as UTF-8. Unpaired
// surrogates become U+FFFD. The result comes from `context.allocator`.
read_utf16 :: (src: [] u16) -> string {
    count := 0;
    while count < src.count && src[count] != 0 count += 1;
    b: String_Builder;
    i := 0;
    while i < count {
        unit := cast(u32) src[i];
        code := unit;
        i += 1;
        if unit >= 0xD800 && unit <= 0xDBFF {
            if i < count && src[i] >= 0xDC00 && src[i] <= 0xDFFF {
                code = 0x10000 + ((unit - 0xD800) << 10) + (cast(u32) src[i] - 0xDC00);
                i += 1;
            } else {
                code = 0xFFFD;
            }
        } else if unit >= 0xDC00 && unit <= 0xDFFF {
            code = 0xFFFD;
        }
        append_utf8(*b, code);
    }
    return builder_to_string(*b);
}

// Reads a zero-terminated UTF-16 string, such as a `*Vst3.TChar` parameter, as UTF-8. Null reads as "". The result
// comes from `context.allocator`.
read_utf16 :: (src: *u16) -> string {
    if !src return copy_string("");
    count := 0;
    while src[count] != 0 count += 1;
    units: [] u16;
    units.data = src;
    units.count = count;
    return read_utf16(units);
}

// UTF-8 `text` as zero-terminated UTF-16, to pass where a `*Vst3.TChar` is wanted: `.data` is the pointer, and the zero
// follows the last unit but isn't counted. Invalid UTF-8 becomes U+FFFD. The result comes from `context.allocator`.
to_utf16 :: (text: string) -> [] u16 {
    units := 1;
    i := 0;
    while i < text.count {
        code, next := decode_utf8(text, i);
        units += ifx code >= 0x10000 then 2 else 1;
        i = next;
    }
    result := NewArray(units, u16, false);
    write_utf16(result, text);
    result.count -= 1;
    return result;
}

// Writes `text` into an 8-bit character buffer, such as `PClassInfo.name`, ending it with a zero and zeroing the rest.
// Text that doesn't fit is cut at a UTF-8 character boundary, leaving room for the zero, and `fitted` is false.
write_c_string :: (dest: [] u8, text: string) -> fitted: bool #no_context {
    if dest.count == 0 return text.count == 0;
    n := text.count;
    fitted := true;
    if n > dest.count - 1 {
        fitted = false;
        n = dest.count - 1;
        while n > 0 && (text[n] & 0xC0) == 0x80 n -= 1; // don't split a character
    }
    memcpy(dest.data, text.data, n);
    for n..dest.count - 1 dest[it] = 0;
    return fitted;
}

// The text in an 8-bit character buffer, such as `PClassInfo.name`, up to its first zero or its end. Borrowed: a view
// into `src`, valid while it is.
read_c_string :: (src: [] u8) -> string #no_context {
    result: string;
    result.data = src.data;
    while result.count < src.count && src[result.count] != 0 result.count += 1;
    return result;
} @UseResult

// ---- Implementing interfaces ----------------------------------------------------------------------------------------

// The procedures of the vtable `Vtbl`, in its order and with its C signatures, except that `this` is a `*This`
// instead of a `*void`. Fill every field with a procedure of that exact type, then make the vtable with [vtable]. The
// compiler checks each procedure against the header's signature.
//
// `This` is what the host's pointer points to: a struct that starts with the interface, such as
// `My_Factory :: struct { #as using iface: Vst3.IPluginFactory; refs: u32; }`, where `#as` lets a `*My_Factory`
// pass as the interface pointer. For an object with several interfaces, each interface's `this` points at that
// interface's field: use [owner_of] to get back to the object.
//
// ```jai
// Counter :: struct {
//     #as using iface: Vst3.FUnknown;
//     refs: u32;
// }
// methods: Vst3_Methods(Vst3.FUnknownVtbl, Counter);
// methods.queryInterface = (this: *Counter, iid: *Tuid, obj: **void) -> Vst3.tresult #c_call {
//     obj.* = null;
//     return Vst3.kNoInterface;
// };
// methods.addRef = (this: *Counter) -> u32 #c_call {
//     this.refs += 1;
//     return this.refs;
// };
// methods.release = (this: *Counter) -> u32 #c_call {
//     this.refs -= 1;
//     return this.refs;
// };
// table := vtable(methods);
//
// counter := Counter.{ refs = 1 };
// counter.lpVtbl = *table;
// unknown := cast(*Vst3.FUnknown) *counter;
// assert(unknown.lpVtbl.addRef(unknown) == 2);
// ```
Vst3_Methods :: struct(Vtbl: Type, This: Type) {
    #insert #run methods_declaration(Vtbl);
}

// The vtable for `methods`, which must all be set: it asserts if one is null. Keep the result alive as long as any
// object points to it, usually in a global.
vtable :: (methods: Vst3_Methods($V, $T)) -> V {
    #assert size_of(V) == size_of(type_of(methods));
    #insert #run -> string {
        b: String_Builder;
        for (cast(*Type_Info_Struct) type_info(V)).members
            print_to_builder(*b, "assert(methods.% != null, \"vst3.vtable: %.% isn't set\");\n", it.name, V, it.name);
        return builder_to_string(*b);
    };
    result: V = ---;
    memcpy(*result, *methods, size_of(V));
    return result;
}

// The `Outer` object whose field `field` is at `inner`: for an object with several interfaces, the object from an
// interface's `this`. `owner_of(this, My_Plugin, "processor")` for a `processor: Vst3.IAudioProcessor` field.
owner_of :: (inner: *$I, $Outer: Type, $field: string) -> *Outer #no_context {
    return cast(*Outer) ((cast(*u8) inner) - #run start_of(Outer, field, size_of(I)));
} @UseResult

#scope_file

// Where a member starts, also one that comes from a `using`. The official compiler has no offset_of.
start_of :: ($Outer: Type, $field: string, size: int) -> int {
    outer: Outer = ---;
    memset(*outer, 0, size_of(Outer));
    at: *u8;
    #insert -> string { return tprint("at = cast(*u8) *outer.%;", field); }
    start := at - cast(*u8) *outer;
    // A `using` of a pointer leads elsewhere.
    assert(start >= 0 && start + size <= size_of(Outer), "vst3.owner_of: %.% isn't in the object", Outer, field);
    return start;
}

hex8 :: (v: u32) -> string {
    DIGITS :: "0123456789ABCDEF";
    text := talloc_string(8);
    for 0..7 text[it] = DIGITS[(v >> (28 - 4 * it)) & 0xF];
    return text;
}

// Decodes the UTF-8 character at `i`; returns U+FFFD and moves one byte for an invalid one.
decode_utf8 :: (s: string, i: int) -> code: u32, next: int #no_context {
    c := cast(u32) s[i];
    if c < 0x80 return c, i + 1;
    need: int;
    code: u32;
    min: u32;
    if (c & 0xE0) == 0xC0 {
        need = 1;
        code = c & 0x1F;
        min = 0x80;
    } else if (c & 0xF0) == 0xE0 {
        need = 2;
        code = c & 0x0F;
        min = 0x800;
    } else if (c & 0xF8) == 0xF0 {
        need = 3;
        code = c & 0x07;
        min = 0x10000;
    } else return 0xFFFD, i + 1;
    if i + need >= s.count return 0xFFFD, i + 1;
    for 1..need {
        b := cast(u32) s[i + it];
        if (b & 0xC0) != 0x80 return 0xFFFD, i + 1;
        code = (code << 6) | (b & 0x3F);
    }
    if code < min || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF) return 0xFFFD, i + 1;
    return code, i + need + 1;
}

append_utf8 :: (b: *String_Builder, code: u32) {
    if code < 0x80 {
        append(b, cast(u8) code);
    } else if code < 0x800 {
        append(b, cast(u8) (0xC0 | (code >> 6)));
        append(b, cast(u8) (0x80 | (code & 0x3F)));
    } else if code < 0x10000 {
        append(b, cast(u8) (0xE0 | (code >> 12)));
        append(b, cast(u8) (0x80 | ((code >> 6) & 0x3F)));
        append(b, cast(u8) (0x80 | (code & 0x3F)));
    } else {
        append(b, cast(u8) (0xF0 | (code >> 18)));
        append(b, cast(u8) (0x80 | ((code >> 12) & 0x3F)));
        append(b, cast(u8) (0x80 | ((code >> 6) & 0x3F)));
        append(b, cast(u8) (0x80 | (code & 0x3F)));
    }
}

// The fields of Vst3_Methods(Vtbl, This): each of Vtbl's procedure types, with `this: *This` first.
methods_declaration :: (Vtbl: Type) -> string {
    info := cast(*Type_Info_Struct) Vtbl;
    b: String_Builder;
    for m: info.members {
        assert(m.type.type == .PROCEDURE, "vst3.Vst3_Methods: %.% isn't a procedure; pass a vtable type such as Vst3.IComponentVtbl", Vtbl, m.name);
        p := cast(*Type_Info_Procedure) m.type;
        print_to_builder(*b, "%: (this: *This", m.name);
        for a, i: p.argument_types if i > 0 {
            append(*b, ", ");
            print_type(*b, a);
        }
        append(*b, ")");
        if p.return_types.count {
            append(*b, " -> ");
            print_type(*b, p.return_types[0]);
        }
        append(*b, " #c_call;\n");
    }
    return builder_to_string(*b);
}

print_type :: (b: *String_Builder, t: *Type_Info) {
    if t.type == {
        case .POINTER;
            append(b, "*");
            print_type(b, (cast(*Type_Info_Pointer) t).pointer_to);
        case .VOID; append(b, "void");
        case .ARRAY;
            a := cast(*Type_Info_Array) t;
            print_to_builder(b, "[%] ", a.array_count);
            print_type(b, a.element_type);
        case .STRUCT; print_to_builder(b, "C.%", (cast(*Type_Info_Struct) t).name);
        case .ENUM; print_to_builder(b, "C.%", (cast(*Type_Info_Enum) t).name);
        // By hand: the official compiler has no cast from a Type_Info to its Type.
        case .INTEGER; print_to_builder(b, "%1%2", ifx (cast(*Type_Info_Integer) t).signed then "s" else "u", t.runtime_size * 8);
        case .FLOAT; print_to_builder(b, "float%", t.runtime_size * 8);
        case .BOOL; append(b, "bool");
        case; assert(false, "vst3: a method's signature has a type this can't write: %", t.type);
    }
}
