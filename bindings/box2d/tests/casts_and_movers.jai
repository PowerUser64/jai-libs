// Shape casts, the character mover, the mover and pogo joints, and explosions, against values worked out by hand from
// Box2D's documented rules: a cast ends touching, within its 0.005 m linear slop (B2_LINEAR_SLOP); the plane solver
// leaves the mover that slop into each plane; an explosion's impulse is impulse_per_length times the shape's width
// facing it, falling linearly from `radius` to `radius + falloff`.
#import "Basic";
#import "Math";
#import "String";
#import "Extensions/Testing";
#import "box2d";

SLOP :: 0.005;

// A cast stops when the gap reaches its target: the slop for a proxy without a radius, and the radius less the slop for
// one with, so a round proxy ends the slop into the surface and a sharp one the slop short of it. Box2D's tolerance on
// that is a quarter of the slop.
shape_cast_hits_a_box_at_a_known_distance :: (t: *Test) {
    world := create_world(.{ gravity = .{ 0, 0 } });
    defer close(*world);
    wall := create_body(world, .{ position = .{ 10, 0 } });
    face := create_shape(wall, make_box(1, 5)); // its face at x = 9

    ball, error := make_proxy(.[Vector2.{ 0, 0 }], radius = 0.5); // its edge at x = 0.5: 8.5 m to go
    expect_equal(error, "");
    result := cast_shape_closest(world, ball, .{ 20, 0 });
    expect(result.hit, "the ball must hit the wall");
    expect(result.shape == face);
    expect_near(result.fraction * 20, 8.5 + SLOP, SLOP / 4);
    expect_near(result.point.x, 9, 0.001);
    expect_near(result.point.y, 0, 0.001);
    expect_near(result.normal.x, -1, 0.0001);
    expect_near(result.normal.y, 0, 0.0001);

    square, square_error := make_proxy(.[Vector2.{ -0.5, -0.5 }, .{ 0.5, -0.5 }, .{ 0.5, 0.5 }, .{ -0.5, 0.5 }]);
    expect_equal(square_error, "");
    result = cast_shape_closest(world, square, .{ 20, 0 });
    expect(result.hit);
    expect_near(result.fraction * 20, 8.5 - SLOP, SLOP / 4);

    // Too short to reach, or going the other way: no hit.
    expect(!cast_shape_closest(world, ball, .{ 8, 0 }).hit, "8 m doesn't reach the wall");
    expect(!cast_shape_closest(world, ball, .{ -20, 0 }).hit, "away from the wall");

    // Already inside: a hit at fraction 0 with a zero normal.
    inside, _ := make_proxy(.[Vector2.{ 10, 0 }], radius = 0.5);
    result = cast_shape_closest(world, inside, .{ 1, 0 });
    expect(result.hit);
    expect_equal(result.fraction, 0.0);
    expect_equal(result.normal, Vector2.{ 0, 0 });

    // A proxy placed by a transform: the square turned 45 degrees, its corner 0.5 √2 to the right of (2, 0).
    turned, turned_error := make_proxy(.[Vector2.{ -0.5, -0.5 }, .{ 0.5, -0.5 }, .{ 0.5, 0.5 }, .{ -0.5, 0.5 }], 0, .{ 2, 0 }, make_rot(PI / 4));
    expect_equal(turned_error, "");
    result = cast_shape_closest(world, turned, .{ 20, 0 });
    expect(result.hit);
    expect_near(result.fraction * 20, 9 - 2 - 0.5 * sqrt(2.0) - SLOP, 0.003); // make_rot is within 0.002 of the true one
    expect_near(result.point.y, 0, 0.01);
} @test

// Every shape along the cast, through the callback, and its return value clipping the cast as for rays.
shape_cast_callback_sees_each_shape :: (t: *Test) {
    world := create_world(.{ gravity = .{ 0, 0 } });
    defer close(*world);
    near_body := create_body(world, .{ position = .{ 5, 0 } });
    create_shape(near_body, make_box(0.5, 2)); // face at x = 4.5
    far_body := create_body(world, .{ position = .{ 10, 0 } });
    create_shape(far_body, B2_Circle.{ radius = 1 }); // nearest point x = 9
    hidden := create_body(world, .{ position = .{ 7, 0 } });
    create_shape(hidden, B2_Circle.{ radius = 0.5 }, .{ filter = .{ category_bits = 2 } });

    ball, _ := make_proxy(.[Vector2.{ 0, 0 }], radius = 0.25);
    Seen :: struct {
        bodies: [..] B2_Body;
        fractions: [..] float;
        keep_going: bool;
    }
    seen: Seen;
    defer {
        array_free(seen.bodies);
        array_free(seen.fractions);
    }
    seen.keep_going = true;
    callback :: (s: *Seen, hit: B2_Ray_Hit) -> float {
        array_add(*s.bodies, body_of(hit.shape));
        array_add(*s.fractions, hit.fraction);
        return ifx s.keep_going then 1.0 else 0.0;
    }
    cast_shape(world, ball, .{ 20, 0 }, *seen, callback, .{ mask_bits = 1 });
    expect_equal(seen.bodies.count, 2);
    for seen.bodies {
        travel := seen.fractions[it_index] * 20;
        if it == near_body expect_near(travel, 4.5 - 0.25 + SLOP, SLOP / 4);
        else if it == far_body expect_near(travel, 9 - 0.25 + SLOP, SLOP / 4);
        else expect(false, "an unexpected body");
    }

    // Returning 0 ends the cast at the first shape found.
    array_reset(*seen.bodies);
    array_reset(*seen.fractions);
    seen.keep_going = false;
    cast_shape(world, ball, .{ 20, 0 }, *seen, callback);
    expect_equal(seen.bodies.count, 1);

    // The filter can also take in the hidden one, which is then the nearest after near_body.
    result := cast_shape_closest(world, ball, .{ 20, 0 }, .{ category_bits = 1, mask_bits = 2 });
    expect(result.hit && body_of(result.shape) == hidden);
    expect_near(result.fraction * 20, 6.5 - 0.25 + SLOP, SLOP / 4);
} @test

// The same casts on bare geometry, in the geometry's frame.
shape_cast_on_geometry :: (t: *Test) {
    ball, _ := make_proxy(.[Vector2.{ 5, 0 }], radius = 0.5);
    out := cast_shape(make_box(1, 1), ball, .{ -10, 0 }); // from x = 4.5 to the face at x = 1
    expect(out.hit);
    expect_near(out.fraction * 10, 3.5 + SLOP, SLOP / 4);
    expect_near(out.normal.x, 1, 0.0001);
    expect_near(out.point.x, 1, 0.001);

    out = cast_shape(B2_Circle.{ center = .{ 0, 0 }, radius = 2 }, ball, .{ -10, 0 }); // to x = 2
    expect(out.hit);
    expect_near(out.fraction * 10, 2.5 + SLOP, SLOP / 4);

    out = cast_shape(B2_Capsule.{ .{ 0, -1 }, .{ 0, 1 }, 1 }, ball, .{ -10, 0 }); // to x = 1
    expect(out.hit);
    expect_near(out.fraction * 10, 3.5 + SLOP, SLOP / 4);

    out = cast_shape(B2_Segment.{ .{ 0, -1 }, .{ 0, 1 } }, ball, .{ -10, 0 }); // to x = 0
    expect(out.hit);
    expect_near(out.fraction * 10, 4.5 + SLOP, SLOP / 4);

    // Passing beside it: no hit.
    expect(!cast_shape(make_box(1, 1), ball, .{ 0, 10 }).hit);
} @test

// A capsule falling onto a box stops touching it: its lower center starts 1 m above the box, and stops at the radius
// less the slop.
mover_cast_stops_on_the_ground :: (t: *Test) {
    world := create_world();
    defer close(*world);
    ground := create_body(world, .{ position = .{ 0, -1 } });
    create_shape(ground, make_box(10, 1)); // top at y = 0

    mover := B2_Capsule.{ .{ 0, 1 }, .{ 0, 2 }, 0.5 };
    fraction := cast_mover(world, mover, .{ 0, -5 });
    expect_near(fraction * 5, 1 - (0.5 - SLOP), SLOP / 4);
    expect_equal(cast_mover(world, mover, .{ 3, 0 }), 1.0); // sideways, nothing in the way

    // Already inside the ground: it isn't held there.
    sunk := B2_Capsule.{ .{ 0, -0.2 }, .{ 0, 0.8 }, 0.5 };
    expect_equal(cast_mover(world, sunk, .{ 0, 2 }), 1.0);
} @test

// The planes from the world, and the solver and clipping on planes known in advance.
mover_collides_and_solves_planes :: (t: *Test) {
    world := create_world();
    defer close(*world);
    ground := create_body(world, .{ position = .{ 0, -1 } });
    floor := create_shape(ground, make_box(10, 1)); // top at y = 0
    wall_body := create_body(world, .{ position = .{ 1.3, 0 } });
    wall := create_shape(wall_body, make_box(0.5, 5)); // left face at x = 0.8

    // The capsule's lower center is 0.4 above the floor, and its axis 0.8 from the wall: 0.1 into the floor and 0.3
    // into the wall, with radius 0.5... but the wall is only 0.5 - 0.8 < 0 away, so it doesn't touch.
    mover := B2_Capsule.{ .{ 0, 0.4 }, .{ 0, 1.4 }, 0.5 };
    Found :: struct {
        shapes: [..] B2_Shape;
        planes: [..] B2_Plane_Result;
    }
    found: Found;
    defer {
        array_free(found.shapes);
        array_free(found.planes);
    }
    collide_mover(world, mover, *found, (f: *Found, shape: B2_Shape, plane: B2_Plane_Result) -> bool {
        array_add(*f.shapes, shape);
        array_add(*f.planes, plane);
        return true;
    });
    expect_equal(found.shapes.count, 1);
    if found.shapes.count == 1 {
        expect(found.shapes[0] == floor);
        p := found.planes[0];
        expect(p.hit);
        expect_near(p.plane.normal.x, 0, 0.0001);
        expect_near(p.plane.normal.y, 1, 0.0001);
        expect_near(p.plane.offset, 0.1, 0.0001); // radius 0.5 less the gap of 0.4
        expect_near(p.point.y, 0, 0.0001); // on the floor's top, in world coordinates
        expect_near(p.point.x, 0, 0.0001);
    }

    // Moved 0.2 right, it reaches 0.3 - 0.2... its axis at x = 0.6 is 0.2 from the wall: 0.3 into it.
    moved := B2_Capsule.{ .{ 0.6, 0.4 }, .{ 0.6, 1.4 }, 0.5 };
    planes := collide_mover(world, moved);
    defer array_free(planes);
    expect_equal(planes.count, 2);
    for planes {
        expect_equal(it.push_limit, FLOAT32_MAX);
        expect(it.clip_velocity);
        if abs(it.plane.normal.y - 1) < 0.0001 expect_near(it.plane.offset, 0.1, 0.0001);
        else {
            expect_near(it.plane.normal.x, -1, 0.0001);
            expect_near(it.plane.offset, 0.3, 0.0001);
        }
    }

    // Solving: each plane pushes the mover out along its normal until it's the slop into it, so for these two
    // orthogonal planes, going 1 m right: x = 1 - (1 + 0.3 - SLOP) and y = 0.1 - SLOP.
    delta, iterations := solve_planes(.{ 1, 0 }, planes);
    expect_near(delta.x, -0.3 + SLOP, 0.0001);
    expect_near(delta.y, 0.1 - SLOP, 0.0001);
    expect(iterations >= 1 && iterations < 20);
    for planes { if !assert_that(it.push, greater_than(0)) print("each plane pushed\n"); }

    // A velocity into both is clipped to nothing along either normal.
    v := clip_vector(.{ 3, -2 }, planes);
    expect_near(v.x, 0, 0.0001);
    expect_near(v.y, 0, 0.0001);
    // One away from both is left alone.
    expect_equal(clip_vector(.{ -3, 2 }, planes), Vector2.{ -3, 2 });
} @test

solve_planes_by_hand :: (t: *Test) {
    // One rigid floor, 0.1 m in: pushed out by 0.1 less the slop, in one iteration, and nothing more in the next.
    floor := B2_Collision_Plane.[.{ plane = .{ normal = .{ 0, 1 }, offset = 0.1 } }];
    delta, iterations := solve_planes(.{ 1, 0 }, floor);
    expect_near(delta.x, 1, 0.00001);
    expect_near(delta.y, 0.1 - SLOP, 0.00001);
    expect_equal(iterations, 1);
    expect_near(floor[0].push, 0.1 - SLOP, 0.00001);

    // Going down into it 1 m: pushed back up the whole way.
    delta = solve_planes(.{ 0, -1 }, floor);
    expect_near(delta.y, 0.1 - SLOP, 0.00001);

    // A soft floor pushes no more than its limit.
    soft := B2_Collision_Plane.[.{ plane = .{ normal = .{ 0, 1 }, offset = 0.1 }, push_limit = 0.05, clip_velocity = false }];
    delta = solve_planes(.{ 1, 0 }, soft);
    expect_near(delta.y, 0.05, 0.00001);
    expect_near(soft[0].push, 0.05, 0.00001);
    expect_equal(clip_vector(.{ 1, -1 }, soft), Vector2.{ 1, -1 }); // clip_velocity is off

    // A slope at 45 degrees, its plane through the origin: a move straight down slides along it, keeping the slop.
    n := Vector2.{ -sqrt(0.5), sqrt(0.5) };
    slope := B2_Collision_Plane.[.{ plane = .{ normal = n, offset = 0 } }];
    delta = solve_planes(.{ 0, -1 }, slope);
    expect_near(dot(delta, n), -SLOP, 0.00001);
    expect_near(delta.x, -0.5 + SLOP * sqrt(0.5), 0.0001); // -(1/2) along the slope, less the slop's share
    // A plane that didn't push isn't clipped against.
    expect_equal(clip_vector(.{ 0, -1 }, B2_Collision_Plane.[.{ plane = .{ normal = .{ 0, 1 }, offset = 0 }, push = 0 }]), Vector2.{ 0, -1 });
    // Clipping removes only the part into the plane: a velocity down the slope is unchanged... into it, it's projected.
    v := clip_vector(.{ 0, -1 }, slope);
    expect_near(dot(v, n), 0, 0.00001);
    expect_near(v.x, -0.5, 0.00001);
    expect_near(v.y, -0.5, 0.00001);

    // No planes: the target, in no iterations.
    none: [] B2_Collision_Plane;
    delta, iterations = solve_planes(.{ 2, 3 }, none);
    expect_equal(delta, Vector2.{ 2, 3 });
    expect_equal(iterations, 0);
} @test

// The mover joint limits the force along each axis separately: at F newtons on 1 kg, the velocity grows by F m/s each
// second until it reaches the target, and an axis with no force is left free.
mover_joint_drives_each_axis :: (t: *Test) {
    world := create_world(.{ gravity = .{ 0, 0 } });
    defer close(*world);
    anchor := create_body(world);
    body := create_body(world, .{ type = .DYNAMIC, linear_velocity = .{ 0, 3 } });
    create_shape(body, make_box(0.5, 0.5), .{ density = 1 }); // 1 kg
    expect_near(mass(body), 1, 0.00001);

    joint, error := create_joint(world, B2_Mover_Joint_Def.{ body_a = anchor, body_b = body, linear_velocity = .{ 2, 0 }, max_velocity_force = .{ 1, 0 } });
    expect_equal(error, "");
    expect_equal(joint_type(joint), B2_Joint_Type.MOVER);
    expect_equal(linear_velocity(joint), Vector2.{ 2, 0 });
    expect_equal(max_velocity_force(joint), Vector2.{ 1, 0 });

    for 1..60 step(world, 1.0 / 60);
    expect_near(linear_velocity(body).x, 1, 0.001); // 1 N for 1 s
    expect_near(linear_velocity(body).y, 3, 0.00001); // untouched
    for 1..90 step(world, 1.0 / 60);
    expect_near(linear_velocity(body).x, 2, 0.001); // reached at 2 s, and held

    // Now control y as well, with plenty of force: it reaches the new target in one step.
    set_max_velocity_force(joint, .{ 1000, 1000 }); // 1000 N for 1/60 s: up to 16.7 m/s
    set_linear_velocity(joint, .{ -1, 0.5 });
    step(world, 1.0 / 60);
    expect_near(linear_velocity(body).x, -1, 0.001);
    expect_near(linear_velocity(body).y, 0.5, 0.001);
    expect_equal(linear_velocity(joint), Vector2.{ -1, 0.5 });
    expect_near(angular_velocity(body), 0, 0.00001);
} @test

// A pogo joint holds its rest length against gravity, so at rest it pushes with m g; with too little compression force
// to hold the weight, the body falls at g - F / m.
pogo_joint_holds_its_rest_length :: (t: *Test) {
    world := create_world(.{ gravity = .{ 0, -10 } });
    defer close(*world);
    ground := create_body(world);
    body := create_body(world, .{ type = .DYNAMIC, position = .{ 0, 1.2 }, lock_rotation = true, enable_sleep = false });
    create_shape(body, B2_Circle.{ radius = 0.25 }, .{ density = 2 });
    m := mass(body);
    expect_near(m, 2 * PI * 0.0625, 0.0001);

    pogo, error := create_joint(world, B2_Pogo_Joint_Def.{
        body_a = ground, body_b = body, normal = .{ 0, 1 }, hertz = 5, damping_ratio = 1, rest_length = 1,
        max_compression_force = 1000, max_tension_force = 1000 });
    expect_equal(error, "");
    expect_equal(joint_type(pogo), B2_Joint_Type.POGO);
    expect_near(length(pogo), 1.2, 0.00001);
    expect_equal(rest_length(pogo), 1.0);

    for 1..240 step(world, 1.0 / 60);
    expect_near(length(pogo), 1, 0.001);
    expect_near(position(body).y, 1, 0.001);
    expect_near(constraint_force(pogo).y, m * 10, 0.01 * m * 10);
    expect_near(impulse(pogo), m * 10 * (1.0 / 240), 0.01 * m * 10 / 240); // per sub-step of 1/240 s
    expect_near(speed(pogo), 0, 0.001);

    // A longer rest length lifts it there.
    set_rest_length(pogo, 1.5);
    set_spring(pogo, 5, 1);
    for 1..240 step(world, 1.0 / 60);
    expect_near(position(body).y, 1.5, 0.001);

    // Half the weight's worth of push: it falls at 5 m/s².
    close(*pogo);
    weak, weak_error := create_joint(world, B2_Pogo_Joint_Def.{
        body_a = ground, body_b = body, normal = .{ 0, 1 }, hertz = 5, damping_ratio = 1, rest_length = 1.5,
        max_compression_force = 0.5 * m * 10, max_tension_force = 0 });
    expect_equal(weak_error, "");
    v0 := linear_velocity(body).y;
    for 1..60 step(world, 1.0 / 60);
    expect_near(linear_velocity(body).y - v0, -5, 0.01);
} @test

// Box2D's explosion: the impulse is impulse_per_length times the shape's width across the line from the center, scaled
// by 1 within `radius` and by (radius + falloff - distance) / falloff beyond, along the line from the center to the
// shape's nearest point. Each body's velocity changes by impulse / mass at once, before any step.
explosion_follows_its_formula :: (t: *Test) {
    world := create_world(.{ gravity = .{ 0, 0 } });
    defer close(*world);
    make_ball :: (world: B2_World, at: Vector2) -> B2_Body {
        b := create_body(world, .{ type = .DYNAMIC, position = at });
        create_shape(b, B2_Circle.{ radius = 0.5 }, .{ density = 1 }); // π/4 kg, 1 m wide
        return b;
    }
    falling_off := make_ball(world, .{ 3, 0 }); // surface 2.5 from the center
    inside := make_ball(world, .{ 0, -0.8 }); // surface 0.3 from the center
    beyond := make_ball(world, .{ 7, 0 }); // 6.5, past radius + falloff
    crate := create_body(world, .{ type = .DYNAMIC, position = .{ -2, 0 } });
    create_shape(crate, make_box(0.5, 0.25), .{ density = 1 }); // 0.5 kg, 0.5 m tall, its face 1.5 from the center
    hidden := make_ball(world, .{ 0, 3 });
    hidden_shapes := shapes(hidden);
    set_filter(hidden_shapes[0], .{ category_bits = 2 });
    array_free(hidden_shapes);
    wall := create_body(world, .{ position = .{ 0, 2 } });
    create_shape(wall, make_box(0.5, 0.5));

    RADIUS :: 1.0;
    FALLOFF :: 4.0;
    PER_LENGTH :: 2.0;
    error := explode(world, .{ mask_bits = 1, radius = RADIUS, falloff = FALLOFF, impulse_per_length = PER_LENGTH });
    expect_equal(error, "");

    ball_mass := PI / 4;
    v := linear_velocity(falling_off);
    expect_near(v.x, PER_LENGTH * 1 * (RADIUS + FALLOFF - 2.5) / FALLOFF / ball_mass, 0.0005);
    expect_near(v.y, 0, 0.0001);
    v = linear_velocity(inside);
    expect_near(v.x, 0, 0.0001);
    expect_near(v.y, -PER_LENGTH * 1 / ball_mass, 0.0005);
    v = linear_velocity(crate);
    expect_near(v.x, -PER_LENGTH * 0.5 * (RADIUS + FALLOFF - 1.5) / FALLOFF / 0.5, 0.0005);
    expect_near(v.y, 0, 0.0001);
    expect_equal(linear_velocity(beyond), Vector2.{ 0, 0 });
    expect_equal(linear_velocity(hidden), Vector2.{ 0, 0 }); // filtered out by mask_bits
    // Each impulse is through the center of mass: no spin.
    expect_near(angular_velocity(falling_off), 0, 0.0001);
    expect_near(angular_velocity(crate), 0, 0.0001);

    // A negative impulse implodes: the same speed, towards the center.
    set_linear_velocity(falling_off, .{ 0, 0 });
    expect_equal(explode(world, .{ position = .{ 0, 0 }, radius = 3, impulse_per_length = -1 }), "");
    expect_near(linear_velocity(falling_off).x, -1 / ball_mass, 0.0005);

    // Box2D's input checks become the error, and nothing moves.
    set_linear_velocity(falling_off, .{ 0, 0 });
    error = explode(world, .{ radius = -1, impulse_per_length = 1 });
    expect(contains(error, "box2d.explode: invalid input"), error);
    expect_equal(linear_velocity(falling_off), Vector2.{ 0, 0 });
    closed: B2_World;
    expect_equal(explode(closed, .{ radius = 1 }), "box2d.explode: the world is zero or closed");
} @test
