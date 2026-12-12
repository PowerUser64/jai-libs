// Box2D's physics against values worked out by hand: free fall, a box at rest, a pendulum's period, ray casts and
// overlaps against known geometry, and the contact and sensor events of a falling ball.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "box2d";

// With no damping, Box2D integrates each sub-step h as v += g h, then x += v h (semi-implicit Euler). After m sub-steps
// from rest, v = m g h and x = x0 + g h² m (m + 1) / 2.
free_fall_follows_semi_implicit_euler :: (t: *Test) {
    world := create_world(.{ gravity = .{ 0, -9.8 } });
    defer close(*world);
    body := create_body(world, .{ type = .DYNAMIC, position = .{ 0, 100 } });
    create_shape(body, B2_Circle.{ radius = 0.25 });

    DT :: 1.0 / 60;
    SUB_STEPS :: 4;
    h := cast(float64) cast(float32) DT / SUB_STEPS;
    for k: 1..90 {
        expect_equal(step(world, DT, SUB_STEPS), "");
        m := cast(float64) (k * SUB_STEPS);
        want_v := -9.8 * m * h;
        want_y := 100 - 9.8 * h * h * m * (m + 1) / 2;
        if !expect_near(linear_velocity(body).y, want_v, 1.0e-4) || !expect_near(position(body).y, want_y, 1.0e-3) {
            print("step %: v % (want %), y % (want %)\n", k, linear_velocity(body).y, want_v, position(body).y, want_y);
            break;
        }
    }
    // After 1.5 s: v = -14.7, and y = 100 - 9.8 * 1.5² / 2 = 88.975, less the 1/2 g h t of semi-implicit Euler.
    expect_near(linear_velocity(body).y, -14.7, 1.0e-3);
    expect_near(position(body).y, 88.975 - 0.5 * 9.8 * (1.0 / 240) * 1.5, 1.0e-3);
    expect_equal(linear_velocity(body).x, 0.0);
    expect_equal(position(body).x, 0.0);
} @test

// Changing the step changes the arithmetic, but not the formula.
free_fall_with_other_steps :: (t: *Test) {
    for sub_steps: int.[1, 2, 8] {
        world := create_world(.{ gravity = .{ 0, -10 } });
        defer close(*world);
        body := create_body(world, .{ type = .DYNAMIC });
        create_shape(body, make_box(0.1, 0.1));
        DT :: 1.0 / 30;
        for 1..30 step(world, DT, sub_steps);
        m := cast(float64) (30 * sub_steps);
        h := cast(float64) cast(float32) DT / sub_steps;
        expect_near(position(body).y, -10 * h * h * m * (m + 1) / 2, 1.0e-3);
        expect_near(linear_velocity(body).y, -10 * m * h, 1.0e-4);
    }
} @test

// A 1 m box dropped on ground whose top is at y = 0 comes to rest with its center at 0.5, within Box2D's linear slop
// of 0.005 m, stops moving, and falls asleep.
box_comes_to_rest_on_the_ground :: (t: *Test) {
    world := create_world();
    defer close(*world);
    ground := create_body(world, .{ position = .{ 0, -1 } });
    create_shape(ground, make_box(20, 1));
    box := create_body(world, .{ type = .DYNAMIC, position = .{ 0, 3 }, rotation = make_rot(0.3) });
    create_shape(box, make_box(0.5, 0.5));

    for 1..600 step(world, 1.0 / 60);
    expect_near(position(box).y, 0.5, 0.005);
    expect_near(abs(angle(box)), 0, 0.001); // it landed tilted and settled flat
    expect_near(length(linear_velocity(box)), 0, 1.0e-3);
    expect(!is_awake(box), "the box should be asleep after ten seconds at rest");
    expect_equal(awake_body_count(world), 0);
    // The ground holds it up with its weight: 1 kg/m² over 1 m², at 10 m/s².
    expect_near(mass(box), 1, 1.0e-5);
} @test

// A small bob on a 1 m arm swings with the small-angle period T = 2π √(L / g), corrected for the bob's own inertia
// (a disc of radius r adds r²/2 to L²) and for the amplitude (θ0²/16). The tolerance, 0.2%, is ten times the remaining
// error of those formulas at θ0 = 0.1 and a third of the frame time.
pendulum_period_matches_the_small_angle_formula :: (t: *Test) {
    G :: 10.0;
    L :: 1.0;
    R :: 0.05;
    THETA0 :: 0.1;
    world := create_world(.{ gravity = .{ 0, -G } });
    defer close(*world);
    pivot := Vector2.{ 0, 10 };
    ground := create_body(world, .{ position = pivot });
    start := pivot + Vector2.{ cast(float) (L * sin(THETA0)), cast(float) (-L * cos(THETA0)) };
    bob := create_body(world, .{ type = .DYNAMIC, position = start, enable_sleep = false });
    create_shape(bob, B2_Circle.{ radius = R });
    def: B2_Revolute_Joint_Def;
    def.body_a = ground;
    def.body_b = bob;
    def.local_frame_b.p = pivot - start;
    joint, error := create_joint(world, def);
    require_equal(error, "");

    DT :: 1.0 / 600;
    crossings: [..] float64;
    defer array_free(crossings);
    previous := position(bob).x;
    for k: 1..6000 {
        step(world, DT, 4);
        x := position(bob).x;
        if previous < 0 && x >= 0 {
            // Interpolate where in the step it crossed.
            array_add(*crossings, (k - 1 + previous / (previous - x)) * DT);
        }
        previous = x;
    }
    require(crossings.count >= 4, tprint("only % crossings", crossings.count));
    measured := (crossings[crossings.count - 1] - crossings[0]) / (crossings.count - 1);
    want := 2 * PI * sqrt((L * L + R * R / 2) / (G * L)) * (1 + THETA0 * THETA0 / 16);
    if !expect_near(measured, want, want * 0.002) print("period % s, formula % s\n", measured, want);
    // The arm stays 1 m long.
    expect_near(length(position(bob) - pivot), L, 1.0e-3);
    expect_near(abs(angle(joint)), 0, 0.11); // never beyond the starting angle
} @test

// Rays against a wall and a circle, with the hit points, normals and fractions worked out by hand.
rays_hit_known_points :: (t: *Test) {
    world := create_world();
    defer close(*world);
    wall := create_body(world, .{ position = .{ 10, 0 } });
    wall_shape := create_shape(wall, make_box(1, 5));
    ball := create_body(world, .{ position = .{ 0, 5 } });
    ball_shape := create_shape(ball, B2_Circle.{ radius = 1 });

    // Along x into the wall, whose face is at x = 9.
    r := cast_ray_closest(world, .{ 0, 0 }, .{ 20, 0 });
    expect(r.hit);
    expect(r.shape == wall_shape);
    expect_near(r.point.x, 9, 1.0e-5);
    expect_near(r.point.y, 0, 1.0e-5);
    expect_equal(r.normal, Vector2.{ -1, 0 });
    expect_near(r.fraction, 0.45, 1.0e-6);

    // Up into the circle, centered at (0, 5) with radius 1.
    r = cast_ray_closest(world, .{ 0, 0 }, .{ 0, 10 });
    expect(r.hit && r.shape == ball_shape);
    expect_near(r.point.y, 4, 1.0e-5);
    expect_near(r.fraction, 0.4, 1.0e-6);

    // Across the circle at y = 5.6: it meets the circle where x = -√(1 - 0.6²) = -0.8, with normal (-0.8, 0.6).
    r = cast_ray_closest(world, .{ -5, 5.6 }, .{ 10, 0 });
    expect(r.hit && r.shape == ball_shape);
    expect_near(r.point.x, -0.8, 1.0e-5);
    expect_near(r.point.y, 5.6, 1.0e-5);
    expect_near(r.normal.x, -0.8, 1.0e-5);
    expect_near(r.normal.y, 0.6, 1.0e-5);
    expect_near(r.fraction, 0.42, 1.0e-6);

    // Too short, and pointing away.
    expect(!cast_ray_closest(world, .{ 0, 0 }, .{ 8.9, 0 }).hit);
    expect(!cast_ray_closest(world, .{ 0, 0 }, .{ -20, 0 }).hit);

    // A filter that excludes the default category sees nothing.
    expect(!cast_ray_closest(world, .{ 0, 0 }, .{ 20, 0 }, .{ mask_bits = 2 }).hit);

    // The same against the shapes alone.
    out := cast_ray(wall_shape, .{ 0, 0 }, .{ 20, 0 });
    expect(out.hit);
    expect_near(out.fraction, 0.45, 1.0e-6);
    expect(test_point(ball_shape, .{ 0.5, 5.5 }));
    expect(!test_point(ball_shape, .{ 0.8, 5.8 })); // 1.13 from the center
    expect_near(closest_point(wall_shape, .{ 0, 2 }).x, 9, 1.0e-5);
} @test

// cast_ray's callback sees every shape on the line, and its return value decides what comes next.
cast_ray_callback_controls_the_search :: (t: *Test) {
    world := create_world();
    defer close(*world);
    for x: float.[3, 6, 9] {
        b := create_body(world, .{ position = .{ x, 0 } });
        create_shape(b, make_box(0.5, 0.5));
    }

    Hits :: struct {
        fractions: [..] float;
        reply: float;
    }
    hits: Hits;
    defer array_free(hits.fractions);
    collect :: (h: *Hits, hit: B2_Ray_Hit) -> float {
        array_add(*h.fractions, hit.fraction);
        return ifx h.reply < 0 then hit.fraction else h.reply;
    }

    // 1: go on to all. The faces are at x = 2.5, 5.5 and 8.5, a tenth of the way per unit.
    hits.reply = 1;
    cast_ray(world, .{ 0, 0 }, .{ 10, 0 }, *hits, collect);
    expect_equal(hits.fractions.count, 3);
    total: float;
    for hits.fractions total += it;
    expect_near(total, 0.25 + 0.55 + 0.85, 1.0e-5);

    // 0: stop at the first one reported.
    hits.fractions.count = 0;
    hits.reply = 0;
    cast_ray(world, .{ 0, 0 }, .{ 10, 0 }, *hits, collect);
    expect_equal(hits.fractions.count, 1);

    // The fraction: keep looking for nearer ones only; the last reported is the nearest.
    hits.fractions.count = 0;
    hits.reply = -1;
    cast_ray(world, .{ 0, 0 }, .{ 10, 0 }, *hits, collect);
    expect(hits.fractions.count >= 1);
    expect_near(hits.fractions[hits.fractions.count - 1], 0.25, 1.0e-5);
} @test

overlap_queries_find_known_shapes :: (t: *Test) {
    world := create_world();
    defer close(*world);
    a := create_body(world, .{ position = .{ 0, 0 } });
    sa := create_shape(a, make_box(1, 1));
    b := create_body(world, .{ position = .{ 5, 0 } });
    sb := create_shape(b, B2_Circle.{ radius = 1 });
    c := create_body(world, .{ position = .{ 20, 0 } });
    create_shape(c, make_box(1, 1));

    found := overlap_aabb(world, .{ .{ -2, -2 }, .{ 4.5, 2 } });
    defer array_free(found);
    expect_equal(found.count, 2); // the box, and the circle's box, which reaches x = 4
    has :: (list: [] B2_Shape, s: B2_Shape) -> bool {
        for list if it == s return true;
        return false;
    }
    expect(has(found, sa) && has(found, sb));

    // A circle of radius 0.5 at (3.4, 0) is 1.6 from the circle's center: no overlap; at (3.6, 0) it's 1.4: overlap.
    away := make_proxy(.[Vector2.{ 3.4, 0 }], 0.5);
    close_by := make_proxy(.[Vector2.{ 3.6, 0 }], 0.5);
    none := overlap_shape(world, away);
    one := overlap_shape(world, close_by);
    defer {
        array_free(none);
        array_free(one);
    }
    expect_equal(none.count, 0);
    expect_equal(one.count, 1);
    if one.count expect(one[0] == sb);

    // Stopping early: the callback's false ends the query.
    count := 0;
    overlap_aabb(world, .{ .{ -100, -100 }, .{ 100, 100 } }, *count, (n: *int, s: B2_Shape) -> bool {
        n.* += 1;
        return false;
    });
    expect_equal(count, 1);
} @test

// A ball dropped 1.5 m: its contact begins at the step in which the gap closes to Box2D's speculative distance of
// 0.02 m, with a hit at the free-fall speed √(2 g d) = 5.477 m/s; it ends once the ball is lifted away.
contact_events_begin_hit_and_end :: (t: *Test) {
    world := create_world(.{ gravity = .{ 0, -10 } });
    defer close(*world);
    ground := create_body(world);
    ground_shape := create_shape(ground, B2_Segment.{ .{ -10, 0 }, .{ 10, 0 } }, .{ enable_contact_events = true, enable_hit_events = true });
    ball := create_body(world, .{ type = .DYNAMIC, position = .{ 0, 2 } });
    ball_shape := create_shape(ball, B2_Circle.{ radius = 0.5 }, .{ enable_contact_events = true, enable_hit_events = true });

    // The step at which the free-fall gap first drops below 0.02, from the formula in the free-fall test.
    h := cast(float64) cast(float32) (1.0 / 60) / 4;
    expected_step := -1;
    for k: 1..100 {
        m := cast(float64) (4 * k);
        if 1.5 - 10 * h * h * m * (m + 1) / 2 < 0.02 {
            expected_step = k + 1;
            break;
        }
    }

    began_at := -1;
    hit_speed: float;
    for k: 1..120 {
        step(world, 1.0 / 60);
        events := contact_events(world);
        for events.begin {
            expect((it.shape_a == ball_shape && it.shape_b == ground_shape) || (it.shape_a == ground_shape && it.shape_b == ball_shape));
            if began_at < 0 began_at = k;
        }
        for events.hit hit_speed = it.approach_speed;
        expect_equal(events.end.count, 0);
    }
    expect(abs(began_at - expected_step) <= 1, tprint("began at step %, expected %", began_at, expected_step));
    expect_near(hit_speed, sqrt(2 * 10 * 1.5), 0.3);
    touching := contacts(ball);
    expect_equal(touching.count, 1);
    array_free(touching);

    // Thrown upwards at 5 m/s, it leaves the ground at once.
    set_linear_velocity(ball, .{ 0, 5 });
    ended := 0;
    for 1..2 {
        step(world, 1.0 / 60);
        for contact_events(world).end {
            expect(it.shape_a == ball_shape || it.shape_b == ball_shape);
            ended += 1;
        }
    }
    expect_equal(ended, 1);
} @test

// A ball falling through a sensor enters it and leaves it.
sensor_events_enter_and_leave :: (t: *Test) {
    world := create_world();
    defer close(*world);
    holder := create_body(world, .{ position = .{ 0, 5 } });
    sensor := create_shape(holder, make_box(2, 1), .{ is_sensor = true, enable_sensor_events = true });
    ball := create_body(world, .{ type = .DYNAMIC, position = .{ 0, 10 } });
    visitor := create_shape(ball, B2_Circle.{ radius = 0.25 }, .{ enable_sensor_events = true });
    expect(is_sensor(sensor) && !is_sensor(visitor));

    entered, left := -1, -1;
    inside_at_entry := 0;
    for k: 1..180 {
        step(world, 1.0 / 60);
        events := sensor_events(world);
        for events.begin if it.sensor == sensor && it.visitor == visitor && entered < 0 {
            entered = k;
            overlaps := sensor_overlaps(sensor);
            inside_at_entry = overlaps.count;
            array_free(overlaps);
        }
        for events.end if it.sensor == sensor && it.visitor == visitor left = k;
    }
    // It reaches the top of the sensor, 6 - 0.25 = 5.75 m... after falling 10 - 6.25 = 3.75 m: t = √(2 · 3.75 / 10).
    expect(entered > 0 && left > entered, tprint("entered at %, left at %", entered, left));
    expect_near(entered / 60.0, sqrt(2 * 3.75 / 10.0), 2.0 / 60);
    expect_equal(inside_at_entry, 1);
} @test

// Body move events name each moving body with its new transform.
body_move_events_report_moving_bodies :: (t: *Test) {
    world := create_world();
    defer close(*world);
    still := create_body(world, .{ type = .DYNAMIC, gravity_scale = 0 });
    create_shape(still, make_box(0.5, 0.5));
    faller := create_body(world, .{ type = .DYNAMIC, position = .{ 5, 0 } });
    create_shape(faller, make_box(0.5, 0.5));
    step(world, 1.0 / 60);
    moves := body_move_events(world);
    seen := false;
    for moves if it.body == faller {
        seen = true;
        expect_equal(it.transform.p, position(faller));
    }
    expect(seen);
} @test

// The pre-solve callback can cancel contacts: the ball it sees falls through the ground, the other stays on it.
pre_solve_can_cancel_contacts :: (t: *Test) {
    world := create_world();
    defer close(*world);
    ground := create_body(world);
    create_shape(ground, make_box(20, 0.5), .{ enable_pre_solve_events = true });
    ghost := create_body(world, .{ type = .DYNAMIC, position = .{ -3, 2 } });
    ghost_shape := create_shape(ghost, B2_Circle.{ radius = 0.5 }, .{ enable_pre_solve_events = true });
    solid := create_body(world, .{ type = .DYNAMIC, position = .{ 3, 2 } });
    create_shape(solid, B2_Circle.{ radius = 0.5 }, .{ enable_pre_solve_events = true });

    State :: struct {
        ghost: B2_Shape;
        calls: int;
        same_context: bool;
    }
    state := State.{ ghost = ghost_shape, same_context = true };
    set_pre_solve(world, *state, (s: *State, a: B2_Shape, b: B2_Shape, m: *B2_Manifold) {
        s.calls += 1;
        if a == s.ghost || b == s.ghost m.point_count = 0;
        // Single-threaded, so this runs in the context that called step: temporary storage works.
        if !tprint("%", s.calls) s.same_context = false;
    });
    for 1..120 step(world, 1.0 / 60);
    expect(state.calls > 0);
    expect(state.same_context);
    if !assert_that(position(ghost).y, less_than(-1)) print("the ghost is at %\n", position(ghost));
    expect_near(position(solid).y, 1, 0.01);

    clear_pre_solve(world);
    calls := state.calls;
    step(world, 1.0 / 60);
    expect_equal(state.calls, calls);
} @test

// The custom filter decides which pairs collide.
custom_filter_decides_pairs :: (t: *Test) {
    world := create_world();
    defer close(*world);
    ground := create_body(world);
    create_shape(ground, make_box(20, 0.5));
    a := create_body(world, .{ type = .DYNAMIC, position = .{ -3, 2 } });
    sa := create_shape(a, make_box(0.5, 0.5), .{ enable_custom_filtering = true });
    b := create_body(world, .{ type = .DYNAMIC, position = .{ 3, 2 } });
    create_shape(b, make_box(0.5, 0.5), .{ enable_custom_filtering = true });

    Pass :: struct {
        through: B2_Shape;
        asked: int;
    }
    pass := Pass.{ through = sa };
    set_custom_filter(world, *pass, (p: *Pass, x: B2_Shape, y: B2_Shape) -> bool {
        p.asked += 1;
        return x != p.through && y != p.through;
    });
    for 1..120 step(world, 1.0 / 60);
    expect(pass.asked > 0);
    if !assert_that(position(a).y, less_than(-1)) print("a is at %\n", position(a));
    expect_near(position(b).y, 1, 0.01);
} @test

// Joints hold what they should: a distance joint its length, a prismatic joint its axis, a weld its pose.
joints_hold_their_constraints :: (t: *Test) {
    world := create_world();
    defer close(*world);
    ground := create_body(world, .{ position = .{ 0, 10 } });

    rope := create_body(world, .{ type = .DYNAMIC, position = .{ 2, 10 } });
    create_shape(rope, B2_Circle.{ radius = 0.1 });
    d, e1 := create_joint(world, B2_Distance_Joint_Def.{ body_a = ground, body_b = rope, length = 2 });
    expect_equal(e1, "");

    slider := create_body(world, .{ type = .DYNAMIC, position = .{ 0, 5 } });
    create_shape(slider, make_box(0.2, 0.2));
    // The axis is the x axis of local_frame_a, here turned to point straight down.
    pdef: B2_Prismatic_Joint_Def;
    pdef.body_a = ground;
    pdef.body_b = slider;
    pdef.local_frame_a = .{ p = .{ 0, -5 }, q = make_rot(-PI / 2) };
    pdef.enable_limit = true;
    pdef.lower_translation = -1;
    pdef.upper_translation = 2;
    p, e2 := create_joint(world, pdef);
    expect_equal(e2, "");

    for 1..240 step(world, 1.0 / 60);
    expect_near(length(d), 2, 0.01);
    expect_near(length(position(rope) - Vector2.{ 0, 10 }), 2, 0.01);
    // It slid down to its upper limit, 2 m along the axis, staying on x = 0.
    expect_near(translation(p), 2, 0.01);
    expect_near(position(slider).y, 3, 0.01);
    expect_near(position(slider).x, 0, 0.001);
    expect_equal(joint_type(p), B2_Joint_Type.PRISMATIC);
    expect(body_a(p) == ground && body_b(p) == slider);

    // A motor drives a wheel at its set speed.
    hub := create_body(world, .{ position = .{ 10, 0 } });
    wheel := create_body(world, .{ type = .DYNAMIC, position = .{ 10, 0 } });
    create_shape(wheel, B2_Circle.{ radius = 0.5 });
    r := create_joint(world, B2_Revolute_Joint_Def.{ body_a = hub, body_b = wheel, enable_motor = true, motor_speed = 3, max_motor_torque = 1000 });
    for 1..30 step(world, 1.0 / 60);
    expect_near(speed(r), 3, 1.0e-3);
    expect_near(angular_velocity(wheel), 3, 1.0e-3);
    set_motor_speed(r, -1);
    for 1..30 step(world, 1.0 / 60);
    expect_near(speed(r), -1, 1.0e-3);

    // Closing a body removes its joints.
    attached := joints(rope);
    expect_equal(attached.count, 1);
    array_free(attached);
    close(*rope);
    expect(!is_valid(d));
} @test
