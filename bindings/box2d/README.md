# box2d

Jai bindings for [Box2D](https://github.com/erincatto/box2d) 3.2.0, Erin Catto's 2D physics engine for games: bodies, shapes, joints, contact and sensor events, ray casts, overlap queries, a character mover, explosions, debug drawing and snapshots. The results are the same, bit for bit, on every platform here.

| Platforms | Linux x64 and ARM64, macOS ARM64 and x64, Windows x64 |
|---|---|
| **License** | MIT: [details](#license) |
| **At run time** | Nothing but the C library (on Linux, glibc 2.35 or later is enough). Box2D is linked into your program |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

## Quick start

```jai
#import "Basic";
#import "Math";
#import "box2d";

main :: () {
    world, error := create_world(.{gravity = .{0, -10}});
    defer close(*world);
    if error { print("%\n", error); exit(1); }

    ground := create_body(world, .{position = .{0, -1}});
    create_shape(ground, make_box(50, 1));   // Its top is at y = 0.

    box := create_body(world, .{type = .DYNAMIC, position = .{0, 4}});
    create_shape(box, make_box(0.5, 0.5), .{density = 1, enable_contact_events = true});

    for 1..120 {
        step(world, 1.0 / 60);
        for contact_events(world).begin print("landed\n");
    }
    print("%\n", position(box));   // about {0, 0.5}
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs box2d` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=box2d&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `box2d/`, or put `box2d/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name box2d --module bindings/box2d --min-release-age 0`, then `jaic modules/box2d/build.jai -interp -- libs box2d`. Then `jacket run`, or compile with `-import_dir modules/box2d/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

[module.jai](module.jai) documents each of these. Types have Box2D's prefix, so `b2WorldId` is `B2_World`. Vectors are `Vector2` from `Math`. Lists that are returned come from `context.allocator`.

**The world**

| Call | What it does |
|---|---|
| `create_world(def)`, `close(*world)` | A world. Closing it closes everything in it |
| `step(world, dt, sub_steps = 4)` | Moves it on |
| `contact_events(world)`, `sensor_events(world)`, `body_move_events(world)`, `joint_events(world)` | What happened in the last step. Good until the next |
| `gravity`, `set_gravity`, `enable_sleeping`, `enable_continuous`, `set_worker_count`, `counts`, `state_hash` | Settings and state |
| `explode(world, def)` | Pushes bodies away |
| `snapshot(world)`, `restore(world, image)`, `create_world_from_snapshot(image)` | The whole state as bytes. Box2D calls this experimental |
| `draw(world, *user, drawer, options)` | Debug drawing, with a procedure of yours for each kind of shape |
| `set_pre_solve`, `set_custom_filter`, and `clear_...` | Callbacks that decide about contacts |

**Bodies and shapes**

| Call | What it does |
|---|---|
| `create_body(world, def)`, `close(*body)` | A `.STATIC`, `.KINEMATIC` or `.DYNAMIC` body |
| `position`, `rotation`, `angle`, `transform`, `linear_velocity`, `angular_velocity`, and `set_...` | Where it is and how it moves |
| `apply_force`, `apply_torque`, `apply_linear_impulse`, `apply_angular_impulse` | Push it |
| `mass`, `mass_data`, `world_center`, `world_point`, `local_point` | Its mass, and points in it |
| `is_awake`, `set_awake`, `enable`, `disable`, `set_bullet`, `set_body_type` | Its state |
| `shapes(body)`, `joints(body)`, `contacts(body)`, `bounds(body)` | What's attached |
| `create_shape(body, geometry, def)`, `close(*shape)` | Adds a `B2_Circle`, `B2_Capsule`, `B2_Segment` or `B2_Polygon` |
| `make_box`, `make_square`, `make_rounded_box`, `make_polygon(points, radius)` | Geometry |
| `friction`, `restitution`, `density`, `filter`, `test_point`, `closest_point`, `sensor_overlaps` | A shape's settings and queries |
| `create_chain(body, def)`, `segments(chain)` | Smooth terrain that's solid from one side |
| `user_data(body, T)`, `set_user_data(body, *t)` | Your own data, with its type. Also for shapes and joints |

**Joints:** `create_joint(world, def)`, where the definition decides the kind.

| Kind | Definition |
|---|---|
| Distance, weld, wheel | `B2_Distance_Joint_Def`, `B2_Weld_Joint_Def`, `B2_Wheel_Joint_Def` |
| Hinge, slider | `B2_Revolute_Joint_Def`, `B2_Prismatic_Joint_Def` |
| Motor, filter | `B2_Motor_Joint_Def`, `B2_Filter_Joint_Def` |
| For characters. Box2D calls these experimental | `B2_Mover_Joint_Def`, `B2_Pogo_Joint_Def` |

Their settings are `enable_motor`, `set_motor_speed`, `enable_limit`, `set_limits`, `enable_spring`, `set_spring` and so on, as each kind has them.

**Queries**

| Call | What it finds |
|---|---|
| `cast_ray_closest(world, origin, translation, filter)`, `cast_ray(...)` with a callback | The nearest hit, or all |
| `cast_shape_closest(world, proxy, translation, filter)`, `cast_shape(...)` | The same for a shape that moves |
| `overlap_aabb(world, aabb)`, `overlap_shape(world, proxy)` | Shapes in an area |
| `cast_mover`, `collide_mover`, `solve_planes`, `clip_vector` | How far a character's capsule can go, what it touches, and where it ends up |

## Good to know

- **IDs:** worlds, bodies, shapes and joints are small IDs. One whose object was closed is no longer `is_valid`, even if its place is used again. **The exception:** after you close a world and make another, an old body's ID can come back to life.
- **Errors:** `step` and what makes things return an `error: string` last, empty if all is well. **Using an object that was closed asserts,** and so does changing the world during a step.
- **Closing** twice is safe. A zero ID is invalid.
- **Callbacks can't change the world.** With one worker, they run in your context. With more, they can run on Box2D's threads and several at once, each in a new context.
- **Threads:** Box2D uses one unless `worker_count` is higher. The results are the same.
- **Units:** one unit is a meter. Moving things work best from 0.1 to 10 m. Things that touch can overlap by 0.005 m or be that far apart.
- **Memory:** Box2D uses `malloc`, and `close` frees it.
- **Messages:** Box2D's warnings go to stdout. `use_box2d_context_logger()` (`use_context_logger()` in the package 3.2.0-1) sends them to `context.logger`.
- **Snapshots:** restoring keeps the IDs of what existed then, and clears its user data. A copy has no user data or callbacks. **An image that's damaged past its header leaves the world unusable:** close it.

## Limits

| Not available | Instead |
|---|---|
| Recording and replay, friction and restitution callbacks, the pre-continuous callback, distance between two shapes, the dynamic tree | They're in the raw C API |
| Box2D on your own job system | The raw C API's task callbacks |
| `#run` | Compile-time code can't call it |

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | A box that falls and comes to rest |
| [queries](examples/queries.jai) | Ray casts and shapes in an area |

## The raw C API

It's in `box2d/c`, without the `b2`: `b2Body_GetPosition` is `C.Body_GetPosition`. IDs and geometry have the same layout there, so they convert by pointer:

```jai,ignore
C :: #import "box2d/c";
C.Body_UpdateMassFromShapes((cast(*C.BodyId) *body).*);
```

**If you give callbacks to it, read [CHANGELOG.md](CHANGELOG.md) first.** Their types were wrong in the package 3.2.0-1.

## Testing

The tests compare with formulas, with geometry worked out by hand, and with the number that Box2D publishes for its own test that all platforms agree. They and the examples pass in CI on all five platforms. [MAINTAINING.md](MAINTAINING.md) has the details, and says how to build the library from source. [CHANGELOG.md](CHANGELOG.md) lists the changes that can break a program.

## License

Box2D is under the MIT License, copyright Erin Catto. A program that you distribute must come with its text, [box2d-LICENSE](vendor/licenses/box2d-LICENSE). The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
