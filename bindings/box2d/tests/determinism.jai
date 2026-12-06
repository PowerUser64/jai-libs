// Upstream's cross-platform determinism test (box2d/test/test_determinism.c and shared/determinism.c, v3.2.0), ported
// to this module's API: 80 hinged boxes fall onto the ground and go to sleep, and the hash of where they end up must
// be the one upstream publishes for single precision, on every platform, at every SIMD width and with any number of
// workers. Its arithmetic is copied step for step, in float32, so that the scene is the same to the last bit.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "box2d";

EXPECTED_SLEEP_STEP :: 299;
EXPECTED_HASH :: 0x465F3DF4;

Falling_Hinges :: struct {
    bodies: [..] B2_Body;
    step_count: int;
    sleep_step := -1;
    hash: u32;
}

// shared/determinism.c, CreateFallingHinges.
create_falling_hinges :: (world: B2_World) -> Falling_Hinges {
    {
        ground := create_body(world, .{ position = .{ 0, -1 } });
        create_shape(ground, make_box(40, 1));
    }

    column_count := 4;
    row_count := 20;
    data: Falling_Hinges;

    h: float = 0.25;
    box := make_square(h);

    b2_pi := cast(float) PI64; // B2_PI, 3.14159265359f, rounds to the same float
    def: B2_Revolute_Joint_Def;
    def.enable_limit = true;
    def.lower_angle = -0.1 * b2_pi;
    def.upper_angle = 0.2 * b2_pi;
    def.enable_spring = true;
    def.hertz = 1;
    def.damping_ratio = 1;
    def.enable_motor = true;
    def.max_motor_torque = 0.25;
    def.local_frame_a.p = .{ -h, h };
    def.local_frame_b.p = .{ -h, -h };
    def.constraint_hertz = 60;
    def.constraint_damping_ratio = 0;
    def.draw_scale = 0.5;

    offset: float = 0.4 * h;
    dx: float = 10 * h;
    x_base: float = -0.5 * dx * (cast(float) column_count - 1.0);

    for j: 0..column_count - 1 {
        x: float = x_base + cast(float) j * dx;
        previous: B2_Body;
        for i: 0..row_count - 1 {
            fi := cast(float) i;
            body_def: B2_Body_Def;
            body_def.type = .DYNAMIC;
            body_def.position.x = x + offset * fi;
            body_def.position.y = h + 2.0 * h * fi;
            // This tests the deterministic cosine and sine.
            angle: float = ifx i & 1 == 0 then -0.1 else 0.1;
            body_def.rotation = make_rot(angle);
            body, error := create_body(world, body_def);
            assert(error == "", error);

            if i & 1 == 0 {
                previous = body;
            } else {
                def.body_a = previous;
                def.body_b = body;
                _, joint_error := create_joint(world, def);
                assert(joint_error == "", joint_error);
                previous = .{};
            }
            create_shape(body, box);
            array_add(*data.bodies, body);
        }
    }
    assert(data.bodies.count == column_count * row_count);
    return data;
}

// shared/determinism.c, UpdateFallingHinges: once nothing moves, hash every body's transform with djb2, as b2Hash does.
update_falling_hinges :: (world: B2_World, data: *Falling_Hinges) -> done: bool {
    if data.hash == 0 && body_move_events(world).count == 0 {
        assert(awake_body_count(world) == 0);
        hash: u32 = 5381; // B2_HASH_INIT
        for data.bodies {
            t := transform(it);
            bytes := cast(*u8) *t;
            for k: 0..size_of(B2_Transform) - 1 hash = (hash << 5) + hash + bytes[k];
        }
        data.hash = hash;
        data.sleep_step = data.step_count;
    }
    data.step_count += 1;
    return data.hash != 0;
}

run_falling_hinges :: (worker_count: int, sse2_fallback := false) -> sleep_step: int, hash: u32 {
    world, error := create_world(.{ worker_count = worker_count });
    assert(error == "", error);
    defer close(*world);
    use_sse2_fallback(world, sse2_fallback);
    data := create_falling_hinges(world);
    defer array_free(data.bodies);
    time_step: float = 1;
    time_step /= 60;
    for 1..1000 {
        step(world, time_step, 4);
        if update_falling_hinges(world, *data) break;
    }
    return data.sleep_step, data.hash;
}

check :: (sleep_step: int, hash: u32, what: string) {
    if sleep_step != EXPECTED_SLEEP_STEP || hash != EXPECTED_HASH {
        print("  %: sleep step % hash 0x% (want % and 0x%)\n", what, sleep_step, formatInt(hash, base = 16), EXPECTED_SLEEP_STEP, formatInt(EXPECTED_HASH, base = 16));
    }
    expect_equal(sleep_step, EXPECTED_SLEEP_STEP);
    expect_equal(hash, cast(u32) EXPECTED_HASH);
}

// test_determinism.c, CrossPlatformTest.
cross_platform_hash_matches_upstream :: (t: *Test) {
    sleep_step, hash := run_falling_hinges(1);
    check(sleep_step, hash, "one thread");
} @test

// test_determinism.c, MultithreadingTest and BuiltInSchedulerTest: Box2D's own threads give the same result.
hash_is_the_same_with_workers :: (t: *Test) {
    for workers: int.[2, 3, 4, 8] {
        sleep_step, hash := run_falling_hinges(workers);
        check(sleep_step, hash, tprint("% workers", workers));
    }
} @test

// shared/determinism.c's bounce pile, from test_determinism.c's SIMDWidthTest.
create_bounce_pile :: (worker_count: int, sse2_fallback: bool) -> B2_World {
    world := create_world(.{ worker_count = worker_count });
    use_sse2_fallback(world, sse2_fallback);
    ground := create_body(world);
    create_shape(ground, B2_Segment.{ .{ -40, 0 }, .{ 40, 0 } }, .{ material = .{ tangent_speed = 0.5 } });

    box := make_rounded_box(0.4, 0.3, 0.05);
    circle := B2_Circle.{ .{ 0, 0 }, 0.35 };
    for i: 0..299 {
        column := i % 30;
        row := i / 30;
        body_def: B2_Body_Def;
        body_def.type = .DYNAMIC;
        body_def.position = .{ -15.0 + 1.0 * cast(float) column + 0.1 * cast(float) (row % 2), 1.0 + 0.9 * cast(float) row };
        body_def.rotation = make_rot(0.3 * cast(float) i);
        body := create_body(world, body_def);

        shape_def: B2_Shape_Def;
        shape_def.material.restitution = ifx i % 3 == 0 then 0.0 else 0.25 * cast(float) (i % 5);
        shape_def.material.friction = 0.2 + 0.1 * cast(float) (i % 7);
        shape_def.material.rolling_resistance = ifx i % 4 == 0 then 0.1 else 0.0;
        shape_def.enable_hit_events = i % 2 == 0;
        if i % 3 == 1 create_shape(body, circle, shape_def);
        else create_shape(body, box, shape_def);
    }
    return world;
}

// test_determinism.c, SIMDWidthTest: solving four contacts at a time and eight at a time give bitwise identical
// worlds. Only where the CPU has AVX2, since otherwise both are four.
simd_widths_agree :: (t: *Test) {
    if !box2d_has_avx2() {
        skip(t, "this CPU has no AVX2, so Box2D solves four contacts at a time either way");
        return;
    }
    for workers: int.[1, 4] {
        sleep_step, hash := run_falling_hinges(workers, sse2_fallback = true);
        check(sleep_step, hash, tprint("SSE2 fallback, % workers", workers));

        narrow := create_bounce_pile(workers, true);
        wide := create_bounce_pile(workers, false);
        defer {
            close(*narrow);
            close(*wide);
        }
        for k: 1..300 {
            step(narrow, 1.0 / 60, 4);
            step(wide, 1.0 / 60, 4);
            if !expect_equal(state_hash(narrow), state_hash(wide)) {
                print("  diverged at step % with % workers\n", k, workers);
                break;
            }
        }
    }
} @test
