// The wrapper's own promises: zero values, closing twice, stale ids, errors, defaults and layouts that match C's.
#import "Basic";
#import "Math";
#import "String";
#import "Extensions/Testing";
#import "box2d";
C :: #import "box2d/c";

version_is_3_2_0 :: (t: *Test) {
    major, minor, revision := box2d_version();
    expect_equal(major, 3);
    expect_equal(minor, 2);
    expect_equal(revision, 0);
    expect_equal(major, C.VERSION_MAJOR);
    expect(!C.IsDoublePrecision(), "the archive must be single precision, which the types here assume");
} @test

zero_values_fail_clearly :: (t: *Test) {
    world: B2_World;
    expect(!is_valid(world));
    body, error := create_body(world);
    expect_equal(error, "box2d.create_body: the world is zero or closed");
    expect(!is_valid(body));
    expect_equal(step(world, 1.0 / 60), "box2d.step: the world is zero or closed");

    shape, shape_error := create_shape(body, B2_Circle.{ radius = 1 });
    expect_equal(shape_error, "box2d.create_shape: the body is zero, closed, or in a closed world");
    expect(!is_valid(shape));

    joint: B2_Joint;
    expect(!is_valid(joint));
    chain: B2_Chain;
    expect(!is_valid(chain));

    // close is safe on all of them, twice.
    for 1..2 {
        close(*world);
        close(*body);
        close(*shape);
        close(*joint);
        close(*chain);
    }
} @test

close_twice_is_safe :: (t: *Test) {
    world, error := create_world();
    require_equal(error, "");
    body := create_body(world, .{ type = .DYNAMIC });
    shape := create_shape(body, make_box(1, 1));
    close(*shape);
    close(*shape);
    expect_equal(shape, B2_Shape.{});
    close(*body);
    close(*body);
    expect_equal(body, B2_Body.{});
    expect(is_valid(world));
    close(*world);
    expect_equal(world, B2_World.{});
    close(*world);
} @test

// Ids carry a generation, so a closed object's id stays invalid even after its slot is reused.
stale_ids_are_detected :: (t: *Test) {
    world := create_world();
    defer close(*world);
    first := create_body(world, .{ type = .DYNAMIC });
    first_shape := create_shape(first, B2_Circle.{ radius = 1 });
    copy := first;
    close(*first);
    expect(!is_valid(copy));
    expect(!is_valid(first_shape)); // went with its body

    second := create_body(world, .{ type = .DYNAMIC });
    expect_equal(second.index1, copy.index1); // the same slot...
    expect(second.generation != copy.generation); // ...a new generation
    expect(is_valid(second));
    expect(!is_valid(copy));
    expect(copy != second);

    _, error := create_shape(copy, B2_Circle.{ radius = 1 });
    expect_equal(error, "box2d.create_shape: the body is zero, closed, or in a closed world");
    close(*copy); // harmless: the id is stale
    expect(is_valid(second));

    // Closing the world invalidates everything in it.
    world_copy := world;
    close(*world);
    expect(!is_valid(world_copy));
    expect(!is_valid(second));
} @test

errors_name_the_problem :: (t: *Test) {
    _, e1 := create_world(.{ gravity = .{ FLOAT32_NAN, 0 } });
    expect(begins_with(e1, "box2d.create_world: invalid input: b2IsValidVec2( def->gravity )"), e1);
    _, e2 := create_world(.{ worker_count = 0 });
    expect_equal(e2, "box2d.create_world: worker_count is 0; it must be at least 1");

    world := create_world();
    defer close(*world);
    _, e3 := create_body(world, .{ linear_damping = -1 });
    expect(contains(e3, "linearDamping"), e3);
    _, e4 := create_body(world, .{ position = .{ FLOAT32_INFINITY, 0 } });
    expect(contains(e4, "b2IsValidPos"), e4);

    body := create_body(world, .{ type = .DYNAMIC });
    _, e5 := create_shape(body, B2_Circle.{ radius = -1 });
    expect(contains(e5, "b2IsValidCircle"), e5);
    _, e6 := create_shape(body, B2_Circle.{ radius = 1 }, .{ density = -2 });
    expect(contains(e6, "density"), e6);
    _, e7 := create_shape(body, B2_Capsule.{ .{ 0, 0 }, .{ 0, 0.001 }, 0.5 });
    expect_equal(e7, "box2d.create_shape: the capsule's centers are too close; use a circle");
    _, e8 := create_shape(body, B2_Polygon.{});
    expect_equal(e8, "box2d.create_shape: the polygon has 0 vertices; make it with make_box or make_polygon");

    _, e9 := make_polygon(.[Vector2.{ 0, 0 }, .{ 1, 1 }, .{ 2, 2 }, .{ 3, 3 }]);
    expect_equal(e9, "box2d.make_polygon: the points have no hull: they're in a line, or too close together");
    _, e10 := make_polygon(.[Vector2.{ 0, 0 }, .{ 1, 1 }]);
    expect_equal(e10, "box2d.make_polygon: 2 points; a polygon needs 3 to 8");
    nine: [9] Vector2;
    _, e11 := make_proxy(nine);
    expect_equal(e11, "box2d.make_proxy: 9 points; a proxy needs 1 to 8");

    _, e12 := create_chain(body, .{ points = .[Vector2.{ 0, 0 }, .{ 1, 0 }], is_loop = true });
    expect_equal(e12, "box2d.create_chain: 2 points; a loop needs at least 3");

    other := create_world();
    defer close(*other);
    stranger := create_body(other);
    _, e13 := create_joint(world, B2_Weld_Joint_Def.{ body_a = body, body_b = stranger });
    expect_equal(e13, "box2d.create_joint: the bodies must be in this world");
    _, e14 := create_joint(world, B2_Distance_Joint_Def.{ body_a = body, body_b = create_body(world), length = 0 });
    expect(contains(e14, "def->length"), e14);
    _, e15 := create_joint(world, B2_Revolute_Joint_Def.{ body_a = body });
    expect_equal(e15, "box2d.create_joint: body_b is zero, closed, or in a closed world");

    expect_equal(step(world, -1), "box2d.step: the time step is -1; it must be finite and not negative");
    expect_equal(step(world, 1.0 / 60, 0), "box2d.step: sub_steps is 0; it must be at least 1");
    expect_equal(step(world, 0), "");
} @test

// Box2D allows 128 worlds at once; the 129th is an error, and closing one frees its slot.
too_many_worlds_is_an_error :: (t: *Test) {
    worlds: [..] B2_World;
    defer {
        for *worlds close(it);
        array_free(worlds);
    }
    error := "";
    while worlds.count < 200 {
        w, e := create_world();
        if e {
            error = e;
            break;
        }
        array_add(*worlds, w);
    }
    // Other tests may hold worlds while this runs, so up to 128 were free.
    expect(worlds.count <= 128 && worlds.count > 0);
    expect_equal(error, "box2d.create_world: all 128 worlds are in use");
    close(*worlds[0]);
    w, e := create_world();
    expect_equal(e, "");
    worlds[0] = w;
} @test

// Changing the world from inside a callback is refused with an error, not a crash.
callbacks_cannot_change_the_world :: (t: *Test) {
    world := create_world();
    defer close(*world);
    ground := create_body(world);
    create_shape(ground, make_box(10, 0.5), .{ enable_pre_solve_events = true });
    ball := create_body(world, .{ type = .DYNAMIC, position = .{ 0, 1 } });
    create_shape(ball, B2_Circle.{ radius = 0.5 }, .{ enable_pre_solve_events = true });

    Seen :: struct {
        world: B2_World;
        step_error: string;
        body_error: string;
    }
    seen := Seen.{ world = world };
    set_pre_solve(world, *seen, (s: *Seen, a: B2_Shape, b: B2_Shape, m: *B2_Manifold) {
        if s.step_error return;
        s.step_error = copy_string(step(s.world, 1.0 / 60));
        _, e := create_body(s.world);
        s.body_error = copy_string(e);
    });
    for 1..30 step(world, 1.0 / 60);
    expect_equal(seen.step_error, "box2d.step: the world is already stepping (step was called from a callback)");
    expect_equal(seen.body_error, "box2d.create_body: not allowed during a step, from a callback");
    free(seen.step_error);
    free(seen.body_error);
} @test

// The defaults here are Box2D's: the definitions with C's layout compare byte for byte, the rest field by field.
defaults_match_box2d :: (t: *Test) {
    // Field by field, recursing into nested structs: padding between fields may hold anything in C's copy.
    same_fields :: (info: *Type_Info, x: *u8, y: *u8) -> bool {
        if info.type != .STRUCT return memcmp(x, y, info.runtime_size) == 0;
        s := cast(*Type_Info_Struct) info;
        for s.members {
            if it.flags & (.CONSTANT | .OVERLAY) continue;
            if !same_fields(it.type, x + it.offset_in_bytes, y + it.offset_in_bytes) return false;
        }
        return true;
    }
    same :: (a: $A, b: $B) -> bool {
        #assert size_of(A) == size_of(B);
        x, y := a, b;
        return same_fields(type_info(A), cast(*u8) *x, cast(*u8) *y);
    }
    expect(same(B2_Shape_Def.{}, C.DefaultShapeDef()), "shape def");
    expect(same(B2_Filter.{}, C.DefaultFilter()), "filter");
    expect(same(B2_Query_Filter.{}, C.DefaultQueryFilter()), "query filter");
    expect(same(B2_Surface_Material.{}, C.DefaultSurfaceMaterial()), "surface material");
    expect(same(B2_Distance_Joint_Def.{}, C.DefaultDistanceJointDef()), "distance joint def");
    expect(same(B2_Filter_Joint_Def.{}, C.DefaultFilterJointDef()), "filter joint def");
    expect(same(B2_Motor_Joint_Def.{}, C.DefaultMotorJointDef()), "motor joint def");
    expect(same(B2_Prismatic_Joint_Def.{}, C.DefaultPrismaticJointDef()), "prismatic joint def");
    expect(same(B2_Revolute_Joint_Def.{}, C.DefaultRevoluteJointDef()), "revolute joint def");
    expect(same(B2_Weld_Joint_Def.{}, C.DefaultWeldJointDef()), "weld joint def");
    expect(same(B2_Wheel_Joint_Def.{}, C.DefaultWheelJointDef()), "wheel joint def");

    w := B2_World_Def.{};
    cw := C.DefaultWorldDef();
    expect_equal(w.gravity, cw.gravity);
    expect_equal(w.restitution_threshold, cw.restitutionThreshold);
    expect_equal(w.restitution_iterations, cw.restitutionIterations);
    expect_equal(w.enable_restitution_propagation, cw.enableRestitutionPropagation);
    expect_equal(w.hit_event_threshold, cw.hitEventThreshold);
    expect_equal(w.contact_hertz, cw.contactHertz);
    expect_equal(w.contact_damping_ratio, cw.contactDampingRatio);
    expect_equal(w.contact_speed, cw.contactSpeed);
    expect_equal(w.maximum_linear_speed, cw.maximumLinearSpeed);
    expect_equal(w.enable_sleep, cw.enableSleep);
    expect_equal(w.enable_continuous, cw.enableContinuous);

    b := B2_Body_Def.{};
    cb := C.DefaultBodyDef();
    expect_equal(cast(u32) b.type, cast(u32) cb.type);
    expect_equal(b.rotation.c, cb.rotation.c);
    expect_equal(b.rotation.s, cb.rotation.s);
    expect_equal(b.gravity_scale, cb.gravityScale);
    expect_equal(b.sleep_threshold, cb.sleepThreshold);
    expect_equal(b.safety_factor, cb.safetyFactor);
    expect_equal(b.enable_sleep, cb.enableSleep);
    expect_equal(b.is_awake, cb.isAwake);
    expect_equal(b.is_enabled, cb.isEnabled);
    expect_equal(b.enable_contact_recycling, cb.enableContactRecycling);
    expect_equal(b.is_bullet, cb.isBullet);
} @test

// Enums have C's values.
enums_match_box2d :: (t: *Test) {
    expect_equal(cast(u32) B2_Body_Type.DYNAMIC, cast(u32) C.BodyType.dynamicBody);
    expect_equal(cast(u32) B2_Body_Type.KINEMATIC, cast(u32) C.BodyType.kinematicBody);
    expect_equal(cast(u32) B2_Shape_Type.CHAIN_SEGMENT, cast(u32) C.ShapeType.chainSegmentShape);
    expect_equal(cast(u32) B2_Joint_Type.WHEEL, cast(u32) C.JointType.wheelJoint);
    expect_equal(cast(u32) B2_Joint_Type.REVOLUTE, cast(u32) C.JointType.revoluteJoint);
} @test

// Vector2 goes to C and back by value, in argument and return registers.
vectors_cross_to_c_and_back :: (t: *Test) {
    world := create_world(.{ gravity = .{ 1.5, -2.25 } });
    defer close(*world);
    expect_equal(gravity(world), Vector2.{ 1.5, -2.25 });
    set_gravity(world, .{ -3, 7.125 });
    expect_equal(gravity(world), Vector2.{ -3, 7.125 });

    body := create_body(world, .{ position = .{ 2, 3 }, rotation = make_rot(PI / 2) });
    // A point 1 m along the body's x axis, which points up.
    p := world_point(body, .{ 1, 0 });
    expect_near(p.x, 2, 1.0e-6);
    expect_near(p.y, 4, 1.0e-6);
    expect_near(angle(body), PI / 2, 1.0e-6);
    q := local_point(body, p);
    expect_near(q.x, 1, 1.0e-6);
    expect_near(q.y, 0, 1.0e-6);
    r := transform_point(transform(body), .{ 1, 0 });
    expect_near(r.x, 2, 1.0e-6);
    expect_near(r.y, 4, 1.0e-6);
} @test

body_and_shape_properties_round_trip :: (t: *Test) {
    w := create_world();
    defer close(*w);
    Player :: struct {
        health: int;
    }
    player := Player.{ 100 };
    body := create_body(w, .{ type = .DYNAMIC, name = "player", user_data = *player, linear_damping = 0.5 });
    expect_equal(name(body), "player");
    set_name(body, "hero");
    expect_equal(name(body), "hero");
    expect_equal(user_data(body, Player).health, 100);
    expect_equal(body_type(body), B2_Body_Type.DYNAMIC);
    expect_equal(linear_damping(body), 0.5);
    expect(world_of(body) == w);

    // A 2 by 1 box at 3 kg/m² weighs 6 kg, with inertia m (w² + h²) / 12 = 2.5 about its center.
    shape := create_shape(body, make_box(1, 0.5), .{ density = 3, material = .{ friction = 0.25, restitution = 0.5 } });
    expect_near(mass(body), 6, 1.0e-5);
    expect_near(rotational_inertia(body), 2.5, 1.0e-5);
    expect_equal(friction(shape), 0.25);
    expect_equal(restitution(shape), 0.5);
    expect_equal(density(shape), 3.0);
    expect_equal(shape_type(shape), B2_Shape_Type.POLYGON);
    expect(body_of(shape) == body);
    expect_equal(polygon(shape).count, 4);
    set_density(shape, 1);
    expect_near(mass(body), 2, 1.0e-5);
    box := bounds(shape);
    expect_near(box.upper_bound.x - box.lower_bound.x, 2, 0.11); // the broad-phase box has a margin
    list := shapes(body);
    expect_equal(list.count, 1);
    array_free(list);

    f := filter(shape);
    expect_equal(f.category_bits, 1);
    set_filter(shape, .{ category_bits = 4, mask_bits = 2 });
    expect_equal(filter(shape).category_bits, 4);

    set_body_type(body, .STATIC);
    expect_equal(mass(body), 0.0);

    // Printing reads properly.
    expect_equal(tprint("%", B2_Body_Type.KINEMATIC), "KINEMATIC");
    expect_equal(tprint("%", B2_Circle.{ radius = 2 }), "{{0, 0}, 2}");
    expect(contains(tprint("%", B2_Body_Def.{}), "type = STATIC;"));
} @test

geometry_matches_hand_computed_values :: (t: *Test) {
    // A circle of radius 2 at density 1: mass 4π, inertia m r² / 2.
    m := compute_mass(B2_Circle.{ radius = 2 }, 1);
    expect_near(m.mass, 4 * PI, 1.0e-4);
    expect_near(m.rotational_inertia, 4 * PI * 4 / 2, 1.0e-3);

    // The hull of a square and a point inside it is the square, counter-clockwise from the lowest-left.
    square, error := make_polygon(.[Vector2.{ 1, 1 }, .{ -1, 1 }, .{ -1, -1 }, .{ 1, -1 }, .{ 0, 0.5 }]);
    expect_equal(error, "");
    expect_equal(square.count, 4);
    expect_near(compute_mass(square, 1).mass, 4, 1.0e-5);
    expect(contains(square, .{ 0.9, -0.9 }));
    expect(!contains(square, .{ 1.1, 0 }));

    // Rays against bare geometry.
    out := cast_ray(B2_Circle.{ radius = 1 }, .{ -3, 0 }, .{ 6, 0 });
    expect(out.hit);
    expect_near(out.fraction, 2.0 / 6, 1.0e-6);
    expect_equal(out.normal, Vector2.{ -1, 0 });
    seg := B2_Segment.{ .{ 0, -1 }, .{ 0, 1 } };
    expect(cast_ray(seg, .{ -1, 0 }, .{ 2, 0 }).hit);
    // One-sided: a segment from (0, -1) up to (0, 1) is solid on its right, the +x side.
    expect(!cast_ray(seg, .{ -1, 0 }, .{ 2, 0 }, one_sided = true).hit);
    expect(cast_ray(seg, .{ 1, 0 }, .{ -2, 0 }, one_sided = true).hit);

    // make_rot and angle use Box2D's approximations, made to be the same everywhere: within 0.002 of sin and cos,
    // and of unit length.
    for i: -100..100 {
        a := i * 0.031;
        r := make_rot(a);
        if !expect_near(r.c, cos(a), 2.0e-3) || !expect_near(r.s, sin(a), 2.0e-3) || !expect_near(angle(r), a, 2.0e-3) {
            print("at %\n", a);
            break;
        }
        expect_near(r.c * r.c + r.s * r.s, 1, 1.0e-6);
    }
    // The arctangent alone is closer.
    expect_near(angle(B2_Rot.{ cos(0.7), sin(0.7) }), 0.7, 1.0e-4);
    expect_near(length(rotate(make_rot(1.2), .{ 3, 4 })), 5, 1.0e-5);
} @test

chains_make_segments :: (t: *Test) {
    world := create_world();
    defer close(*world);
    ground := create_body(world);
    points := Vector2.[.{ 10, 0 }, .{ 5, 0 }, .{ 0, 1 }, .{ -5, 0 }, .{ -10, 0 }]; // right to left: solid from above
    chain, error := create_chain(ground, .{ points = points });
    require_equal(error, "");
    pieces := segments(chain);
    defer array_free(pieces);
    expect_equal(pieces.count, 4);
    for pieces expect_equal(shape_type(it), B2_Shape_Type.CHAIN_SEGMENT);

    // A ball dropped on the hump rests on it.
    ball := create_body(world, .{ type = .DYNAMIC, position = .{ 0, 3 } });
    create_shape(ball, B2_Circle.{ radius = 0.25 });
    for 1..60 step(world, 1.0 / 60);
    expect_near(position(ball).y, 1.25, 0.02);
    close(*chain);
    close(*chain);
    expect(!is_valid(pieces[0]));
} @test

counts_track_the_world :: (t: *Test) {
    world := create_world();
    defer close(*world);
    for 1..5 {
        b := create_body(world, .{ type = .DYNAMIC, position = .{ xx it * 3, 0 } });
        create_shape(b, make_box(0.5, 0.5));
    }
    n := counts(world);
    expect_equal(n.bodies, 5);
    expect_equal(n.shapes, 5);
    expect_equal(n.joints, 0);
    expect(n.bytes > 0);
} @test

logger_receives_box2d_warnings :: (t: *Test) {
    // The logger runs in a context of Box2D's, so it allocates with the allocator it's given here.
    Got :: struct {
        messages: [..] string;
        allocator: Allocator;
    }
    got: Got;
    got.allocator = context.allocator;
    got.messages.allocator = context.allocator;
    defer {
        for got.messages free(it);
        array_free(got.messages);
    }
    old_logger, old_data := context.logger, context.logger_data;
    context.logger = (message: string, data: *void, info: Log_Info) {
        g := cast(*Got) data;
        if info.common_flags & .WARNING array_add(*g.messages, copy_string(message,, g.allocator));
    };
    context.logger_data = *got;
    use_context_logger();
    context.logger, context.logger_data = old_logger, old_data;

    // Box2D's own input checks log, and this one isn't caught by the wrapper: a shape's friction set below zero
    // from the raw API.
    world := create_world();
    defer close(*world);
    body := create_body(world);
    shape := create_shape(body, B2_Circle.{ radius = 1 });
    C.Shape_SetFriction((cast(*C.ShapeId) *shape).*, -1);
    expect_equal(got.messages.count, 1);
    if got.messages.count expect(contains(got.messages[0], "friction"), got.messages[0]);
    expect_equal(friction(shape), 0.6); // unchanged
} @test
