// A plugin factory written in Jai, queried the way a host queries one: through its C vtable only.
//
// A real plugin exports GetPluginFactory from a shared library, and its classes are an audio processor component and
// an edit controller. Here the factory lists one small class, whose objects implement only FUnknown, and the "host"
// is main, in the same program.
//
//   jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && examples/hello.bin
#import "Basic";
#import "vst3";

// ---- The plugin side ------------------------------------------------------------------------------------------------

COUNTER_CID :: #run make_tuid(0x6A61692D, 0x6C696273, 0x00000000, 0x00000001);

// One static factory. Hosts addRef and release it like any object; there is only ever this one.
Factory :: struct {
    #as using iface: Vst3.IPluginFactory;
}

// What createInstance makes: an object with a count, freed by its last release.
Counter :: struct {
    #as using unknown: Vst3.FUnknown;
    refs: u32 = 1;
}

factory: Factory;
factory_vtable: Vst3.IPluginFactoryVtbl;
counter_vtable: Vst3.FUnknownVtbl;

GetPluginFactory :: () -> *Vst3.IPluginFactory #c_call {
    if !factory_vtable.queryInterface {
        push_context {
            factory_vtable = vtable(factory_methods());
            counter_vtable = vtable(counter_methods());
        }
        factory.lpVtbl = *factory_vtable;
    }
    return *factory;
}

factory_methods :: () -> Vst3_Methods(Vst3.IPluginFactoryVtbl, Factory) {
    m: Vst3_Methods(Vst3.IPluginFactoryVtbl, Factory);
    m.queryInterface = (this: *Factory, iid: *Tuid, obj: **void) -> Vst3.tresult #c_call {
        if !obj return Vst3.kInvalidArgument;
        if tuid_equal(iid, Vst3.FUnknown_iid) || tuid_equal(iid, Vst3.IPluginFactory_iid) {
            obj.* = this;
            return Vst3.kResultOk;
        }
        obj.* = null;
        return Vst3.kNoInterface;
    };
    m.addRef = (this: *Factory) -> u32 #c_call {
        return 1;
    };
    m.release = (this: *Factory) -> u32 #c_call {
        return 1;
    };
    m.getFactoryInfo = (this: *Factory, info: *Vst3.PFactoryInfo) -> Vst3.tresult #c_call {
        write_c_string(info.vendor, "jai-libs example");
        write_c_string(info.url, "https://github.com/PowerUser64/jai-libs");
        write_c_string(info.email, "");
        info.flags = cast(s32) Vst3.PFactoryInfo_FactoryFlags.kUnicode;
        return Vst3.kResultOk;
    };
    m.countClasses = (this: *Factory) -> s32 #c_call {
        return 1;
    };
    m.getClassInfo = (this: *Factory, index: s32, info: *Vst3.PClassInfo) -> Vst3.tresult #c_call {
        if index != 0 return Vst3.kInvalidArgument;
        info.cid = COUNTER_CID;
        info.cardinality = cast(s32) Vst3.PClassInfo_ClassCardinality.kManyInstances;
        write_c_string(info.category, "Example Class");
        write_c_string(info.name, "Counter");
        return Vst3.kResultOk;
    };
    m.createInstance = (this: *Factory, cid: *u8, iid: *u8, obj: **void) -> Vst3.tresult #c_call {
        if !obj return Vst3.kInvalidArgument;
        obj.* = null;
        if !tuid_equal(cid, COUNTER_CID) return Vst3.kNoInterface;
        if !tuid_equal(iid, Vst3.FUnknown_iid) return Vst3.kNoInterface;
        push_context {
            counter := New(Counter);
            counter.lpVtbl = *counter_vtable;
            obj.* = counter;
        }
        return Vst3.kResultOk;
    };
    return m;
}

counter_methods :: () -> Vst3_Methods(Vst3.FUnknownVtbl, Counter) {
    m: Vst3_Methods(Vst3.FUnknownVtbl, Counter);
    m.queryInterface = (this: *Counter, iid: *Tuid, obj: **void) -> Vst3.tresult #c_call {
        if !obj return Vst3.kInvalidArgument;
        if tuid_equal(iid, Vst3.FUnknown_iid) {
            this.refs += 1;
            obj.* = this;
            return Vst3.kResultOk;
        }
        obj.* = null;
        return Vst3.kNoInterface;
    };
    m.addRef = (this: *Counter) -> u32 #c_call {
        this.refs += 1;
        return this.refs;
    };
    m.release = (this: *Counter) -> u32 #c_call {
        this.refs -= 1;
        refs := this.refs;
        if refs == 0 push_context {
            free(this);
        }
        return refs;
    };
    return m;
}

// ---- The host side --------------------------------------------------------------------------------------------------

main :: () {
    f := GetPluginFactory();

    info: Vst3.PFactoryInfo;
    assert(f.lpVtbl.getFactoryInfo(f, *info) == Vst3.kResultOk);
    print("factory by \"%\" (%)\n", read_c_string(info.vendor), read_c_string(info.url));

    // The factory answers for FUnknown and IPluginFactory, and not for a newer factory interface.
    unknown: *void;
    assert(f.lpVtbl.queryInterface(f, *Vst3.FUnknown_iid, *unknown) == Vst3.kResultOk && unknown == f);
    factory3: *void;
    assert(f.lpVtbl.queryInterface(f, *Vst3.IPluginFactory3_iid, *factory3) == Vst3.kNoInterface && factory3 == null);

    count := f.lpVtbl.countClasses(f);
    print("% class%\n", count, ifx count == 1 then "" else "es");
    class: Vst3.PClassInfo;
    for 0..count - 1 {
        assert(f.lpVtbl.getClassInfo(f, cast(s32) it, *class) == Vst3.kResultOk);
        print("  %: \"%\", category \"%\", cid %\n", it, read_c_string(class.name), read_c_string(class.category), tuid_to_text(class.cid));
    }
    assert(count == 1 && read_c_string(class.name) == "Counter");
    assert(tuid_to_text(class.cid) == "6A61692D6C6962730000000000000001");

    // Make one, take a second reference by querying, and release both.
    obj: *void;
    assert(f.lpVtbl.createInstance(f, class.cid.data, Vst3.FUnknown_iid.data, *obj) == Vst3.kResultOk);
    counter := cast(*Vst3.FUnknown) obj;
    again: *void;
    assert(counter.lpVtbl.queryInterface(counter, *Vst3.FUnknown_iid, *again) == Vst3.kResultOk && again == obj);
    assert(counter.lpVtbl.release(counter) == 1);
    assert(counter.lpVtbl.release(counter) == 0);
    print("created a Counter, queried it, and released it\n");

    // Asking for an interface the class doesn't have, or a class the factory doesn't have.
    assert(f.lpVtbl.createInstance(f, class.cid.data, Vst3.IComponent_iid.data, *obj) == Vst3.kNoInterface && obj == null);
    assert(f.lpVtbl.createInstance(f, Vst3.IComponent_iid.data, Vst3.FUnknown_iid.data, *obj) == Vst3.kNoInterface);
    print("refused IComponent and an unknown class, as it should\n");
}
