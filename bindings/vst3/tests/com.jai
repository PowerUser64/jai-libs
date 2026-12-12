// An object written in Jai with Vst3_Methods, called only through its C vtables, held to COM's rules for
// queryInterface, addRef and release.
#import "Basic";
#import "Extensions/Testing";
#import "vst3";

// Two interfaces, so two vtable pointers: `base` is also the object's FUnknown identity.
Two_Faced :: struct {
    base: Vst3.IPluginBase;
    connection: Vst3.IConnectionPoint;
    refs: u32 = 1;
    destroyed: *bool;
    initialized_with: *Vst3.FUnknown;
    allocator: Allocator; // release runs without a context, so it frees under the allocator New used
}

base_methods: Vst3_Methods(Vst3.IPluginBaseVtbl, Vst3.IPluginBase);
connection_methods: Vst3_Methods(Vst3.IConnectionPointVtbl, Vst3.IConnectionPoint);
base_vtable: Vst3.IPluginBaseVtbl;
connection_vtable: Vst3.IConnectionPointVtbl;

// The one queryInterface both faces share, as COM requires.
query :: (o: *Two_Faced, iid: *Tuid, obj: **void) -> Vst3.tresult #c_call {
    if !obj return Vst3.kInvalidArgument;
    if tuid_equal(iid, Vst3.FUnknown_iid) || tuid_equal(iid, Vst3.IPluginBase_iid) obj.* = *o.base;
    else if tuid_equal(iid, Vst3.IConnectionPoint_iid) obj.* = *o.connection;
    else {
        obj.* = null;
        return Vst3.kNoInterface;
    }
    o.refs += 1;
    return Vst3.kResultOk;
}

add_ref :: (o: *Two_Faced) -> u32 #c_call {
    o.refs += 1;
    return o.refs;
}

release :: (o: *Two_Faced) -> u32 #c_call {
    o.refs -= 1;
    refs := o.refs;
    if refs == 0 {
        o.destroyed.* = true;
        new_context: #Context;
        push_context new_context {
            a := o.allocator;
            free(o,, a);
        }
    }
    return refs;
}

setup :: () {
    if base_vtable.queryInterface return;
    base_methods.queryInterface = (this: *Vst3.IPluginBase, iid: *Tuid, obj: **void) -> Vst3.tresult #c_call {
        return query(owner_of(this, Two_Faced, "base"), iid, obj);
    };
    base_methods.addRef = (this: *Vst3.IPluginBase) -> u32 #c_call {
        return add_ref(owner_of(this, Two_Faced, "base"));
    };
    base_methods.release = (this: *Vst3.IPluginBase) -> u32 #c_call {
        return release(owner_of(this, Two_Faced, "base"));
    };
    base_methods.initialize = (this: *Vst3.IPluginBase, context_: *Vst3.FUnknown) -> Vst3.tresult #c_call {
        owner_of(this, Two_Faced, "base").initialized_with = context_;
        return Vst3.kResultOk;
    };
    base_methods.terminate = (this: *Vst3.IPluginBase) -> Vst3.tresult #c_call {
        return Vst3.kResultOk;
    };
    base_vtable = vtable(base_methods);

    connection_methods.queryInterface = (this: *Vst3.IConnectionPoint, iid: *Tuid, obj: **void) -> Vst3.tresult #c_call {
        return query(owner_of(this, Two_Faced, "connection"), iid, obj);
    };
    connection_methods.addRef = (this: *Vst3.IConnectionPoint) -> u32 #c_call {
        return add_ref(owner_of(this, Two_Faced, "connection"));
    };
    connection_methods.release = (this: *Vst3.IConnectionPoint) -> u32 #c_call {
        return release(owner_of(this, Two_Faced, "connection"));
    };
    connection_methods.connect = (this: *Vst3.IConnectionPoint, other: *Vst3.IConnectionPoint) -> Vst3.tresult #c_call {
        return Vst3.kResultTrue;
    };
    connection_methods.disconnect = (this: *Vst3.IConnectionPoint, other: *Vst3.IConnectionPoint) -> Vst3.tresult #c_call {
        return Vst3.kResultTrue;
    };
    connection_methods.notify = (this: *Vst3.IConnectionPoint, message: *Vst3.IMessage) -> Vst3.tresult #c_call {
        return Vst3.kNotImplemented;
    };
    connection_vtable = vtable(connection_methods);
}

// What a host holds: an FUnknown pointer, and nothing else about the object.
make_object :: (destroyed: *bool) -> *Vst3.FUnknown {
    setup();
    o := New(Two_Faced);
    o.base.lpVtbl = *base_vtable;
    o.connection.lpVtbl = *connection_vtable;
    o.destroyed = destroyed;
    o.allocator = context.allocator;
    return cast(*Vst3.FUnknown) *o.base;
}

qi :: (u: *Vst3.FUnknown, iid: Tuid) -> *Vst3.FUnknown, Vst3.tresult {
    obj: *void = cast(*void) 1; // not null, so a failed query must clear it
    result := u.lpVtbl.queryInterface(u, *iid, *obj);
    return cast(*Vst3.FUnknown) obj, result;
}

add_ref :: (u: *Vst3.FUnknown) -> u32 {
    return u.lpVtbl.addRef(u);
}

release :: (u: *Vst3.FUnknown) -> u32 {
    return u.lpVtbl.release(u);
}

query_interface_follows_com :: (t: *Test) {
    destroyed := false;
    object := make_object(*destroyed);

    // Each interface is found, from either face, and a found one is counted.
    connection, r := qi(object, Vst3.IConnectionPoint_iid);
    expect_equal(r, Vst3.kResultOk);
    require(connection != null);
    expect(connection != object);
    expect_equal(add_ref(object), 3); // 1 at creation, 1 for the query, 1 now
    expect_equal(release(object), 2);

    base, r2 := qi(connection, Vst3.IPluginBase_iid);
    expect_equal(r2, Vst3.kResultOk);
    expect(base == object);

    // Identity: FUnknown from any face is the same pointer.
    u1 := qi(object, Vst3.FUnknown_iid);
    u2 := qi(connection, Vst3.FUnknown_iid);
    expect(u1 == u2);
    expect(u1 == object);

    // Reflexive: a face finds itself.
    again := qi(connection, Vst3.IConnectionPoint_iid);
    expect(again == connection);

    // An interface it doesn't have: kNoInterface, a cleared pointer, and no count taken.
    before := add_ref(object) - 1;
    release(object);
    missing, r3 := qi(object, Vst3.IComponent_iid);
    expect_equal(r3, Vst3.kNoInterface);
    expect(missing == null);
    expect_equal(add_ref(object) - 1, before);
    release(object);

    // A null result pointer is refused.
    expect_equal(object.lpVtbl.queryInterface(object, *Vst3.FUnknown_iid, null), Vst3.kInvalidArgument);

    // Methods reach the object through the face they were called on.
    plugin_base := cast(*Vst3.IPluginBase) base;
    expect_equal(plugin_base.lpVtbl.initialize(plugin_base, object), Vst3.kResultOk);
    cp := cast(*Vst3.IConnectionPoint) connection;
    expect_equal(cp.lpVtbl.notify(cp, null), Vst3.kNotImplemented);

    // Releasing everything taken, from either face, destroys it exactly at zero: 1 at creation + 5 successful queries.
    for 1..5 {
        expect(!destroyed);
        release(ifx it % 2 then connection else object);
    }
    expect(!destroyed);
    expect_equal(release(object), 0);
    expect(destroyed);
} @test

the_initialize_argument_arrives :: (t: *Test) {
    destroyed := false;
    object := make_object(*destroyed);
    o := cast(*Two_Faced) object;
    host: Vst3.FUnknown;
    b := cast(*Vst3.IPluginBase) object;
    b.lpVtbl.initialize(b, *host);
    expect(o.initialized_with == *host);
    expect_equal(release(object), 0);
    expect(destroyed);
} @test

vtable_refuses_a_missing_method :: (t: *Test) {
    methods: Vst3_Methods(Vst3.FUnknownVtbl, Vst3.FUnknown);
    methods.queryInterface = (this: *Vst3.FUnknown, iid: *Tuid, obj: **void) -> Vst3.tresult #c_call {
        return Vst3.kNoInterface;
    };
    methods.addRef = (this: *Vst3.FUnknown) -> u32 #c_call {
        return 1;
    };
    vtable(methods); // release isn't set
} @test @should_fail("FUnknownVtbl.release")

// An interface that comes from a `using` is part of the object too.
With_Base :: struct { name: string; using shared: struct { refs: u64; connection: Vst3.IConnectionPoint; } }

an_owner_is_found_through_using :: (t: *Test) {
    object: With_Base;
    expect(owner_of(*object.connection, With_Base, "connection") == *object);
    expect(owner_of(*object.refs, With_Base, "refs") == *object);
    expect(owner_of(*object.shared, With_Base, "shared") == *object);
} @test
