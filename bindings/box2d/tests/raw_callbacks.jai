// The raw module's callbacks, each passed as a variable of the type it declares, with no cast. C's `b2LogCallbackFcn*` is a function pointer, which is a
// `LogCallbackFcn` here. Until 3.2.0-2 the raw module said `*LogCallbackFcn`, a pointer to a variable: following it crashed. So every
// callback type is called here at least once, as a parameter, as a field, and as what a callback is given.
#import "Basic";
#import "Extensions/Testing";
Raw :: #import "box2d/c";

Raw_Calls :: struct { overlap, cast, plane, filter, pre_solve, pre_continuous, tree_query, tree_ray, tree_box, enqueue, finish: int; }

// A dynamic circle just above a static box: they touch at once.
Raw_Scene :: struct { world: Raw.WorldId; ball: Raw.BodyId; }

make_raw_scene :: (def: Raw.WorldDef, bullet := false) -> Raw_Scene {
    def_copy := def;
    s: Raw_Scene;
    s.world = Raw.CreateWorld(*def_copy);
    ground_def := Raw.DefaultBodyDef();
    ground := Raw.CreateBody(s.world, *ground_def);
    shape_def := Raw.DefaultShapeDef();
    shape_def.enableCustomFiltering = true;
    shape_def.enablePreSolveEvents = true;
    box := Raw.MakeBox(10, 0.1);
    Raw.CreatePolygonShape(ground, *shape_def, *box);
    ball_def := Raw.DefaultBodyDef();
    ball_def.type = .dynamicBody;
    ball_def.position = .{0, ifx bullet then cast(float32) 3 else 0.55};
    ball_def.isBullet = bullet;
    s.ball = Raw.CreateBody(s.world, *ball_def);
    circle := Raw.Circle.{radius = 0.5};
    Raw.CreateCircleShape(s.ball, *shape_def, *circle);
    return s;
}

RAW_AREA :: Raw.AABB.{.{-20, -20}, .{20, 20}};

queries_call_back :: (t: *Test) {
    s := make_raw_scene(Raw.DefaultWorldDef());
    defer Raw.DestroyWorld(s.world);
    calls: Raw_Calls;
    filter := Raw.DefaultQueryFilter();

    overlap: Raw.OverlapResultCallbackFcn = (shape: Raw.ShapeId, user: *void) -> bool #c_call { (cast(*Raw_Calls) user).overlap += 1; return true; };
    Raw.World_OverlapAABB(s.world, .{}, RAW_AREA, filter, overlap, *calls);
    expect_equal(calls.overlap, 2);
    point := Raw.Vec2.{0, 0};
    proxy := Raw.MakeProxy(*point, 1, 5);
    Raw.World_OverlapShape(s.world, .{}, *proxy, filter, overlap, *calls);
    expect_equal(calls.overlap, 4);

    cast_hit: Raw.CastResultCallbackFcn = (shape: Raw.ShapeId, point: Raw.Pos, normal: Raw.Vec2, fraction: float32, user: *void) -> float32 #c_call { (cast(*Raw_Calls) user).cast += 1; return 1; };
    Raw.World_CastRay(s.world, .{0, 10}, .{0, -20}, filter, cast_hit, *calls);
    expect_equal(calls.cast, 2);
    small := Raw.MakeProxy(*point, 1, 0.1);
    Raw.World_CastShape(s.world, .{0, 10}, *small, .{0, -20}, filter, cast_hit, *calls);
    expect_equal(calls.cast, 4);

    plane: Raw.PlaneResultCallbackFcn = (shape: Raw.ShapeId, result: *Raw.PlaneResult, user: *void) -> bool #c_call { (cast(*Raw_Calls) user).plane += 1; return true; };
    mover := Raw.Capsule.{.{5, 0.3}, .{5, 1}, 0.3};
    Raw.World_CollideMover(s.world, .{}, *mover, filter, plane, *calls);
    expect_equal(calls.plane, 1);
} @test

contact_callbacks_are_called :: (t: *Test) {
    s := make_raw_scene(Raw.DefaultWorldDef());
    defer Raw.DestroyWorld(s.world);
    calls: Raw_Calls;
    filter: Raw.CustomFilterCallbackFcn = (a: Raw.ShapeId, b: Raw.ShapeId, user: *void) -> bool #c_call { (cast(*Raw_Calls) user).filter += 1; return true; };
    Raw.World_SetCustomFilterCallback(s.world, filter, *calls);
    pre: Raw.PreSolveCallbackFcn = (a: Raw.ShapeId, b: Raw.ShapeId, manifold: *Raw.Manifold, user: *void) #c_call { (cast(*Raw_Calls) user).pre_solve += 1; };
    Raw.World_SetPreSolveCallback(s.world, pre, null, *calls);
    for 1..10 Raw.World_Step(s.world, 1.0 / 60, 4);
    expect(calls.filter > 0);
    expect(calls.pre_solve > 0);
} @test

// Continuous collision asks it, when a fast body would go through something.
the_pre_continuous_callback_is_called :: (t: *Test) {
    s := make_raw_scene(Raw.DefaultWorldDef(), bullet = true);
    defer Raw.DestroyWorld(s.world);
    calls: Raw_Calls;
    ask: Raw.PreContinuousCallbackFcn = (a: Raw.ShapeId, b: Raw.ShapeId, point: Raw.Pos, normal: Raw.Vec2, user: *void) -> bool #c_call { (cast(*Raw_Calls) user).pre_continuous += 1; return true; };
    pre: Raw.PreSolveCallbackFcn = (a: Raw.ShapeId, b: Raw.ShapeId, manifold: *Raw.Manifold, user: *void) #c_call { };
    Raw.World_SetPreSolveCallback(s.world, pre, ask, *calls);
    Raw.Body_SetLinearVelocity(s.ball, .{0, -300});
    for 1..5 Raw.World_Step(s.world, 1.0 / 60, 4);
    expect(calls.pre_continuous > 0);
} @test

// These have no user pointer in C.
friction_calls, restitution_calls: int;
on_friction :: (a: float32, material_a: u64, b: float32, material_b: u64) -> float32 #c_call { friction_calls += 1; return 0.5; }
on_restitution :: (a: float32, material_a: u64, b: float32, material_b: u64) -> float32 #c_call { restitution_calls += 1; return 0; }

mixing_callbacks_work_as_fields_and_as_arguments :: (t: *Test) {
    def := Raw.DefaultWorldDef();
    // By way of variables: Jacket accepts a procedure literal for a field whose type is a pointer to a procedure variable, so one wouldn't show a wrong type.
    friction: Raw.FrictionCallbackFcn = on_friction;
    restitution: Raw.RestitutionCallbackFcn = on_restitution;
    def.frictionCallback = friction;
    def.restitutionCallback = restitution;
    s := make_raw_scene(def);
    for 1..5 Raw.World_Step(s.world, 1.0 / 60, 4);
    Raw.DestroyWorld(s.world);
    expect(friction_calls > 0 && restitution_calls > 0, tprint("fields: % and %", friction_calls, restitution_calls));

    friction_calls, restitution_calls = 0, 0;
    s = make_raw_scene(Raw.DefaultWorldDef());
    Raw.World_SetFrictionCallback(s.world, friction);
    Raw.World_SetRestitutionCallback(s.world, restitution);
    for 1..5 Raw.World_Step(s.world, 1.0 / 60, 4);
    Raw.DestroyWorld(s.world);
    expect(friction_calls > 0 && restitution_calls > 0, tprint("arguments: % and %", friction_calls, restitution_calls));
} @test

// The task is itself a procedure that C hands over, to be called as it is. Run at once, on this thread, it needs no finishing.
the_task_system_gets_a_task_it_can_call :: (t: *Test) {
    calls: Raw_Calls;
    def := Raw.DefaultWorldDef();
    def.workerCount = 2;
    def.userTaskContext = *calls;
    enqueue: Raw.EnqueueTaskCallbackFcn = (task: Raw.TaskCallbackFcn, task_context: *void, user: *void) -> *void #c_call {
        (cast(*Raw_Calls) user).enqueue += 1;
        task(task_context);
        return user;   // not null, so finishTask is called for it
    };
    finish: Raw.FinishTaskCallbackFcn = (task: *void, user: *void) #c_call { (cast(*Raw_Calls) user).finish += 1; };
    def.enqueueTask = enqueue;
    def.finishTask = finish;
    s := make_raw_scene(def);
    for 1..5 Raw.World_Step(s.world, 1.0 / 60, 4);
    Raw.DestroyWorld(s.world);
    expect(calls.enqueue > 0);
    expect_equal(calls.finish, calls.enqueue);
} @test

the_dynamic_tree_calls_back :: (t: *Test) {
    tree := Raw.CreateDynamicTree(16);
    defer Raw.DestroyDynamicTree(tree);
    Raw.CreateTreeProxy(tree, .{.{0, 0}, .{1, 1}}, 1, 7);
    Raw.CreateTreeProxy(tree, .{.{3, 0}, .{4, 1}}, 1, 8);
    calls: Raw_Calls;
    query: Raw.TreeQueryCallbackFcn = (proxy: s32, user_data: u64, user: *void) -> bool #c_call { (cast(*Raw_Calls) user).tree_query += xx user_data; return true; };
    Raw.DynamicTree_OverlapAABB(tree, .{.{-1, -1}, .{5, 2}}, 1, query, *calls);
    expect_equal(calls.tree_query, 15);
    Raw.DynamicTree_OverlapAABBAll(tree, .{.{-1, -1}, .{2, 2}}, query, *calls);
    expect_equal(calls.tree_query, 22);

    ray := Raw.RayCastInput.{.{-1, 0.5}, .{10, 0}, 1};
    on_ray: Raw.TreeRayCastCallbackFcn = (input: *Raw.RayCastInput, proxy: s32, user_data: u64, user: *void) -> float32 #c_call { (cast(*Raw_Calls) user).tree_ray += xx user_data; return input.maxFraction; };
    Raw.DynamicTree_CastRay(tree, *ray, 1, on_ray, *calls);
    expect_equal(calls.tree_ray, 15);

    box := Raw.BoxCastInput.{.{.{-2, 0.2}, .{-1, 0.8}}, .{10, 0}, 1};
    on_box: Raw.TreeBoxCastCallbackFcn = (input: *Raw.BoxCastInput, proxy: s32, user_data: u64, user: *void) -> float32 #c_call { (cast(*Raw_Calls) user).tree_box += xx user_data; return input.maxFraction; };
    Raw.DynamicTree_CastBox(tree, *box, 1, on_box, *calls);
    expect_equal(calls.tree_box, 15);
} @test

// Process-wide hooks. Each test runs in a process of its own.
allocations, frees: int;
log_calls: int;

allocator_and_log_hooks_are_called :: (t: *Test) {
    allocate: Raw.AllocCallbackFcn = (size: u64, alignment: s32) -> *void #c_call {
        allocations += 1;
        aligned: u64;
        new_context: #Context;
        push_context new_context {
            // The block's own address goes just before the aligned one, for `release`.
            block := alloc(cast(s64) size + alignment + size_of(*void));
            aligned = (cast(u64) block + size_of(*void) + cast(u64) alignment - 1) & ~(cast(u64) alignment - 1);
            (cast(**void) (aligned - size_of(*void))).* = block;
        }
        return cast(*void) aligned;
    };
    release: Raw.FreeCallbackFcn = (memory: *void, size: u64) #c_call {
        if !memory return;
        frees += 1;
        new_context: #Context;
        push_context new_context { free((cast(**void) (cast(u64) memory - size_of(*void))).*); }
    };
    Raw.SetAllocator(allocate, release);
    log: Raw.LogCallbackFcn = (message: *u8) #c_call { if message && message.* log_calls += 1; };
    Raw.SetLogCallback(log);
    // Only its type is checked: Box2D's release build has no assertions that would call it.
    assertion: Raw.AssertCallbackFcn = (condition: *u8, file: *u8, line: s32) -> s32 #c_call { return 0; };
    Raw.SetAssertCallback(assertion);

    s := make_raw_scene(Raw.DefaultWorldDef());
    Raw.World_Step(s.world, 1.0 / 60, 4);
    Raw.DestroyWorld(s.world);
    expect(allocations > 0);
    expect(frees > 0);

    // Box2D refuses a negative friction, and logs that.
    s = make_raw_scene(Raw.DefaultWorldDef());
    shape: Raw.ShapeId;
    expect_equal(Raw.Body_GetShapes(s.ball, *shape, 1), 1);
    Raw.Shape_SetFriction(shape, -1);
    Raw.DestroyWorld(s.world);
    expect_equal(log_calls, 1);
} @test
