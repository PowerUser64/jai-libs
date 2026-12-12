# box2d for Jai

Bindings for [Box2D](https://github.com/erincatto/box2d) 3.2.0, Erin Catto's 2D rigid-body physics engine: worlds, bodies, shapes, chains, joints, contact and sensor events, ray and shape casts, overlap queries, a character mover, explosions, debug drawing and snapshots. Box2D is compiled from its C sources and linked statically, and its results are the same, bit for bit, on every platform here.

## Quick start

The archive isn't in git. From the root of this repository, `jaic build.jai -interp -- libs box2d` downloads and checks it, into `lib/`. A [package](../../README.md#packages) already has it.

```jai
#import "Basic";
#import "Math";
#import "box2d";

main :: () {
    world, error := create_world(.{gravity = .{0, -10}});
    defer close(*world);
    if error { print("%\n", error); exit(1); }

    ground := create_body(world, .{position = .{0, -1}});
    create_shape(ground, make_box(50, 1));               // top at y = 0

    box := create_body(world, .{type = .DYNAMIC, position = .{0, 4}});
    create_shape(box, make_box(0.5, 0.5), .{density = 1, enable_contact_events = true});

    for 1..120 {
        step(world, 1.0 / 60);                           // 4 sub-steps by default
        for contact_events(world).begin print("landed\n");
    }
    print("%\n", position(box));                         // about {0, 0.5}
}
```

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

Run the examples and tests from here:

```sh
jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && ./examples/hello.bin
jaic examples/queries.jai -import_dir .. -exe examples/queries.bin && ./examples/queries.bin
jacket test
```

`hello` drops a box and prints it coming to rest. `queries` casts rays and finds shapes in an area, with typed user data in the callbacks.

## Getting it into a project

1. Copy this folder, `bindings/box2d/`, into `modules/` beside your program. It needs nothing else.
2. Or point at it: `jaic main.jai -import_dir path/to/jai-libs/bindings`.
3. Or with Jacket: `jacket dep add <this repository> --name box2d --module bindings/box2d`, then `jacket run`.

## What you need

Jacket and the platform's linker, which Jacket uses for every program: Xcode Command Line Tools on macOS, MSVC Build Tools on Windows, and `cc` on Linux. Box2D is C, so there's no C++ runtime. Programs need only libc and libm, and on Linux, libpthread for glibc before 2.34. On Windows the archive is built against the `/MD` CRT, as Jacket's programs are.

## API

Everything from `#import "box2d"`. Vectors are `Vector2` from `Math`, which has Box2D's `b2Vec2` layout, so you'll want `#import "Math"` too. The doc comments in [module.jai](module.jai) have the details, and `jacket doc` renders them.

**Names.** Types take Box2D's own prefix, `B2_`: `B2_World` for `b2WorldId`, `B2_Body_Def` for `b2BodyDef`. Most of them would otherwise be generic (World, Body, Shape, Polygon, Transform), and when two modules export the same type name the first import silently wins. `B2_` is the prefix Box2D users already read in every line of its C API, and short enough for a physics API where types appear constantly. Procedures overload on those types, so they stay plain: `position(body)`, `close(*joint)`. The two taking no arguments are `box2d_version()` and `box2d_has_avx2()`.

| | |
|---|---|
| `create_world(def)`, `close(*world)`, `step(world, dt, sub_steps = 4)` | A world, closed with everything in it. `step` returns an error string |
| `B2_World_Def` | `gravity`, `worker_count` (1), sleeping, continuous collision, contact tuning, `user_data` |
| `gravity`, `set_gravity`, `enable_sleeping`, `enable_continuous`, `awake_body_count`, `counts`, `state_hash`, `set_worker_count` | World settings and state |
| `create_body(world, def)`, `close(*body)` | `B2_Body_Def`: `type` (`.STATIC`, `.KINEMATIC`, `.DYNAMIC`), `position`, `rotation`, velocities, damping, `name`, `user_data`, locks |
| `position`, `rotation`, `angle`, `transform`, `set_transform`, `linear_velocity`, `angular_velocity` and their setters | Where a body is and how it moves |
| `apply_force`, `apply_force_to_center`, `apply_torque`, `apply_linear_impulse`, `apply_linear_impulse_to_center`, `apply_angular_impulse` | Pushing bodies |
| `mass`, `rotational_inertia`, `world_center`, `local_center`, `mass_data`, `set_mass_data`, `world_point`, `local_point`, `world_vector`, `local_vector` | Mass and frames |
| `is_awake`, `set_awake`, `enable_sleep`, `disable`, `enable`, `set_bullet`, `set_body_type`, `gravity_scale`, damping | Body state |
| `user_data(body, T)`, `set_user_data(body, *t)` | Typed user data, also for shapes and joints |
| `shapes(body)`, `joints(body)`, `contacts(body)`, `bounds(body)`, `world_of(body)` | What's attached. Lists come from `context.allocator` |
| `create_shape(body, geometry, def)`, `close(*shape)` | Geometry is a `B2_Circle`, `B2_Capsule`, `B2_Segment` or `B2_Polygon`. `B2_Shape_Def`: `density`, `material` (friction, restitution, ...), `filter`, `is_sensor`, event switches |
| `friction`, `restitution`, `density`, `filter` and setters; `test_point`, `closest_point`, `cast_ray`, `bounds`, `circle`/`capsule`/`segment`/`polygon`, `body_of`, `sensor_overlaps` | Shapes |
| `make_box`, `make_square`, `make_rounded_box`, `make_polygon(points, radius)`, `make_proxy`, `make_rot`, `angle(rot)`, `rotate`, `transform_point` | Geometry. `make_polygon` takes the convex hull and fails for points in a line |
| `compute_mass`, `contains`, `cast_ray` on bare geometry | Without a world |
| `create_chain(body, .{points = ...})`, `segments(chain)`, `close(*chain)` | Smooth one-sided terrain |
| `create_joint(world, def)` | `B2_Distance_Joint_Def`, `B2_Filter_Joint_Def`, `B2_Motor_Joint_Def`, `B2_Mover_Joint_Def`, `B2_Pogo_Joint_Def`, `B2_Prismatic_Joint_Def`, `B2_Revolute_Joint_Def`, `B2_Weld_Joint_Def`, `B2_Wheel_Joint_Def`, each making its own joint type, such as `B2_Revolute_Joint`. These are all nine of Box2D 3.2.0's joint types |
| `close(*joint)`, `body_a`, `body_b`, `joint_type`, `constraint_force`, `constraint_torque`, `wake_bodies` | Any joint |
| `angle`, `speed`, `translation`, `length`, `enable_motor`, `set_motor_speed`, `set_max_motor_torque`, `set_max_motor_force`, `enable_limit`, `set_limits`, `enable_spring`, `set_spring`, ... | Per kind of joint, overloaded on its type |
| `linear_velocity`, `set_linear_velocity`, `max_velocity_force`, `set_max_velocity_force` on a `B2_Mover_Joint`; `length`, `rest_length`, `set_rest_length`, `set_spring`, `speed`, `impulse` on a `B2_Pogo_Joint` | The joints for a dynamic character: a mover drives its velocity with a force limit per axis, and a pogo is the spring it stands on. Box2D marks both experimental |
| `contact_events(world)` | `.begin`, `.end`, `.hit`: slices to loop over with `for`, borrowed until the next step |
| `sensor_events(world)`, `body_move_events(world)`, `joint_events(world)` | The same for sensors, moved bodies and overloaded joints |
| `cast_ray_closest(world, origin, translation, filter)` | The nearest hit, as a `B2_Ray_Result` with `.hit` |
| `cast_ray(world, origin, translation, *user, callback)` | Every hit; the callback's return value clips or ends the ray |
| `overlap_aabb(world, aabb)`, `overlap_shape(world, proxy)` | The shapes in an area, as a list or through a callback |
| `cast_shape_closest(world, proxy, translation, filter)`, `cast_shape(world, proxy, translation, *user, callback)` | A shape swept through the world: the nearest hit, or every hit as for `cast_ray`. `cast_shape(geometry, proxy, translation)` does it against bare geometry, and `make_proxy(points, radius, position, rotation)` places a proxy |
| `cast_mover(world, capsule, translation)`, `collide_mover(world, capsule)`, `solve_planes(target_delta, planes)`, `clip_vector(v, planes)` | The kinematic character mover: how far a capsule can go, the `B2_Collision_Plane`s it touches (also through a callback, with the shape), where it ends up, and its velocity clipped against them |
| `explode(world, def)` | `B2_Explosion_Def`: `position`, `radius`, `falloff`, `impulse_per_length`, `mask_bits`. Returns an error string |
| `draw(world, *user, drawer, options)` | Debug drawing: `B2_Debug_Draw(T)` holds a procedure per primitive, given typed geometry (`B2_Circle`, `B2_Capsule`, `B2_Segment`, polygon vertices with their `B2_Transform`, `B2_AABB`, text), each optional. `B2_Draw_Options` picks what's drawn |
| `snapshot(world)`, `restore(world, image)`, `create_world_from_snapshot(image)` | The world's whole state as bytes from `context.allocator`, to put back or copy. Box2D marks the format experimental |
| `set_pre_solve(world, *user, callback)`, `set_custom_filter(world, *user, callback)` and their `clear_` | Contact callbacks, with typed user data |
| `use_box2d_context_logger()` | Box2D's warnings to `context.logger` |

Things worth knowing:

- **Ids.** Worlds, bodies, shapes, chains and joints are small ids, copied freely, with a generation count: an id whose object was closed tests false with `is_valid`, even after its slot is reused. The exception is across worlds: Box2D's body ids don't record which world generation they came from, so closing a world and making another can bring an old body id back to life. Compare ids with `==`.
- **Errors.** Procedures that make things (`create_world`, `create_body`, `create_shape`, `create_chain`, `create_joint`, `make_polygon`, `make_proxy`) and `step` return an `error: string` last, empty on success, in temporary storage. Box2D's own input checks are kept, and their message becomes the error: a NaN gravity gives `box2d.create_world: invalid input: b2IsValidVec2( def->gravity ) in b2CreateWorld`. Everything that reads or changes an existing object asserts that its id is valid, and that the world isn't mid-step where Box2D forbids changes, since Box2D, built without its own assertions as upstream's release builds are, would otherwise read whatever is in the slot.
- **Zero values and closing.** A zero `B2_World`, `B2_Body` or any other id is invalid: making things in or on it is an error, and `close` on it does nothing. `close` zeroes the id and is safe twice. Closing a world closes everything in it; closing a body closes its shapes and joints.
- **Memory.** Box2D allocates with its own aligned `malloc`, not `context.allocator`. This module keeps a small record for each world from `context.allocator` as it was at `create_world`, freed by `close`. Lists it returns (`shapes`, `overlap_aabb`, ...) come from `context.allocator`; events are borrowed from the world until its next step.
- **Callbacks.** `cast_ray`, `cast_shape`, `overlap_aabb`, `overlap_shape`, `collide_mover` and `draw` call back during the call, in your context. `set_pre_solve` and `set_custom_filter` call back during `step` (and a custom filter during `create_shape`): in the context that called it when the world has one worker, and in a fresh context with its own temporary storage when it has more, since the call may then be on one of Box2D's threads, and at the same time as itself. Callbacks can't change the world: `step` and `create_body` from inside one return an error. No callback runs at compile time.
- **Threads.** Single-threaded by default. `worker_count` above 1 makes Box2D start that many threads of its own, with the same results. The raw API's task callbacks, for running Box2D on your own job system, are available through `C`.
- **Determinism.** Box2D is written to give the same results on every platform. The archive is built as upstream's CMake build is: no fused multiply-add (`-ffp-contract=off`, and MSVC's `/fp:precise`), single precision. `make_rot` and `angle` use Box2D's own cosine, sine and arctangent, which are the same everywhere and within 0.002 of the true ones.
- **SIMD.** SSE2 on x64 and NEON on arm64, which every CPU of those kinds has. One file, Box2D's eight-wide contact solver, is compiled for AVX2, and Box2D calls it only when `cpuid` says the CPU has AVX2. The two widths give identical results, which a test checks.
- **Units.** One length unit per meter, and the world defaults assume it. Box2D works best for moving objects from 0.1 to 10 m.
- **Logging.** Box2D's warnings go to stdout as `Box2D: ...`, or, after `use_box2d_context_logger()`, to `context.logger` as `.WARNING`. While a `create_*` call runs, its warning becomes that call's error instead. This module logs nothing itself.
- **Casts and the slop.** A shape cast or mover cast ends touching, within Box2D's linear slop of 0.005 m: a proxy with a radius ends that far into the surface, one without stops that far short of it. `solve_planes` likewise leaves the mover 0.005 m into each plane, so that it stays in contact.
- **Mover planes.** Box2D 3.2.0's `b2World_CollideMover` gives each plane's point in the shape's body frame, though its header says the query's frame; this module converts it to world coordinates.
- **Snapshots.** Restoring in place keeps every id from that world valid for the objects that existed at the snapshot, nulls their user data, and keeps the world's user data and callbacks. A copy made with `create_world_from_snapshot` has the original's slots, so it steps identically, but no user data or callbacks. An image Box2D rejects leaves the world as it was; one damaged past its header leaves it unusable, to be closed.
- **`for`.** Events are slices, so `for contact_events(world).begin` works with any import, plain or named.
- **Not wrapped.** Box2D's recording and replay, the friction and restitution callbacks, the pre-continuous callback, the pairwise `b2CastShape` and distance queries, and the dynamic tree are reachable through `C`.

### The raw C API

It's private to the module, so that plain imports stay clean. To reach it, import it under a name you choose. Ids and the geometry types have the C layout, which a compile-time check confirms field by field, so they convert by pointer:

```jai
C :: #import "box2d/c";
C.Body_UpdateMassFromShapes((cast(*C.BodyId) *body).*);
```

Names drop the `b2` prefix: `b2Body_GetPosition` is `C.Body_GetPosition`, and `b2Vec2` is `Vector2`.

**Changed after 3.2.0-1: callbacks.** The raw module declared every callback parameter, and the four callback fields of `WorldDef`, as a pointer to a procedure variable (`*C.OverlapResultCallbackFcn`), where C has a function pointer. Passing a pointer to a variable, as that asked for, crashed. They're now `C.OverlapResultCallbackFcn` and so on, and the task given to `enqueueTask` is a `C.TaskCallbackFcn` to call as it is. If you use `C`:

- **A procedure for `enqueueTask` has to change its own parameter**, or it no longer compiles: `task: *C.TaskCallbackFcn` becomes `task: C.TaskCallbackFcn`, and a cast of `task` before calling it goes: `task(task_context);`.
- Variables, fields and parameters of yours declared as `*C.SomeCallbackFcn` become `C.SomeCallbackFcn`.
- Code that passed `*my_callback_variable` has to pass `my_callback_variable`.
- Code that passed `xx my_callback` still compiles. Drop the `xx`, so that the compiler checks the procedure's type: with it, an `enqueueTask` procedure of the old type isn't noticed.

Code that uses only this module's own procedures doesn't change for this.

**Changed after 3.2.0-1: one name.** `use_context_logger` is `use_box2d_context_logger`, because sqlite's and onnxruntime's modules had a procedure of that name too.

### Compile time

The archive is linked `,no_dll`, and no shared build is provided, so `#run` can't call Box2D. It can never silently load a system `libbox2d` instead.

## Platforms

| Platform | Status |
|---|---|
| linux-x64 | Ran: all tests and examples, locally on Jacket 0.44.0 and on a source checkout of that time. Upstream's determinism hash matched. On Jacket 0.45.0, all tests and examples ran in CI on all five (integration run 48505388574) |
| linux-arm64 | Ran under qemu with an archive cross-built by Zig: all tests and examples. Upstream's determinism hash matched |
| macos-arm64, macos-x64, windows-x64 | Archives built, and tests and examples run, by CI |

## How it was checked

The tests in `tests/`, all with nothing downloaded:

- **Upstream's cross-platform determinism test**, ported from `test/test_determinism.c` and `shared/determinism.c`: 80 hinged boxes fall and go to sleep, and the djb2 hash of their transforms must equal the `0x465F3DF4` at step 299 that upstream publishes for single precision. It runs with one thread, with 2, 3, 4 and 8 of Box2D's threads, and, where the CPU has AVX2, with the SSE2 fallback forced, where a 300-body pile must also hash identically at both widths every step. On arm64 that last test skips itself, there being no AVX2.
- **Free fall** against the semi-implicit Euler formula, x = x0 + g h² m (m + 1) / 2 after m sub-steps of h, at every step and for several sub-step counts.
- **A box at rest** on the ground with its center at 0.5 m, within Box2D's 0.005 m slop, asleep.
- **A pendulum's period** against T = 2π √(L / g), corrected for the bob's inertia and for amplitude, within 0.2%.
- **Ray casts and overlaps** against geometry worked out by hand: hit points, normals and fractions on boxes and circles, a ray across a circle at (-0.8, 5.6) with normal (-0.8, 0.6), filters, the callback's clipping, proxies on either side of a shape's edge.
- **Contact events**: the begin step predicted from the free-fall formula and Box2D's 0.02 m speculative distance, a hit at √(2 g d), and the end when the ball is thrown off. Sensor entry at the free-fall time, body move events, pre-solve cancelling a contact, a custom filter.
- **Joints**: a distance joint keeps its length, a prismatic joint stops at its limit on its axis, a revolute motor reaches its speed. A mover joint at F newtons on 1 kg gains F m/s each second until its target, on each axis separately; a pogo joint holds its rest length with a force of m g, and with half that allowed, lets the body fall at g / 2.
- **Shape casts** (`casts_and_movers.jai`): circles and boxes swept at a wall and at bare geometry hit after the gap worked out by hand, plus or minus Box2D's 0.005 m slop, within its stated tolerance of a quarter of that; a proxy turned 45 degrees; filters; the callback's clipping; a proxy starting inside.
- **The character mover**: a capsule cast onto the ground stops after 1 m less its radius plus the slop; the planes `collide_mover` finds for a capsule 0.1 m into a floor and 0.3 m into a wall have those offsets and normals; `solve_planes` on them gives (-0.3 + slop, 0.1 - slop), and on a 45-degree slope slides along it; soft planes stop at their push limit; `clip_vector` removes only the part into each plane.
- **Explosions**: four bodies at worked-out distances get impulse_per_length × width × (radius + falloff - distance) / falloff, divided by their mass, away from the center, as Box2D's source computes it; one beyond the falloff and one filtered out get nothing; a negative impulse pulls in; a negative radius is an error.
- **Snapshots**: a pile of boxes restored mid-fall comes back bit for bit, with the same state hash, and steps exactly as before; a copy made from the snapshot does too; ids, user data and junk images behave as documented.
- **Debug drawing**: each shape reaches its own procedure, typed, with its transform or in world coordinates, its custom color, names and bounds when asked, and only what's inside the drawing bounds.
- **The wrapper**: zero values, closing twice, stale ids after a slot is reused, every error path with its message, 128 worlds and then an error, callbacks that try to change the world, defaults equal to Box2D's `b2Default*Def()` field by field, enums, `Vector2` through C by value, masses and inertias, chains, the logger.

Linked with every other binding in this repository in one program, on linux-x64: it ran and passed, with no symbol clashes. Box2D's global symbols all begin with `b2`.

## Maintainers

`tools/build_libs.jai` replaces upstream's CMake: it downloads the release tarball with a pinned SHA-256, names the sources, and compiles them with `compile_c`, so CMake isn't used at all. It does nothing if the archive exists, unless given `-- force`.

| Platform | Needs |
|---|---|
| Linux | `cc` and `ar` |
| macOS | Xcode Command Line Tools |
| Windows | A Visual Studio prompt (`cl`, `lib`), for `/std:c17` |

The published archives were built by the `publish-prebuilts` workflow: the Linux ones on Ubuntu 22.04, which sets their glibc floor. On linux-x64, packages after 3.2.0-1 also link without libgcc, as the official Jai compiler links: that archive has its own `__popcountdi2`. `tools/build_libs.jai` has a cross-build mode; see the top of that file.

```sh
jaic tools/build_libs.jai -interp -- force     # the archive
jaic tools/generate.jai -interp                # c/module.jai, from vendor/include/box2d/box2d.h
```

`generate.jai` patches what the generator gets wrong: `b2Vec2` becomes `Vector2`, the extern `b2_lengthUnitsPerMeter` gets its `#elsewhere`, and callback parameters named `context` are renamed.

## License

Box2D is under the **MIT License**, copyright Erin Catto, as its [LICENSE](vendor/licenses/box2d-LICENSE) says; every source file carries `SPDX-License-Identifier: MIT`. Nothing else is in the archive. Programs that include it must keep that copyright notice and permission notice with copies of the software. This README states no license for the bindings themselves.
