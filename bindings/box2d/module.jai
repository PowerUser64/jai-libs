// Box2D: 2D rigid-body physics. Make a world, add bodies, give them shapes, join them with joints, and step the world
// forward in time; then read where everything went, which contacts began and ended, and what a ray or an area hits.
//
// ```jai
// #import "Math";
// world, error := create_world(.{ gravity = .{ 0, -10 } });
// defer close(*world);
// assert(error == "");
//
// ground := create_body(world, .{ position = .{ 0, -1 } });
// create_shape(ground, make_box(50, 1));
//
// box := create_body(world, .{ type = .DYNAMIC, position = .{ 0, 4 } });
// create_shape(box, make_box(0.5, 0.5));
//
// for 1..120 step(world, 1.0 / 60);
// assert(abs(position(box).y - 0.5) < 0.01); // resting on the ground, whose top is at y = 0
// ```
//
// Memory: Box2D allocates every world and everything in it with its own aligned `malloc`, not `context.allocator`, and
// [close] on the world frees all of it; this module's small per-world record comes from `context.allocator` as it was
// at [create_world], and lists it returns, such as [shapes], come from `context.allocator` when called.
//
// Names: types carry Box2D's own prefix, as `B2_World` for `b2WorldId`, since most of them (World, Body, Shape,
// Polygon, Transform) are generic and would otherwise clash with other modules; procedures overload on those types.
// Vectors are `Vector2` from `Math`, which has b2Vec2's layout. Single precision, one length unit per meter.
//
// Handles: [B2_World], [B2_Body], [B2_Shape], [B2_Chain] and the joints are small ids that may be copied freely. Each
// has a generation count, so an id whose object was closed tests false with [is_valid], and is never mistaken for a
// later object in its slot, except across worlds: closing a world and making another can bring an old body id back to
// life. Procedures that make things return an error; those that read or change an object assert that its id is valid,
// since Box2D itself, built without its assertions, would read whatever is in the slot.
//
// Threads: one by default. `B2_World_Def.worker_count` above 1 runs each step on Box2D's own threads, which is still
// deterministic.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "box2d/c";`, which is the module this one
// uses. Ids and the geometry types have the C layout, so `(cast(*C.BodyId) *body).*` is the C id of a [B2_Body].

#import "Basic";
#import "Math";

#load "raw.jai";

// ---- Values ---------------------------------------------------------------------------------------------------------

// A rotation, as the cosine and sine of its angle. The zero value is no rotation. Make one with [make_rot], read the
// angle back with [angle].
B2_Rot :: struct {
    c: float = 1;
    s: float;
}

// A position and a rotation: where a body is. Apply it to a point with [transform_point].
B2_Transform :: struct {
    p: Vector2;
    q: B2_Rot;
}

// An axis-aligned box, from its lowest to its highest corner.
B2_AABB :: struct {
    lower_bound: Vector2;
    upper_bound: Vector2;
}

// A circle, in the body's frame.
B2_Circle :: struct {
    center: Vector2;
    radius: float;
}

// Two half circles joined by a rectangle: the set of points within `radius` of the segment from `center1` to `center2`.
B2_Capsule :: struct {
    center1: Vector2;
    center2: Vector2;
    radius: float;
}

// A line segment. As a shape it has no area, so it suits static ground.
B2_Segment :: struct {
    point1: Vector2;
    point2: Vector2;
}

// A convex polygon of up to 8 vertices in counter-clockwise order, with `radius` rounding its corners. Make one with
// [make_box] or [make_polygon] rather than filling it in: the normals and centroid must agree with the vertices.
B2_Polygon :: struct {
    vertices: [8] Vector2;
    normals: [8] Vector2;
    centroid: Vector2;
    radius: float;
    count: s32;
}

// A convex point cloud with a radius, for [overlap_shape]. Make one with [make_proxy].
B2_Shape_Proxy :: struct {
    points: [8] Vector2;
    count: s32;
    radius: float;
}

// Mass, center of mass in the body's frame, and rotational inertia about the center of mass.
B2_Mass_Data :: struct {
    mass: float;
    center: Vector2;
    rotational_inertia: float;
}

// Which shapes collide. Two shapes collide when each one's `category_bits` meets the other's `mask_bits`, unless they
// share a `group_index`: a positive one always collides, a negative one never does. The default collides with all.
B2_Filter :: struct {
    category_bits: u64 = 1;
    mask_bits: u64 = 0xFFFF_FFFF_FFFF_FFFF;
    group_index: s32;
}

// Which shapes a query sees: those whose category meets `mask_bits` and whose mask meets `category_bits`.
B2_Query_Filter :: struct {
    category_bits: u64 = 1;
    mask_bits: u64 = 0xFFFF_FFFF_FFFF_FFFF;
}

// How a surface behaves in contact. Two shapes combine their frictions as the square root of the product, and their
// restitutions as the larger.
B2_Surface_Material :: struct {
    friction: float = 0.6;
    restitution: float; // 0 doesn't bounce, 1 bounces back as fast as it came.
    rolling_resistance: float; // Slows rolling circles and capsules.
    tangent_speed: float; // Makes the surface act as a conveyor belt.
    user_material_id: u64; // Yours, for the raw API's friction and restitution callbacks.
    custom_color: u32; // Yours, for debug drawing.
}

// One point of a contact. Anchors are relative to each body's center of mass.
B2_Manifold_Point :: struct {
    anchor_a: Vector2;
    anchor_b: Vector2;
    separation: float; // Negative when the shapes overlap.
    normal_impulse: float;
    tangent_impulse: float;
    total_normal_impulse: float; // Over all sub-steps, including those where the shapes separated.
    normal_velocity: float; // Relative velocity along the normal: negative when approaching.
    base_separation: float;
    id: u16;
    persisted: bool; // True if this point was in the contact on the last step too.
}

// Where two shapes touch: a normal from shape A to shape B, and up to two points.
B2_Manifold :: struct {
    normal: Vector2;
    rolling_impulse: float;
    points: [2] B2_Manifold_Point;
    point_count: s32;
}

// ---- Ids ------------------------------------------------------------------------------------------------------------

// A world. Make one with [create_world] and release it, with everything in it, with [close]. Ids are opaque.
B2_World :: struct {
    index1: u16;
    generation: u16;
}

// A rigid body. Make one with [create_body]. The world owns it: [close] removes it early, with its shapes and joints.
B2_Body :: struct {
    index1: s32;
    world0: u16;
    generation: u16;
}

// A shape attached to a body. Make one with [create_shape].
B2_Shape :: struct {
    index1: s32;
    world0: u16;
    generation: u16;
}

// A chain of segments attached to a body, for smooth terrain. Make one with [create_chain].
B2_Chain :: struct {
    index1: s32;
    world0: u16;
    generation: u16;
}

// Any joint. The kinds, such as [B2_Revolute_Joint], convert to it, so [close] and [body_a] take any of them.
B2_Joint :: struct {
    index1: s32;
    world0: u16;
    generation: u16;
}

// A contact between two shapes, as named in contact events. It may end at any step: check it with [is_valid].
B2_Contact :: struct {
    index1: s32;
    world0: u16;
    padding: s16;
    generation: u32;
}

operator == :: (a: B2_World, b: B2_World) -> bool {
    return a.index1 == b.index1 && a.generation == b.generation;
}

operator == :: (a: B2_Body, b: B2_Body) -> bool {
    return a.index1 == b.index1 && a.world0 == b.world0 && a.generation == b.generation;
}

operator == :: (a: B2_Shape, b: B2_Shape) -> bool {
    return a.index1 == b.index1 && a.world0 == b.world0 && a.generation == b.generation;
}

operator == :: (a: B2_Chain, b: B2_Chain) -> bool {
    return a.index1 == b.index1 && a.world0 == b.world0 && a.generation == b.generation;
}

operator == :: (a: B2_Joint, b: B2_Joint) -> bool {
    return a.index1 == b.index1 && a.world0 == b.world0 && a.generation == b.generation;
}

// A body that doesn't move (`.STATIC`), moves only as you set its velocity (`.KINEMATIC`), or moves under forces and
// contacts (`.DYNAMIC`).
B2_Body_Type :: enum u32 {
    STATIC :: 0;
    KINEMATIC :: 1;
    DYNAMIC :: 2;
}

// The geometry of a [B2_Shape].
B2_Shape_Type :: enum u32 {
    CIRCLE :: 0;
    CAPSULE :: 1;
    SEGMENT :: 2;
    POLYGON :: 3;
    CHAIN_SEGMENT :: 4;
}

// The kind of a [B2_Joint].
B2_Joint_Type :: enum u32 {
    DISTANCE :: 0;
    FILTER :: 1;
    MOTOR :: 2;
    MOVER :: 3;
    POGO :: 4;
    PRISMATIC :: 5;
    REVOLUTE :: 6;
    WELD :: 7;
    WHEEL :: 8;
}

// ---- Library --------------------------------------------------------------------------------------------------------

// The version of Box2D in the archive.
//
// ```jai
// #import "Math";
// major, minor := box2d_version();
// assert(major == 3 && minor == 2);
// ```
box2d_version :: () -> major: int, minor: int, revision: int {
    v := C.GetVersion();
    return v.major, v.minor, v.revision;
} @UseResult

// True if this CPU has AVX2, in which case Box2D solves contacts eight at a time instead of four. Results are the same.
box2d_has_avx2 :: () -> bool {
    return C.IsAVX2Available();
} @UseResult

// Sends Box2D's warnings to `context.logger` as `.WARNING`, from now on and process-wide, instead of to stdout, where
// they go by default. Box2D warns, for example, when the raw API gives it a NaN or a negative friction.
use_box2d_context_logger :: () {
    log_target = context.logger;
    log_target_data = context.logger_data;
    install_log_hook();
}

// ---- Worlds ---------------------------------------------------------------------------------------------------------

// How to make a world. Lengths are in meters, times in seconds.
B2_World_Def :: struct {
    gravity := Vector2.{ 0, -10 };
    restitution_threshold: float = 1; // Slower approaches than this don't bounce, in m/s.
    restitution_iterations: s32 = 2;
    enable_restitution_propagation := false;
    hit_event_threshold: float = 1; // Slower approaches than this make no hit event, in m/s.
    contact_hertz: float = 30; // Stiffness of contacts.
    contact_damping_ratio: float = 10;
    contact_speed: float = 3; // Fastest that overlapping shapes are pushed apart, in m/s.
    maximum_linear_speed: float = 400; // In m/s.
    enable_sleep := true; // Bodies at rest stop being simulated until something touches them.
    enable_continuous := true; // Fast dynamic bodies don't pass through static ones.
    worker_count := 1; // Threads per step, up to 32. Above 1, Box2D starts its own.
    user_data: *void; // Yours. Read it back with [user_data].
}

// Makes a world. Pair it with [close], which is safe even when this fails. Fails for values Box2D rejects, such as a
// NaN gravity, or when 128 worlds are open at once.
create_world :: (def := B2_World_Def.{}) -> B2_World, error: string {
    if def.worker_count < 1 return .{}, tprint("box2d.create_world: worker_count is %; it must be at least 1", def.worker_count);
    install_log_hook();
    c := C.DefaultWorldDef();
    c.gravity = def.gravity;
    c.restitutionThreshold = def.restitution_threshold;
    c.restitutionIterations = def.restitution_iterations;
    c.enableRestitutionPropagation = def.enable_restitution_propagation;
    c.hitEventThreshold = def.hit_event_threshold;
    c.contactHertz = def.contact_hertz;
    c.contactDampingRatio = def.contact_damping_ratio;
    c.contactSpeed = def.contact_speed;
    c.maximumLinearSpeed = def.maximum_linear_speed;
    c.enableSleep = def.enable_sleep;
    c.enableContinuous = def.enable_continuous;
    c.workerCount = cast(s32) min(def.worker_count, C.MAX_WORKERS);

    begin_capture();
    id := C.CreateWorld(*c);
    reason := end_capture();
    if id.index1 == 0 {
        if !reason reason = tprint("all % worlds are in use", C.MAX_WORLDS);
        return .{}, tprint("box2d.create_world: %", reason);
    }
    state := New(World_State);
    state.allocator = context.allocator;
    state.worker_count = c.workerCount;
    state.user_data = def.user_data;
    C.World_SetUserData(id, state);
    return from_c(id), "";
} @Opens

// Destroys the world and everything in it, and zeroes the id. Every body, shape and joint id from it becomes invalid.
// Safe twice, and on a zero or failed value; not allowed during [step], from a callback.
close :: (world: *B2_World) {
    if !is_valid(world.*) {
        world.* = .{};
        return;
    }
    state := world_state(world.*, "close");
    assert(!state.stepping, "box2d.close: a world can't be closed from inside its own step");
    C.DestroyWorld(to_c(world.*));
    push_allocator(state.allocator);
    free(state);
    world.* = .{};
}

// True if `world` is open.
is_valid :: (world: B2_World) -> bool {
    return C.World_IsValid(to_c(world));
} @UseResult

// Advances the world by `time_step` seconds, in `sub_steps` smaller steps: more is stiffer and more accurate, and 4
// suits most uses. Use a fixed time step, such as 1/60, for repeatable results. Events from the last step are replaced.
// Fails on a closed world, a negative or non-finite time step, fewer than 1 sub-step, or when called from a callback.
step :: (world: B2_World, time_step: float, sub_steps := 4) -> error: string {
    if !is_valid(world) return "box2d.step: the world is zero or closed";
    if !(time_step == time_step && time_step >= 0 && time_step < FLOAT32_INFINITY) return tprint("box2d.step: the time step is %; it must be finite and not negative", time_step);
    if sub_steps < 1 return tprint("box2d.step: sub_steps is %; it must be at least 1", sub_steps);
    state := world_state(world, "step");
    if state.stepping return "box2d.step: the world is already stepping (step was called from a callback)";
    state.stepping = true;
    state.caller = *context;
    C.World_Step(to_c(world), time_step, cast(s32) sub_steps);
    state.caller = null;
    state.stepping = false;
    return "";
}

// The world's gravity, in m/s².
gravity :: (world: B2_World) -> Vector2 {
    check(world, "gravity");
    return C.World_GetGravity(to_c(world));
} @UseResult

// Changes the world's gravity. Sleeping bodies stay asleep until something wakes them.
set_gravity :: (world: B2_World, gravity: Vector2) {
    check_unlocked(world, "set_gravity");
    C.World_SetGravity(to_c(world), gravity);
}

// Turns sleeping on or off for the whole world. Turning it off wakes every body.
enable_sleeping :: (world: B2_World, on: bool) {
    check_unlocked(world, "enable_sleeping");
    C.World_EnableSleeping(to_c(world), on);
}

// Turns continuous collision on or off: with it, fast bodies don't tunnel through static ones.
enable_continuous :: (world: B2_World, on: bool) {
    check_unlocked(world, "enable_continuous");
    C.World_EnableContinuous(to_c(world), on);
}

// How many bodies are awake, that is, being simulated.
awake_body_count :: (world: B2_World) -> int {
    check(world, "awake_body_count");
    return C.World_GetAwakeBodyCount(to_c(world));
} @UseResult

// Changes how many threads each step uses, from 1 to 32.
set_worker_count :: (world: B2_World, count: int) {
    check_unlocked(world, "set_worker_count");
    assert(count >= 1, "box2d.set_worker_count: % workers; it must be at least 1", count);
    n := cast(s32) min(count, C.MAX_WORKERS);
    C.World_SetWorkerCount(to_c(world), n);
    world_state(world, "set_worker_count").worker_count = n;
}

// How many threads each step uses.
worker_count :: (world: B2_World) -> int {
    return world_state(world, "worker_count").worker_count;
} @UseResult

// The pointer given as `B2_World_Def.user_data`, or to [set_user_data].
user_data :: (world: B2_World) -> *void {
    return world_state(world, "user_data").user_data;
} @UseResult

// Replaces the world's user data.
set_user_data :: (world: B2_World, data: *void) {
    world_state(world, "set_user_data").user_data = data;
}

// A 64-bit hash of everything that decides what the world does next: positions, velocities, contacts, islands.
// Two worlds built and stepped alike hash alike, on any platform and with any number of workers.
state_hash :: (world: B2_World) -> u64 {
    check_unlocked(world, "state_hash");
    return C.World_GetStateHash(to_c(world));
} @UseResult

// Solves four contacts at a time even where the CPU has AVX2, which allows eight. Results don't change: this exists to
// check that they don't.
use_sse2_fallback :: (world: B2_World, on: bool) {
    check_unlocked(world, "use_sse2_fallback");
    C.World_EnableSSE2Fallback(to_c(world), on);
}

// How much is in a world.
B2_World_Counts :: struct {
    bodies: int;
    shapes: int;
    contacts: int;
    joints: int;
    islands: int;
    bytes: int; // Allocated by Box2D for everything, not only this world.
}

// Counts what's in the world.
counts :: (world: B2_World) -> B2_World_Counts {
    check(world, "counts");
    c := C.World_GetCounters(to_c(world));
    return .{ bodies = c.bodyCount, shapes = c.shapeCount, contacts = c.contactCount, joints = c.jointCount, islands = c.islandCount, bytes = cast(int) c.byteCount };
} @UseResult

// ---- Bodies ---------------------------------------------------------------------------------------------------------

// How to make a body. The zero value is a static body at the origin.
B2_Body_Def :: struct {
    type := B2_Body_Type.STATIC;
    position: Vector2;
    rotation: B2_Rot; // Make one from an angle with [make_rot].
    linear_velocity: Vector2; // Of the origin, in m/s.
    angular_velocity: float; // In radians per second.
    linear_damping: float; // Slows the body as if through air: 0 for none.
    angular_damping: float;
    gravity_scale: float = 1;
    sleep_threshold: float = 0.05; // Below this speed, in m/s, the body may fall asleep.
    safety_factor: float = 0.5;
    name: string; // For debugging. Box2D keeps the first 10 bytes.
    user_data: *void; // Yours. Read it back with [user_data].
    lock_linear_x: bool; // Never moves along x.
    lock_linear_y: bool;
    lock_rotation: bool; // Never rotates.
    enable_sleep := true;
    is_awake := true;
    is_bullet: bool; // Continuous collision against dynamic bodies too, for small fast ones.
    is_enabled := true; // A disabled body is in the world but takes no part.
    allow_fast_rotation: bool;
    enable_contact_recycling := true;
}

// Adds a body to the world. It has no mass and no collision until you give it shapes with [create_shape]. Fails on a
// closed world, during a step, or for values Box2D rejects, such as a NaN position or a negative damping.
create_body :: (world: B2_World, def := B2_Body_Def.{}) -> B2_Body, error: string {
    error := unlocked_error(world, "create_body");
    if error return .{}, error;
    c := C.DefaultBodyDef();
    c.type = cast(C.BodyType) def.type;
    c.position = def.position;
    c.rotation = to_c(def.rotation);
    c.linearVelocity = def.linear_velocity;
    c.angularVelocity = def.angular_velocity;
    c.linearDamping = def.linear_damping;
    c.angularDamping = def.angular_damping;
    c.gravityScale = def.gravity_scale;
    c.sleepThreshold = def.sleep_threshold;
    c.safetyFactor = def.safety_factor;
    if def.name c.name = temp_c_string(def.name);
    c.userData = def.user_data;
    c.motionLocks = .{ def.lock_linear_x, def.lock_linear_y, def.lock_rotation };
    c.enableSleep = def.enable_sleep;
    c.isAwake = def.is_awake;
    c.isBullet = def.is_bullet;
    c.isEnabled = def.is_enabled;
    c.allowFastRotation = def.allow_fast_rotation;
    c.enableContactRecycling = def.enable_contact_recycling;
    begin_capture();
    id := C.CreateBody(to_c(world), *c);
    reason := end_capture();
    if id.index1 == 0 return .{}, tprint("box2d.create_body: %", ifx reason then reason else "Box2D refused the definition");
    return from_c(id), "";
}

// Removes the body from its world, with its shapes and the joints attached to it, and zeroes the id. Safe twice, and on
// a zero value or a body whose world has closed. Not allowed during a step.
close :: (body: *B2_Body) {
    if is_valid(body.*) {
        assert(!state_of(body.*).stepping, "box2d.close: a body can't be removed during a step");
        C.DestroyBody(to_c(body.*));
    }
    body.* = .{};
}

// True if the body is still in an open world.
is_valid :: (body: B2_Body) -> bool {
    return C.Body_IsValid(to_c(body));
} @UseResult

// The world the body is in.
world_of :: (body: B2_Body) -> B2_World {
    check(body, "world_of");
    return from_c(C.Body_GetWorld(to_c(body)));
} @UseResult

// Static, kinematic or dynamic.
body_type :: (body: B2_Body) -> B2_Body_Type {
    check(body, "body_type");
    return cast(B2_Body_Type) C.Body_GetType(to_c(body));
} @UseResult

// Changes what kind of body this is. Expensive: contacts are rebuilt.
set_body_type :: (body: B2_Body, type: B2_Body_Type) {
    check_unlocked(body, "set_body_type");
    C.Body_SetType(to_c(body), cast(C.BodyType) type);
}

// The body's name, or "". Temporary.
name :: (body: B2_Body) -> string {
    check(body, "name");
    n := C.Body_GetName(to_c(body));
    return ifx n then copy_temporary_string(to_string(n)) else "";
} @UseResult

// Renames the body. Box2D keeps the first 10 bytes.
set_name :: (body: B2_Body, name: string) {
    check(body, "set_name");
    C.Body_SetName(to_c(body), temp_c_string(name));
}

// Where the body's origin is.
position :: (body: B2_Body) -> Vector2 {
    check(body, "position");
    return C.Body_GetPosition(to_c(body));
} @UseResult

// Which way the body points.
rotation :: (body: B2_Body) -> B2_Rot {
    check(body, "rotation");
    return from_c(C.Body_GetRotation(to_c(body)));
} @UseResult

// The body's angle in radians, from -π to π.
angle :: (body: B2_Body) -> float {
    return angle(rotation(body));
} @UseResult

// The body's position and rotation together.
transform :: (body: B2_Body) -> B2_Transform {
    check(body, "transform");
    return from_c(C.Body_GetTransform(to_c(body)));
} @UseResult

// Moves the body there at once, as a teleport: contacts are updated on the next step.
set_transform :: (body: B2_Body, position: Vector2, rotation := B2_Rot.{}) {
    check_unlocked(body, "set_transform");
    C.Body_SetTransform(to_c(body), position, to_c(rotation));
}

// Moves the body there at once, turned `angle` radians.
set_transform :: (body: B2_Body, position: Vector2, angle: float) {
    set_transform(body, position, make_rot(angle));
}

// The velocity of the body's center of mass, in m/s.
linear_velocity :: (body: B2_Body) -> Vector2 {
    check(body, "linear_velocity");
    return C.Body_GetLinearVelocity(to_c(body));
} @UseResult

// Sets the velocity of the body's center of mass, waking it.
set_linear_velocity :: (body: B2_Body, velocity: Vector2) {
    check(body, "set_linear_velocity");
    C.Body_SetLinearVelocity(to_c(body), velocity);
}

// How fast the body turns, in radians per second, counter-clockwise.
angular_velocity :: (body: B2_Body) -> float {
    check(body, "angular_velocity");
    return C.Body_GetAngularVelocity(to_c(body));
} @UseResult

// Sets how fast the body turns, waking it.
set_angular_velocity :: (body: B2_Body, velocity: float) {
    check(body, "set_angular_velocity");
    C.Body_SetAngularVelocity(to_c(body), velocity);
}

// Applies a force, in newtons, at a point in world coordinates, until the end of the next step.
apply_force :: (body: B2_Body, force: Vector2, point: Vector2, wake := true) {
    check(body, "apply_force");
    C.Body_ApplyForce(to_c(body), force, point, wake);
}

// Applies a force at the center of mass, so it doesn't turn the body.
apply_force_to_center :: (body: B2_Body, force: Vector2, wake := true) {
    check(body, "apply_force_to_center");
    C.Body_ApplyForceToCenter(to_c(body), force, wake);
}

// Applies a torque, in newton-meters, until the end of the next step.
apply_torque :: (body: B2_Body, torque: float, wake := true) {
    check(body, "apply_torque");
    C.Body_ApplyTorque(to_c(body), torque, wake);
}

// Changes the body's momentum at once by `impulse`, in newton-seconds, at a point in world coordinates.
apply_linear_impulse :: (body: B2_Body, impulse: Vector2, point: Vector2, wake := true) {
    check(body, "apply_linear_impulse");
    C.Body_ApplyLinearImpulse(to_c(body), impulse, point, wake);
}

// Changes the body's momentum at once, at its center of mass.
apply_linear_impulse_to_center :: (body: B2_Body, impulse: Vector2, wake := true) {
    check(body, "apply_linear_impulse_to_center");
    C.Body_ApplyLinearImpulseToCenter(to_c(body), impulse, wake);
}

// Changes the body's angular momentum at once.
apply_angular_impulse :: (body: B2_Body, impulse: float, wake := true) {
    check(body, "apply_angular_impulse");
    C.Body_ApplyAngularImpulse(to_c(body), impulse, wake);
}

// The body's mass in kilograms, from its shapes' densities and areas. Zero for static and kinematic bodies.
mass :: (body: B2_Body) -> float {
    check(body, "mass");
    return C.Body_GetMass(to_c(body));
} @UseResult

// Rotational inertia about the center of mass, in kg·m².
rotational_inertia :: (body: B2_Body) -> float {
    check(body, "rotational_inertia");
    return C.Body_GetRotationalInertia(to_c(body));
} @UseResult

// The center of mass in world coordinates.
world_center :: (body: B2_Body) -> Vector2 {
    check(body, "world_center");
    return C.Body_GetWorldCenter(to_c(body));
} @UseResult

// The center of mass in the body's own frame.
local_center :: (body: B2_Body) -> Vector2 {
    check(body, "local_center");
    return C.Body_GetLocalCenter(to_c(body));
} @UseResult

// Mass, center and inertia together.
mass_data :: (body: B2_Body) -> B2_Mass_Data {
    check(body, "mass_data");
    return from_c(C.Body_GetMassData(to_c(body)));
} @UseResult

// Overrides the mass the shapes give. Adding or removing a shape recomputes it.
set_mass_data :: (body: B2_Body, data: B2_Mass_Data) {
    check_unlocked(body, "set_mass_data");
    C.Body_SetMassData(to_c(body), to_c(data));
}

// A point in the body's frame, in world coordinates.
world_point :: (body: B2_Body, local_point: Vector2) -> Vector2 {
    check(body, "world_point");
    return C.Body_GetWorldPoint(to_c(body), local_point);
} @UseResult

// A point in world coordinates, in the body's frame.
local_point :: (body: B2_Body, world_point: Vector2) -> Vector2 {
    check(body, "local_point");
    return C.Body_GetLocalPoint(to_c(body), world_point);
} @UseResult

// A direction in the body's frame, in world coordinates.
world_vector :: (body: B2_Body, local_vector: Vector2) -> Vector2 {
    check(body, "world_vector");
    return C.Body_GetWorldVector(to_c(body), local_vector);
} @UseResult

// A direction in world coordinates, in the body's frame.
local_vector :: (body: B2_Body, world_vector: Vector2) -> Vector2 {
    check(body, "local_vector");
    return C.Body_GetLocalVector(to_c(body), world_vector);
} @UseResult

// True if the body is being simulated, false if it's asleep.
is_awake :: (body: B2_Body) -> bool {
    check(body, "is_awake");
    return C.Body_IsAwake(to_c(body));
} @UseResult

// Wakes the body, or puts it to sleep along with everything touching it.
set_awake :: (body: B2_Body, awake: bool) {
    check_unlocked(body, "set_awake");
    C.Body_SetAwake(to_c(body), awake);
}

// Lets this body fall asleep, or not.
enable_sleep :: (body: B2_Body, on: bool) {
    check_unlocked(body, "enable_sleep");
    C.Body_EnableSleeping(to_c(body), on);
}

// True unless the body was disabled with [disable].
is_enabled :: (body: B2_Body) -> bool {
    check(body, "is_enabled");
    return C.Body_IsEnabled(to_c(body));
} @UseResult

// Takes the body out of the simulation, keeping it in the world.
disable :: (body: B2_Body) {
    check_unlocked(body, "disable");
    C.Body_Disable(to_c(body));
}

// Puts a disabled body back into the simulation.
enable :: (body: B2_Body) {
    check_unlocked(body, "enable");
    C.Body_Enable(to_c(body));
}

// How strongly gravity acts on this body: 1 is normal.
gravity_scale :: (body: B2_Body) -> float {
    check(body, "gravity_scale");
    return C.Body_GetGravityScale(to_c(body));
} @UseResult

// Changes how strongly gravity acts on this body.
set_gravity_scale :: (body: B2_Body, scale: float) {
    check(body, "set_gravity_scale");
    C.Body_SetGravityScale(to_c(body), scale);
}

// Damping of linear velocity, per second.
linear_damping :: (body: B2_Body) -> float {
    check(body, "linear_damping");
    return C.Body_GetLinearDamping(to_c(body));
} @UseResult

// Changes the damping of linear velocity. Must not be negative.
set_linear_damping :: (body: B2_Body, damping: float) {
    check(body, "set_linear_damping");
    assert(damping == damping && damping >= 0, "box2d.set_linear_damping: % is negative", damping);
    C.Body_SetLinearDamping(to_c(body), damping);
}

// Damping of angular velocity, per second.
angular_damping :: (body: B2_Body) -> float {
    check(body, "angular_damping");
    return C.Body_GetAngularDamping(to_c(body));
} @UseResult

// Changes the damping of angular velocity. Must not be negative.
set_angular_damping :: (body: B2_Body, damping: float) {
    check(body, "set_angular_damping");
    assert(damping == damping && damping >= 0, "box2d.set_angular_damping: % is negative", damping);
    C.Body_SetAngularDamping(to_c(body), damping);
}

// True if the body is a bullet: continuous collision against dynamic bodies too.
is_bullet :: (body: B2_Body) -> bool {
    check(body, "is_bullet");
    return C.Body_IsBullet(to_c(body));
} @UseResult

// Makes the body a bullet, or not.
set_bullet :: (body: B2_Body, on: bool) {
    check_unlocked(body, "set_bullet");
    C.Body_SetBullet(to_c(body), on);
}

// The pointer given as `B2_Body_Def.user_data` or to [set_user_data], as a `*T`.
user_data :: (body: B2_Body, $T: Type) -> *T {
    check(body, "user_data");
    return cast(*T) C.Body_GetUserData(to_c(body));
} @UseResult

// Replaces the body's user data.
set_user_data :: (body: B2_Body, data: *$T) {
    check(body, "set_user_data");
    C.Body_SetUserData(to_c(body), data);
}

// The smallest box around all the body's shapes.
bounds :: (body: B2_Body) -> B2_AABB {
    check(body, "bounds");
    return from_c(C.Body_ComputeBounds(to_c(body)));
} @UseResult

// The body's shapes, in an array from `context.allocator`.
shapes :: (body: B2_Body) -> [..] B2_Shape {
    check(body, "shapes");
    result: [..] B2_Shape;
    n := C.Body_GetShapeCount(to_c(body));
    array_resize(*result, n);
    result.count = C.Body_GetShapes(to_c(body), cast(*C.ShapeId) result.data, n);
    return result;
} @UseResult

// The joints attached to the body, in an array from `context.allocator`.
joints :: (body: B2_Body) -> [..] B2_Joint {
    check(body, "joints");
    result: [..] B2_Joint;
    n := C.Body_GetJointCount(to_c(body));
    array_resize(*result, n);
    result.count = C.Body_GetJoints(to_c(body), cast(*C.JointId) result.data, n);
    return result;
} @UseResult

// One contact of a body or shape, as [contacts] lists them.
B2_Contact_Data :: struct {
    contact: B2_Contact;
    shape_a: B2_Shape;
    shape_b: B2_Shape;
    manifold: B2_Manifold;
}

// The body's touching contacts, in an array from `context.allocator`.
contacts :: (body: B2_Body) -> [..] B2_Contact_Data {
    check(body, "contacts");
    result: [..] B2_Contact_Data;
    n := C.Body_GetContactCapacity(to_c(body));
    array_resize(*result, n);
    result.count = C.Body_GetContactData(to_c(body), cast(*C.ContactData) result.data, n);
    return result;
} @UseResult

// ---- Shapes ---------------------------------------------------------------------------------------------------------

// How to make a shape. The default is solid, with a density of 1 kg/m², and makes no events.
B2_Shape_Def :: struct {
    user_data: *void; // Yours. Read it back with [user_data].
    material: B2_Surface_Material;
    density: float = 1; // In kg/m².
    filter: B2_Filter;
    enable_custom_filtering: bool; // Asks the world's [set_custom_filter] callback about this shape's contacts.
    is_sensor: bool; // Detects overlaps, in [sensor_events], without colliding.
    enable_sensor_events: bool; // Lets sensors see this shape. A sensor needs this too.
    enable_contact_events: bool; // Reports this shape's contacts beginning and ending, in [contact_events].
    enable_hit_events: bool; // Reports fast impacts, in [contact_events].
    enable_pre_solve_events: bool; // Calls the world's [set_pre_solve] callback for this shape's contacts.
    invoke_contact_creation := true; // Finds contacts with existing shapes at once, rather than on the next step.
    update_body_mass := true; // Recomputes the body's mass now. Turn off when adding many shapes, then add one last.
    internal_value: s32 = SECRET_COOKIE; // Box2D's check that this came from its defaults. Leave it alone.
}

// Attaches a circle to the body. Fails for a closed body or world, during a step, or for values Box2D rejects, such as
// a negative radius or density.
create_shape :: (body: B2_Body, circle: B2_Circle, def := B2_Shape_Def.{}) -> B2_Shape, error: string {
    result, error := make_shape(body, def, "create_shape", #code C.CreateCircleShape(to_c(body), cast(*C.ShapeDef) *def, cast(*C.Circle) *circle));
    return result, error;
}

// Attaches a capsule to the body. Its two centers must be further apart than 0.005, or it fails: use a circle.
create_shape :: (body: B2_Body, capsule: B2_Capsule, def := B2_Shape_Def.{}) -> B2_Shape, error: string {
    if distance(capsule.center1, capsule.center2) <= LINEAR_SLOP return .{}, "box2d.create_shape: the capsule's centers are too close; use a circle";
    result, error := make_shape(body, def, "create_shape", #code C.CreateCapsuleShape(to_c(body), cast(*C.ShapeDef) *def, cast(*C.Capsule) *capsule));
    return result, error;
}

// Attaches a segment to the body.
create_shape :: (body: B2_Body, segment: B2_Segment, def := B2_Shape_Def.{}) -> B2_Shape, error: string {
    if distance(segment.point1, segment.point2) <= LINEAR_SLOP return .{}, "box2d.create_shape: the segment is too short";
    result, error := make_shape(body, def, "create_shape", #code C.CreateSegmentShape(to_c(body), cast(*C.ShapeDef) *def, cast(*C.Segment) *segment));
    return result, error;
}

// Attaches a polygon to the body. Make it with [make_box] or [make_polygon].
create_shape :: (body: B2_Body, polygon: B2_Polygon, def := B2_Shape_Def.{}) -> B2_Shape, error: string {
    if polygon.count < 3 || polygon.count > 8 return .{}, tprint("box2d.create_shape: the polygon has % vertices; make it with make_box or make_polygon", polygon.count);
    result, error := make_shape(body, def, "create_shape", #code C.CreatePolygonShape(to_c(body), cast(*C.ShapeDef) *def, cast(*C.Polygon) *polygon));
    return result, error;
}

// Removes the shape from its body and zeroes the id, by default recomputing the body's mass. Safe twice, and on a zero
// value or a shape that's already gone. Not allowed during a step.
close :: (shape: *B2_Shape, update_body_mass := true) {
    if is_valid(shape.*) {
        assert(!state_of(shape.*).stepping, "box2d.close: a shape can't be removed during a step");
        C.DestroyShape(to_c(shape.*), update_body_mass);
    }
    shape.* = .{};
}

// True if the shape is still on a body in an open world.
is_valid :: (shape: B2_Shape) -> bool {
    return C.Shape_IsValid(to_c(shape));
} @UseResult

// Circle, capsule, segment, polygon or chain segment.
shape_type :: (shape: B2_Shape) -> B2_Shape_Type {
    check(shape, "shape_type");
    return cast(B2_Shape_Type) C.Shape_GetType(to_c(shape));
} @UseResult

// The body the shape is on.
body_of :: (shape: B2_Shape) -> B2_Body {
    check(shape, "body_of");
    return from_c(C.Shape_GetBody(to_c(shape)));
} @UseResult

// The world the shape is in.
world_of :: (shape: B2_Shape) -> B2_World {
    check(shape, "world_of");
    return from_c(C.Shape_GetWorld(to_c(shape)));
} @UseResult

// True if the shape is a sensor.
is_sensor :: (shape: B2_Shape) -> bool {
    check(shape, "is_sensor");
    return C.Shape_IsSensor(to_c(shape));
} @UseResult

// The shape's friction.
friction :: (shape: B2_Shape) -> float {
    check(shape, "friction");
    return C.Shape_GetFriction(to_c(shape));
} @UseResult

// Changes the shape's friction. Must not be negative.
set_friction :: (shape: B2_Shape, friction: float) {
    check_unlocked(shape, "set_friction");
    assert(friction == friction && friction >= 0, "box2d.set_friction: % is negative", friction);
    C.Shape_SetFriction(to_c(shape), friction);
}

// The shape's restitution: 0 doesn't bounce, 1 bounces back as fast as it came.
restitution :: (shape: B2_Shape) -> float {
    check(shape, "restitution");
    return C.Shape_GetRestitution(to_c(shape));
} @UseResult

// Changes the shape's restitution. Must not be negative.
set_restitution :: (shape: B2_Shape, restitution: float) {
    check_unlocked(shape, "set_restitution");
    assert(restitution == restitution && restitution >= 0, "box2d.set_restitution: % is negative", restitution);
    C.Shape_SetRestitution(to_c(shape), restitution);
}

// The shape's density, in kg/m².
density :: (shape: B2_Shape) -> float {
    check(shape, "density");
    return C.Shape_GetDensity(to_c(shape));
} @UseResult

// Changes the shape's density, by default recomputing its body's mass. Must not be negative.
set_density :: (shape: B2_Shape, density: float, update_body_mass := true) {
    check_unlocked(shape, "set_density");
    assert(density == density && density >= 0, "box2d.set_density: % is negative", density);
    C.Shape_SetDensity(to_c(shape), density, update_body_mass);
}

// The shape's collision filter.
filter :: (shape: B2_Shape) -> B2_Filter {
    check(shape, "filter");
    return from_c(C.Shape_GetFilter(to_c(shape)));
} @UseResult

// Changes the shape's collision filter. Contacts it now excludes end on the next step.
set_filter :: (shape: B2_Shape, filter: B2_Filter) {
    check_unlocked(shape, "set_filter");
    C.Shape_SetFilter(to_c(shape), to_c(filter));
}

// Turns contact begin and end events on or off for this shape.
enable_contact_events :: (shape: B2_Shape, on: bool) {
    check(shape, "enable_contact_events");
    C.Shape_EnableContactEvents(to_c(shape), on);
}

// Turns hit events on or off for this shape.
enable_hit_events :: (shape: B2_Shape, on: bool) {
    check(shape, "enable_hit_events");
    C.Shape_EnableHitEvents(to_c(shape), on);
}

// Lets sensors see this shape, or not.
enable_sensor_events :: (shape: B2_Shape, on: bool) {
    check_unlocked(shape, "enable_sensor_events");
    C.Shape_EnableSensorEvents(to_c(shape), on);
}

// Turns pre-solve callbacks on or off for this shape.
enable_pre_solve_events :: (shape: B2_Shape, on: bool) {
    check(shape, "enable_pre_solve_events");
    C.Shape_EnablePreSolveEvents(to_c(shape), on);
}

// The pointer given as `B2_Shape_Def.user_data` or to [set_user_data], as a `*T`.
user_data :: (shape: B2_Shape, $T: Type) -> *T {
    check(shape, "user_data");
    return cast(*T) C.Shape_GetUserData(to_c(shape));
} @UseResult

// Replaces the shape's user data.
set_user_data :: (shape: B2_Shape, data: *$T) {
    check(shape, "set_user_data");
    C.Shape_SetUserData(to_c(shape), data);
}

// True if `point`, in world coordinates, is inside the shape.
test_point :: (shape: B2_Shape, point: Vector2) -> bool {
    check(shape, "test_point");
    return C.Shape_TestPoint(to_c(shape), point);
} @UseResult

// The point of the shape nearest `target`, in world coordinates; `target` itself when it's inside.
closest_point :: (shape: B2_Shape, target: Vector2) -> Vector2 {
    check(shape, "closest_point");
    return C.Shape_GetClosestPoint(to_c(shape), target);
} @UseResult

// The shape's bounding box in world coordinates, as the broad-phase sees it.
bounds :: (shape: B2_Shape) -> B2_AABB {
    check(shape, "bounds");
    return from_c(C.Shape_GetBounds(to_c(shape)));
} @UseResult

// What a ray or shape cast found: where it first touched, the surface normal there, and how far along it was.
B2_Cast_Output :: struct {
    normal: Vector2;
    point: Vector2;
    fraction: float; // Of the translation, from 0 to 1.
    iterations: s32;
    hit: bool;
}

// Casts a ray at this shape alone, from `origin` along `translation`, in world coordinates.
cast_ray :: (shape: B2_Shape, origin: Vector2, translation: Vector2) -> B2_Cast_Output {
    check(shape, "cast_ray");
    return from_c(C.Shape_CastRay(to_c(shape), origin, translation));
} @UseResult

// The shape's circle, in its body's frame. Asserts that it is one.
circle :: (shape: B2_Shape) -> B2_Circle {
    check_type(shape, .CIRCLE, "circle");
    return from_c(C.Shape_GetCircle(to_c(shape)));
} @UseResult
// The shape's capsule, in its body's frame. Asserts that it is one.
capsule :: (shape: B2_Shape) -> B2_Capsule {
    check_type(shape, .CAPSULE, "capsule");
    return from_c(C.Shape_GetCapsule(to_c(shape)));
} @UseResult
// The shape's segment, in its body's frame. Asserts that it is one.
segment :: (shape: B2_Shape) -> B2_Segment {
    check_type(shape, .SEGMENT, "segment");
    return from_c(C.Shape_GetSegment(to_c(shape)));
} @UseResult
// The shape's polygon, in its body's frame. Asserts that it is one.
polygon :: (shape: B2_Shape) -> B2_Polygon {
    check_type(shape, .POLYGON, "polygon");
    return from_c(C.Shape_GetPolygon(to_c(shape)));
} @UseResult

// The shape's touching contacts, in an array from `context.allocator`.
contacts :: (shape: B2_Shape) -> [..] B2_Contact_Data {
    check(shape, "contacts");
    result: [..] B2_Contact_Data;
    n := C.Shape_GetContactCapacity(to_c(shape));
    array_resize(*result, n);
    result.count = C.Shape_GetContactData(to_c(shape), cast(*C.ContactData) result.data, n);
    return result;
} @UseResult

// The shapes inside this sensor as of the last step, in an array from `context.allocator`. Some may since have closed.
sensor_overlaps :: (sensor: B2_Shape) -> [..] B2_Shape {
    check(sensor, "sensor_overlaps");
    result: [..] B2_Shape;
    if !is_sensor(sensor) return result;
    n := C.Shape_GetSensorCapacity(to_c(sensor));
    array_resize(*result, n);
    result.count = C.Shape_GetSensorData(to_c(sensor), cast(*C.ShapeId) result.data, n);
    return result;
} @UseResult

// ---- Chains ---------------------------------------------------------------------------------------------------------

// How to make a chain: at least 2 points, or 3 for a loop. Shapes collide with each segment only from its right,
// looking from one point to the next: ground runs from right to left, and a counter-clockwise loop keeps things out.
B2_Chain_Def :: struct {
    points: [] Vector2;
    is_loop: bool;
    // For an open chain, the points just beyond each end, which set how things slide off it. Left alone, each end
    // carries straight on.
    ghost1 := Vector2.{ FLOAT32_INFINITY, FLOAT32_INFINITY };
    ghost2 := Vector2.{ FLOAT32_INFINITY, FLOAT32_INFINITY };
    material: B2_Surface_Material;
    filter: B2_Filter;
    enable_sensor_events: bool;
    user_data: *void;
}

// Attaches a chain of segments to the body: smooth terrain that things slide over without catching on the joins. The
// points are copied. Fails for too few points, on a closed body or world, during a step, or for non-finite points.
create_chain :: (body: B2_Body, def: B2_Chain_Def) -> B2_Chain, error: string {
    error := unlocked_error(body, "create_chain");
    if error return .{}, error;
    least := ifx def.is_loop then 3 else 2;
    if def.points.count < least return .{}, tprint("box2d.create_chain: % points; a % needs at least %", def.points.count, ifx def.is_loop then "loop" else "chain", least);
    c := C.DefaultChainDef();
    c.userData = def.user_data;
    c.points = def.points.data;
    c.pointCount = cast(s32) def.points.count;
    material := to_c(def.material);
    c.materials = *material;
    c.materialCount = 1;
    c.filter = to_c(def.filter);
    c.isLoop = def.is_loop;
    n := def.points.count;
    c.ghost1 = ifx def.ghost1.x == FLOAT32_INFINITY then 2 * def.points[0] - def.points[1] else def.ghost1;
    c.ghost2 = ifx def.ghost2.x == FLOAT32_INFINITY then 2 * def.points[n - 1] - def.points[n - 2] else def.ghost2;
    c.enableSensorEvents = def.enable_sensor_events;
    begin_capture();
    id := C.CreateChain(to_c(body), *c);
    reason := end_capture();
    if id.index1 == 0 return .{}, tprint("box2d.create_chain: %", ifx reason then reason else "Box2D refused the definition");
    return from_c(id), "";
}

// Removes the chain and its segments, and zeroes the id. Safe twice, and on a zero value. Not allowed during a step.
close :: (chain: *B2_Chain) {
    if is_valid(chain.*) {
        assert(!state_of(chain.*).stepping, "box2d.close: a chain can't be removed during a step");
        C.DestroyChain(to_c(chain.*));
    }
    chain.* = .{};
}

// True if the chain is still on a body in an open world.
is_valid :: (chain: B2_Chain) -> bool {
    return C.Chain_IsValid(to_c(chain));
} @UseResult

// The chain's segments, as shapes of type `.CHAIN_SEGMENT`, in an array from `context.allocator`.
segments :: (chain: B2_Chain) -> [..] B2_Shape {
    assert(is_valid(chain), "box2d.segments: the chain is zero or closed");
    result: [..] B2_Shape;
    n := C.Chain_GetSegmentCount(to_c(chain));
    array_resize(*result, n);
    result.count = C.Chain_GetSegments(to_c(chain), cast(*C.ShapeId) result.data, n);
    return result;
} @UseResult

// ---- Joints ---------------------------------------------------------------------------------------------------------

// What every joint definition has: the two bodies, and where the joint sits on each, as a frame in that body's own
// coordinates. A joint's axis, for those with one, is the x axis of `local_frame_a`.
B2_Joint_Def :: struct {
    user_data: *void;
    body_a: B2_Body;
    body_b: B2_Body;
    local_frame_a: B2_Transform;
    local_frame_b: B2_Transform;
    force_threshold: float = FLOAT32_MAX; // Above this force, the joint appears in [joint_events].
    torque_threshold: float = FLOAT32_MAX;
    constraint_hertz: float = 60; // Stiffness of the joint itself.
    constraint_damping_ratio: float = 2;
    draw_scale: float = 1;
    collide_connected: bool; // Whether the two bodies still collide with each other.
}

// Keeps two points at a distance, rigidly or as a spring, within limits, with an optional motor.
B2_Distance_Joint_Def :: struct {
    using base: B2_Joint_Def;
    length: float = 1;
    enable_spring: bool;
    lower_spring_force: float = -FLOAT32_MAX;
    upper_spring_force: float = FLOAT32_MAX;
    hertz: float;
    damping_ratio: float;
    enable_limit: bool;
    min_length: float;
    max_length: float = HUGE;
    enable_motor: bool;
    max_motor_force: float;
    motor_speed: float;
    internal_value: s32 = SECRET_COOKIE;
}

// Stops two bodies colliding with each other, and does nothing else.
B2_Filter_Joint_Def :: struct {
    using base: B2_Joint_Def;
    internal_value: s32 = SECRET_COOKIE;
}

// Drives body B relative to body A, with velocity and spring targets and force limits.
B2_Motor_Joint_Def :: struct {
    using base: B2_Joint_Def;
    linear_velocity: Vector2;
    max_velocity_force: float;
    angular_velocity: float;
    max_velocity_torque: float;
    linear_hertz: float;
    linear_damping_ratio: float;
    max_spring_force: float;
    angular_hertz: float;
    angular_damping_ratio: float;
    max_spring_torque: float;
    internal_value: s32 = SECRET_COOKIE;
}

// Lets body B slide along the x axis of `local_frame_a`, without turning, within limits, with an optional motor.
B2_Prismatic_Joint_Def :: struct {
    using base: B2_Joint_Def;
    enable_spring: bool;
    hertz: float;
    damping_ratio: float;
    target_translation: float;
    enable_limit: bool;
    lower_translation: float;
    upper_translation: float;
    enable_motor: bool;
    max_motor_force: float;
    motor_speed: float;
    internal_value: s32 = SECRET_COOKIE;
}

// Pins the two frames' origins together and lets the bodies turn about that point, within limits, with an optional
// motor. Angles are in radians.
B2_Revolute_Joint_Def :: struct {
    using base: B2_Joint_Def;
    target_angle: float;
    enable_spring: bool;
    hertz: float;
    damping_ratio: float;
    enable_limit: bool;
    lower_angle: float;
    upper_angle: float;
    enable_motor: bool;
    max_motor_torque: float;
    motor_speed: float;
    internal_value: s32 = SECRET_COOKIE;
}

// Holds the two frames together, rigidly or, with springs, softly.
B2_Weld_Joint_Def :: struct {
    using base: B2_Joint_Def;
    linear_hertz: float; // 0 is rigid.
    angular_hertz: float; // 0 is rigid.
    linear_damping_ratio: float;
    angular_damping_ratio: float;
    internal_value: s32 = SECRET_COOKIE;
}

// A wheel: body B turns freely and slides on a spring along the x axis of `local_frame_a`, with an optional motor.
B2_Wheel_Joint_Def :: struct {
    using base: B2_Joint_Def;
    enable_spring := true;
    hertz: float = 1;
    damping_ratio: float = 0.7;
    enable_limit: bool;
    lower_translation: float;
    upper_translation: float;
    enable_motor: bool;
    max_motor_torque: float;
    motor_speed: float;
    internal_value: s32 = SECRET_COOKIE;
}

// Drives body B's velocity relative to body A towards `linear_velocity`, x and y each with its own force limit, and
// leaves rotation alone: the way to steer a dynamic character, which Box2D calls a mover. A limit of 0 leaves that
// axis free. Box2D marks this joint experimental.
B2_Mover_Joint_Def :: struct {
    using base: B2_Joint_Def;
    linear_velocity: Vector2; // In m/s.
    max_velocity_force: Vector2; // The most force along x and along y, in newtons.
    internal_value: s32 = SECRET_COOKIE;
}

// A one-way spring between a dynamic character and the ground, along `normal`, holding body B's frame `rest_length`
// above body A's along the y axis of body B's frame: the leg a dynamic character stands on. It pushes with at most
// `max_compression_force` and pulls with at most `max_tension_force`; a `hertz` of 0 turns it off. Box2D marks this
// joint experimental, and expects it to be made again each step, carrying `impulse` and `velocity` over.
B2_Pogo_Joint_Def :: struct {
    using base: B2_Joint_Def;
    normal: Vector2; // The ground's normal at the contact, along which the spring pushes.
    hertz: float;
    damping_ratio: float;
    rest_length: float;
    max_tension_force: float; // How hard it holds the character to the ground, in newtons.
    max_compression_force: float; // How hard it pushes the character up, in newtons.
    impulse: float; // The spring's impulse to start from, as read with [impulse] from the last one.
    velocity: float; // The spring's speed to start from, as read with [speed] from the last one.
    internal_value: s32 = SECRET_COOKIE;
}

// A [B2_Joint] made from a [B2_Distance_Joint_Def].
B2_Distance_Joint :: struct {
    #as using joint: B2_Joint;
}

// A [B2_Joint] made from a [B2_Filter_Joint_Def].
B2_Filter_Joint :: struct {
    #as using joint: B2_Joint;
}

// A [B2_Joint] made from a [B2_Motor_Joint_Def].
B2_Motor_Joint :: struct {
    #as using joint: B2_Joint;
}

// A [B2_Joint] made from a [B2_Prismatic_Joint_Def].
B2_Prismatic_Joint :: struct {
    #as using joint: B2_Joint;
}

// A [B2_Joint] made from a [B2_Revolute_Joint_Def].
B2_Revolute_Joint :: struct {
    #as using joint: B2_Joint;
}

// A [B2_Joint] made from a [B2_Weld_Joint_Def].
B2_Weld_Joint :: struct {
    #as using joint: B2_Joint;
}

// A [B2_Joint] made from a [B2_Wheel_Joint_Def].
B2_Wheel_Joint :: struct {
    #as using joint: B2_Joint;
}

// A [B2_Joint] made from a [B2_Mover_Joint_Def].
B2_Mover_Joint :: struct {
    #as using joint: B2_Joint;
}

// A [B2_Joint] made from a [B2_Pogo_Joint_Def].
B2_Pogo_Joint :: struct {
    #as using joint: B2_Joint;
}

// Joins two bodies, each kind of definition making its kind of joint. Fails on a closed world, during a step, when
// either body is zero, closed or in another world, or for values Box2D rejects, such as a NaN or a length of 0.
//
// ```jai
// #import "Math";
// world := create_world();
// defer close(*world);
// ground := create_body(world);
// wheel := create_body(world, .{ type = .DYNAMIC });
// create_shape(wheel, B2_Circle.{ radius = 0.5 });
//
// hinge, error := create_joint(world, B2_Revolute_Joint_Def.{ body_a = ground, body_b = wheel, enable_motor = true, motor_speed = 2, max_motor_torque = 100 });
// assert(error == "");
// for 1..60 step(world, 1.0 / 60);
// assert(abs(speed(hinge) - 2) < 0.01);
// ```
create_joint :: (world: B2_World, def: B2_Distance_Joint_Def) -> B2_Distance_Joint, error: string {
    j, e := make_joint(world, def, #code C.CreateDistanceJoint(to_c(world), cast(*C.DistanceJointDef) *def));
    return .{ j }, e;
}

create_joint :: (world: B2_World, def: B2_Filter_Joint_Def) -> B2_Filter_Joint, error: string {
    j, e := make_joint(world, def, #code C.CreateFilterJoint(to_c(world), cast(*C.FilterJointDef) *def));
    return .{ j }, e;
}

create_joint :: (world: B2_World, def: B2_Motor_Joint_Def) -> B2_Motor_Joint, error: string {
    j, e := make_joint(world, def, #code C.CreateMotorJoint(to_c(world), cast(*C.MotorJointDef) *def));
    return .{ j }, e;
}

create_joint :: (world: B2_World, def: B2_Prismatic_Joint_Def) -> B2_Prismatic_Joint, error: string {
    j, e := make_joint(world, def, #code C.CreatePrismaticJoint(to_c(world), cast(*C.PrismaticJointDef) *def));
    return .{ j }, e;
}

create_joint :: (world: B2_World, def: B2_Revolute_Joint_Def) -> B2_Revolute_Joint, error: string {
    j, e := make_joint(world, def, #code C.CreateRevoluteJoint(to_c(world), cast(*C.RevoluteJointDef) *def));
    return .{ j }, e;
}

create_joint :: (world: B2_World, def: B2_Weld_Joint_Def) -> B2_Weld_Joint, error: string {
    j, e := make_joint(world, def, #code C.CreateWeldJoint(to_c(world), cast(*C.WeldJointDef) *def));
    return .{ j }, e;
}

create_joint :: (world: B2_World, def: B2_Wheel_Joint_Def) -> B2_Wheel_Joint, error: string {
    j, e := make_joint(world, def, #code C.CreateWheelJoint(to_c(world), cast(*C.WheelJointDef) *def));
    return .{ j }, e;
}

create_joint :: (world: B2_World, def: B2_Mover_Joint_Def) -> B2_Mover_Joint, error: string {
    j, e := make_joint(world, def, #code C.CreateMoverJoint(to_c(world), cast(*C.MoverJointDef) *def));
    return .{ j }, e;
}

create_joint :: (world: B2_World, def: B2_Pogo_Joint_Def) -> B2_Pogo_Joint, error: string {
    j, e := make_joint(world, def, #code C.CreatePogoJoint(to_c(world), cast(*C.PogoJointDef) *def));
    return .{ j }, e;
}

// Removes the joint and zeroes the id. Safe twice, and on a zero value or a joint already gone with one of its bodies.
// Not allowed during a step.
close :: (joint: *B2_Joint) {
    if is_valid(joint.*) {
        assert(!state_of(joint.*).stepping, "box2d.close: a joint can't be removed during a step");
        C.DestroyJoint(to_c(joint.*));
    }
    joint.* = .{};
}

// True if the joint is still in an open world.
is_valid :: (joint: B2_Joint) -> bool {
    return C.Joint_IsValid(to_c(joint));
} @UseResult

// What kind of joint this is.
joint_type :: (joint: B2_Joint) -> B2_Joint_Type {
    check(joint, "joint_type");
    return cast(B2_Joint_Type) C.Joint_GetType(to_c(joint));
} @UseResult

// The first body the joint holds.
body_a :: (joint: B2_Joint) -> B2_Body {
    check(joint, "body_a");
    return from_c(C.Joint_GetBodyA(to_c(joint)));
} @UseResult

// The second body the joint holds.
body_b :: (joint: B2_Joint) -> B2_Body {
    check(joint, "body_b");
    return from_c(C.Joint_GetBodyB(to_c(joint)));
} @UseResult

// The force the joint applied on the last step, in newtons.
constraint_force :: (joint: B2_Joint) -> Vector2 {
    check(joint, "constraint_force");
    return C.Joint_GetConstraintForce(to_c(joint));
} @UseResult

// The torque the joint applied on the last step, in newton-meters.
constraint_torque :: (joint: B2_Joint) -> float {
    check(joint, "constraint_torque");
    return C.Joint_GetConstraintTorque(to_c(joint));
} @UseResult

// Wakes both bodies, as after changing a joint's settings.
wake_bodies :: (joint: B2_Joint) {
    check_unlocked(joint, "wake_bodies");
    C.Joint_WakeBodies(to_c(joint));
}

// The pointer given as `B2_Joint_Def.user_data` or to [set_user_data], as a `*T`.
user_data :: (joint: B2_Joint, $T: Type) -> *T {
    check(joint, "user_data");
    return cast(*T) C.Joint_GetUserData(to_c(joint));
} @UseResult

// Replaces the joint's user data.
set_user_data :: (joint: B2_Joint, data: *$T) {
    check(joint, "set_user_data");
    C.Joint_SetUserData(to_c(joint), data);
}

// The current angle of body B relative to body A, in radians.
angle :: (j: B2_Revolute_Joint) -> float {
    check(j, "angle");
    return C.RevoluteJoint_GetCurrentAngle(to_c(j));
} @UseResult
// How fast body B turns relative to body A, in radians per second.
speed :: (j: B2_Revolute_Joint) -> float {
    check(j, "speed");
    return C.RevoluteJoint_GetCurrentSpeed(to_c(j));
} @UseResult
// The torque the motor applied on the last step.
motor_torque :: (j: B2_Revolute_Joint) -> float {
    check(j, "motor_torque");
    return C.RevoluteJoint_GetCurrentMotorTorque(to_c(j));
} @UseResult
// Turns the motor on or off.
enable_motor :: (j: B2_Revolute_Joint, on: bool) {
    check(j, "enable_motor");
    C.RevoluteJoint_EnableMotor(to_c(j), on);
}

// Sets the speed the motor drives towards, in radians per second.
set_motor_speed :: (j: B2_Revolute_Joint, speed: float) {
    check(j, "set_motor_speed");
    C.RevoluteJoint_SetTargetMotorSpeed(to_c(j), speed);
}

// Sets the most torque the motor may apply.
set_max_motor_torque :: (j: B2_Revolute_Joint, torque: float) {
    check(j, "set_max_motor_torque");
    C.RevoluteJoint_SetMaxMotorTorque(to_c(j), torque);
}

// Turns the angle limits on or off.
enable_limit :: (j: B2_Revolute_Joint, on: bool) {
    check(j, "enable_limit");
    C.RevoluteJoint_EnableLimit(to_c(j), on);
}

// Sets the angle limits, in radians. `lower` must not exceed `upper`.
set_limits :: (j: B2_Revolute_Joint, lower: float, upper: float) {
    check(j, "set_limits");
    assert(lower == lower && upper == upper && lower <= upper, "box2d.set_limits: lower % is above upper %", lower, upper);
    C.RevoluteJoint_SetLimits(to_c(j), lower, upper);
}

// Turns the angular spring on or off.
enable_spring :: (j: B2_Revolute_Joint, on: bool) {
    check(j, "enable_spring");
    C.RevoluteJoint_EnableSpring(to_c(j), on);
}

// Sets the angular spring's stiffness, as a frequency, and its damping ratio.
set_spring :: (j: B2_Revolute_Joint, hertz: float, damping_ratio: float) {
    check(j, "set_spring");
    C.RevoluteJoint_SetSpringHertz(to_c(j), hertz);
    C.RevoluteJoint_SetSpringDampingRatio(to_c(j), damping_ratio);
}

// How far body B has slid along the axis.
translation :: (j: B2_Prismatic_Joint) -> float {
    check(j, "translation");
    return C.PrismaticJoint_GetCurrentTranslation(to_c(j));
} @UseResult
// How fast body B slides along the axis.
speed :: (j: B2_Prismatic_Joint) -> float {
    check(j, "speed");
    return C.PrismaticJoint_GetCurrentSpeed(to_c(j));
} @UseResult
// The force the motor applied on the last step.
motor_force :: (j: B2_Prismatic_Joint) -> float {
    check(j, "motor_force");
    return C.PrismaticJoint_GetCurrentMotorForce(to_c(j));
} @UseResult
// Turns the motor on or off.
enable_motor :: (j: B2_Prismatic_Joint, on: bool) {
    check(j, "enable_motor");
    C.PrismaticJoint_EnableMotor(to_c(j), on);
}

// Sets the speed the motor drives towards.
set_motor_speed :: (j: B2_Prismatic_Joint, speed: float) {
    check(j, "set_motor_speed");
    C.PrismaticJoint_SetTargetMotorSpeed(to_c(j), speed);
}

// Sets the most force the motor may apply.
set_max_motor_force :: (j: B2_Prismatic_Joint, force: float) {
    check(j, "set_max_motor_force");
    C.PrismaticJoint_SetMaxMotorForce(to_c(j), force);
}

// Turns the translation limits on or off.
enable_limit :: (j: B2_Prismatic_Joint, on: bool) {
    check(j, "enable_limit");
    C.PrismaticJoint_EnableLimit(to_c(j), on);
}

// Sets the translation limits. `lower` must not exceed `upper`.
set_limits :: (j: B2_Prismatic_Joint, lower: float, upper: float) {
    check(j, "set_limits");
    assert(lower == lower && upper == upper && lower <= upper, "box2d.set_limits: lower % is above upper %", lower, upper);
    C.PrismaticJoint_SetLimits(to_c(j), lower, upper);
}

// Turns the spring along the axis on or off.
enable_spring :: (j: B2_Prismatic_Joint, on: bool) {
    check(j, "enable_spring");
    C.PrismaticJoint_EnableSpring(to_c(j), on);
}

// Sets the spring's stiffness, as a frequency, and its damping ratio.
set_spring :: (j: B2_Prismatic_Joint, hertz: float, damping_ratio: float) {
    check(j, "set_spring");
    C.PrismaticJoint_SetSpringHertz(to_c(j), hertz);
    C.PrismaticJoint_SetSpringDampingRatio(to_c(j), damping_ratio);
}

// The current distance between the two anchor points.
length :: (j: B2_Distance_Joint) -> float {
    check(j, "length");
    return C.DistanceJoint_GetCurrentLength(to_c(j));
} @UseResult
// The distance the joint holds, or the spring rests at.
rest_length :: (j: B2_Distance_Joint) -> float {
    check(j, "rest_length");
    return C.DistanceJoint_GetRestLength(to_c(j));
} @UseResult
// Changes the rest length. Must be positive.
set_rest_length :: (j: B2_Distance_Joint, length: float) {
    check(j, "set_rest_length");
    assert(length == length && length > 0, "box2d.set_rest_length: % isn't positive", length);
    C.DistanceJoint_SetRestLength(to_c(j), length);
}

// Makes the joint a spring, or rigid again.
enable_spring :: (j: B2_Distance_Joint, on: bool) {
    check(j, "enable_spring");
    C.DistanceJoint_EnableSpring(to_c(j), on);
}

// Sets the spring's stiffness, as a frequency, and its damping ratio.
set_spring :: (j: B2_Distance_Joint, hertz: float, damping_ratio: float) {
    check(j, "set_spring");
    C.DistanceJoint_SetSpringHertz(to_c(j), hertz);
    C.DistanceJoint_SetSpringDampingRatio(to_c(j), damping_ratio);
}

// Turns the length limits on or off.
enable_limit :: (j: B2_Distance_Joint, on: bool) {
    check(j, "enable_limit");
    C.DistanceJoint_EnableLimit(to_c(j), on);
}

// Sets the length limits. `min_length` must not exceed `max_length`.
set_limits :: (j: B2_Distance_Joint, min_length: float, max_length: float) {
    check(j, "set_limits");
    assert(min_length == min_length && max_length == max_length && min_length <= max_length, "box2d.set_limits: min % is above max %", min_length, max_length);
    C.DistanceJoint_SetLimits(to_c(j), min_length, max_length);
}

// Turns the motor on or off.
enable_motor :: (j: B2_Distance_Joint, on: bool) {
    check(j, "enable_motor");
    C.DistanceJoint_EnableMotor(to_c(j), on);
}

// Sets the speed the motor drives towards.
set_motor_speed :: (j: B2_Distance_Joint, speed: float) {
    check(j, "set_motor_speed");
    C.DistanceJoint_SetTargetMotorSpeed(to_c(j), speed);
}

// Sets the most force the motor may apply.
set_max_motor_force :: (j: B2_Distance_Joint, force: float) {
    check(j, "set_max_motor_force");
    C.DistanceJoint_SetMaxMotorForce(to_c(j), force);
}

// Turns the motor on or off.
enable_motor :: (j: B2_Wheel_Joint, on: bool) {
    check(j, "enable_motor");
    C.WheelJoint_EnableMotor(to_c(j), on);
}

// Sets the speed the motor turns the wheel towards, in radians per second.
set_motor_speed :: (j: B2_Wheel_Joint, speed: float) {
    check(j, "set_motor_speed");
    C.WheelJoint_SetTargetMotorSpeed(to_c(j), speed);
}

// Sets the most torque the motor may apply.
set_max_motor_torque :: (j: B2_Wheel_Joint, torque: float) {
    check(j, "set_max_motor_torque");
    C.WheelJoint_SetMaxMotorTorque(to_c(j), torque);
}

// The torque the motor applied on the last step.
motor_torque :: (j: B2_Wheel_Joint) -> float {
    check(j, "motor_torque");
    return C.WheelJoint_GetCurrentMotorTorque(to_c(j));
} @UseResult
// Turns the suspension spring on or off.
enable_spring :: (j: B2_Wheel_Joint, on: bool) {
    check(j, "enable_spring");
    C.WheelJoint_EnableSpring(to_c(j), on);
}

// Sets the suspension's stiffness, as a frequency, and its damping ratio.
set_spring :: (j: B2_Wheel_Joint, hertz: float, damping_ratio: float) {
    check(j, "set_spring");
    C.WheelJoint_SetSpringHertz(to_c(j), hertz);
    C.WheelJoint_SetSpringDampingRatio(to_c(j), damping_ratio);
}

// Turns the suspension's limits on or off.
enable_limit :: (j: B2_Wheel_Joint, on: bool) {
    check(j, "enable_limit");
    C.WheelJoint_EnableLimit(to_c(j), on);
}

// Sets the suspension's limits. `lower` must not exceed `upper`.
set_limits :: (j: B2_Wheel_Joint, lower: float, upper: float) {
    check(j, "set_limits");
    assert(lower == lower && upper == upper && lower <= upper, "box2d.set_limits: lower % is above upper %", lower, upper);
    C.WheelJoint_SetLimits(to_c(j), lower, upper);
}

// Sets the linear spring's stiffness, as a frequency, 0 being rigid, and its damping ratio.
set_linear_spring :: (j: B2_Weld_Joint, hertz: float, damping_ratio: float) {
    check(j, "set_linear_spring");
    C.WeldJoint_SetLinearHertz(to_c(j), hertz);
    C.WeldJoint_SetLinearDampingRatio(to_c(j), damping_ratio);
}

// Sets the angular spring's stiffness, as a frequency, 0 being rigid, and its damping ratio.
set_angular_spring :: (j: B2_Weld_Joint, hertz: float, damping_ratio: float) {
    check(j, "set_angular_spring");
    C.WeldJoint_SetAngularHertz(to_c(j), hertz);
    C.WeldJoint_SetAngularDampingRatio(to_c(j), damping_ratio);
}

// Sets the velocity of body B relative to body A that the motor drives towards.
set_linear_velocity :: (j: B2_Motor_Joint, velocity: Vector2) {
    check(j, "set_linear_velocity");
    C.MotorJoint_SetLinearVelocity(to_c(j), velocity);
}

// Sets the angular velocity of body B relative to body A that the motor drives towards.
set_angular_velocity :: (j: B2_Motor_Joint, velocity: float) {
    check(j, "set_angular_velocity");
    C.MotorJoint_SetAngularVelocity(to_c(j), velocity);
}

// Sets the most force the motor may apply to reach its velocity.
set_max_velocity_force :: (j: B2_Motor_Joint, force: float) {
    check(j, "set_max_velocity_force");
    C.MotorJoint_SetMaxVelocityForce(to_c(j), force);
}

// Sets the most torque the motor may apply to reach its angular velocity.
set_max_velocity_torque :: (j: B2_Motor_Joint, torque: float) {
    check(j, "set_max_velocity_torque");
    C.MotorJoint_SetMaxVelocityTorque(to_c(j), torque);
}

// The velocity of body B relative to body A that the mover drives towards, in m/s.
linear_velocity :: (j: B2_Mover_Joint) -> Vector2 {
    check(j, "linear_velocity");
    return C.MoverJoint_GetLinearVelocity(to_c(j));
} @UseResult

// Sets the velocity of body B relative to body A that the mover drives towards.
set_linear_velocity :: (j: B2_Mover_Joint, velocity: Vector2) {
    check(j, "set_linear_velocity");
    C.MoverJoint_SetLinearVelocity(to_c(j), velocity);
}

// The most force the mover may apply along x and along y, in newtons.
max_velocity_force :: (j: B2_Mover_Joint) -> Vector2 {
    check(j, "max_velocity_force");
    return C.MoverJoint_GetMaxVelocityForce(to_c(j));
} @UseResult

// Sets the most force the mover may apply along x and along y. 0 leaves that axis free.
set_max_velocity_force :: (j: B2_Mover_Joint, force: Vector2) {
    check(j, "set_max_velocity_force");
    assert(force.x == force.x && force.y == force.y && force.x >= 0 && force.y >= 0, "box2d.set_max_velocity_force: the force % must not be negative", force);
    C.MoverJoint_SetMaxVelocityForce(to_c(j), force);
}

// How far body B's frame is above body A's, along the y axis of body B's frame.
length :: (j: B2_Pogo_Joint) -> float {
    check(j, "length");
    return C.PogoJoint_GetCurrentLength(to_c(j));
} @UseResult

// The length the spring holds.
rest_length :: (j: B2_Pogo_Joint) -> float {
    check(j, "rest_length");
    return C.PogoJoint_GetRestLength(to_c(j));
} @UseResult

// Changes the length the spring holds.
set_rest_length :: (j: B2_Pogo_Joint, length: float) {
    check(j, "set_rest_length");
    assert(length == length && length >= 0 && length < FLOAT32_INFINITY, "box2d.set_rest_length: the length % must be finite and not negative", length);
    C.PogoJoint_SetRestLength(to_c(j), length);
}

// Sets the spring's stiffness, as a frequency, 0 turning it off, and its damping ratio.
set_spring :: (j: B2_Pogo_Joint, hertz: float, damping_ratio: float) {
    check(j, "set_spring");
    C.PogoJoint_SetSpringHertz(to_c(j), hertz);
    C.PogoJoint_SetSpringDampingRatio(to_c(j), damping_ratio);
}

// The spring's own speed, to carry over to the next pogo joint as `B2_Pogo_Joint_Def.velocity`.
speed :: (j: B2_Pogo_Joint) -> float {
    check(j, "speed");
    return C.PogoJoint_GetCurrentSpeed(to_c(j));
} @UseResult

// The impulse the spring applied in the last sub-step, along `normal`, in newton-seconds: the force times the sub-step.
// Carry it over to the next pogo joint as `B2_Pogo_Joint_Def.impulse`.
impulse :: (j: B2_Pogo_Joint) -> float {
    check(j, "impulse");
    return C.PogoJoint_GetImpulse(to_c(j));
} @UseResult

// ---- Events ---------------------------------------------------------------------------------------------------------

// Two shapes began touching. Only for shapes with `enable_contact_events`.
B2_Contact_Begin_Event :: struct {
    shape_a: B2_Shape;
    shape_b: B2_Shape;
    contact: B2_Contact;
}

// Two shapes stopped touching, or one was removed: either may no longer be valid.
B2_Contact_End_Event :: struct {
    shape_a: B2_Shape;
    shape_b: B2_Shape;
    contact: B2_Contact;
}

// Two shapes met faster than the world's hit threshold. Only for shapes with `enable_hit_events`.
B2_Contact_Hit_Event :: struct {
    shape_a: B2_Shape;
    shape_b: B2_Shape;
    contact: B2_Contact;
    point: Vector2;
    normal: Vector2; // From shape A to shape B.
    approach_speed: float;
}

// What contacts did during the last [step]. The slices point into the world and last until its next step or close.
B2_Contact_Events :: struct {
    begin: [] B2_Contact_Begin_Event;
    end: [] B2_Contact_End_Event;
    hit: [] B2_Contact_Hit_Event;
}

// The contact events of the last [step], to loop over with `for`. Borrowed until the next step.
//
// ```jai
// #import "Math";
// world := create_world();
// defer close(*world);
// ground := create_body(world);
// create_shape(ground, make_box(5, 0.5), .{ enable_contact_events = true });
// ball := create_body(world, .{ type = .DYNAMIC, position = .{ 0, 2 } });
// create_shape(ball, B2_Circle.{ radius = 0.5 }, .{ enable_contact_events = true });
//
// touched := false;
// for 1..60 {
//     step(world, 1.0 / 60);
//     for contact_events(world).begin if body_of(it.shape_b) == ball || body_of(it.shape_a) == ball touched = true;
// }
// assert(touched);
// ```
contact_events :: (world: B2_World) -> B2_Contact_Events {
    check_unlocked(world, "contact_events");
    e := C.World_GetContactEvents(to_c(world));
    result: B2_Contact_Events;
    result.begin = view(B2_Contact_Begin_Event, e.beginEvents, e.beginCount);
    result.end = view(B2_Contact_End_Event, e.endEvents, e.endCount);
    result.hit = view(B2_Contact_Hit_Event, e.hitEvents, e.hitCount);
    return result;
} @UseResult

// A shape entered a sensor.
B2_Sensor_Begin_Event :: struct {
    sensor: B2_Shape;
    visitor: B2_Shape;
}

// A shape left a sensor, or one of them was removed: either may no longer be valid.
B2_Sensor_End_Event :: struct {
    sensor: B2_Shape;
    visitor: B2_Shape;
}

// What sensors saw during the last [step]. Borrowed until the next step.
B2_Sensor_Events :: struct {
    begin: [] B2_Sensor_Begin_Event;
    end: [] B2_Sensor_End_Event;
}

// The sensor events of the last [step]. A sensor sees shapes with `enable_sensor_events`, and needs it set itself.
sensor_events :: (world: B2_World) -> B2_Sensor_Events {
    check_unlocked(world, "sensor_events");
    e := C.World_GetSensorEvents(to_c(world));
    return .{ view(B2_Sensor_Begin_Event, e.beginEvents, e.beginCount), view(B2_Sensor_End_Event, e.endEvents, e.endCount) };
} @UseResult

// A body moved during the last step.
B2_Body_Move_Event :: struct {
    user_data: *void;
    transform: B2_Transform;
    body: B2_Body;
    fell_asleep: bool;
}

// Every body that moved during the last [step], with where it went: the cheap way to update graphics. Borrowed until
// the next step.
body_move_events :: (world: B2_World) -> [] B2_Body_Move_Event {
    check_unlocked(world, "body_move_events");
    e := C.World_GetBodyEvents(to_c(world));
    return view(B2_Body_Move_Event, e.moveEvents, e.moveCount);
} @UseResult

// A joint's force or torque went over its threshold.
B2_Joint_Event :: struct {
    joint: B2_Joint;
    user_data: *void;
}

// The joints that went over their force or torque thresholds during the last [step]. Borrowed until the next step.
joint_events :: (world: B2_World) -> [] B2_Joint_Event {
    check_unlocked(world, "joint_events");
    e := C.World_GetJointEvents(to_c(world));
    return view(B2_Joint_Event, e.jointEvents, e.count);
} @UseResult

// ---- Queries --------------------------------------------------------------------------------------------------------

// The closest shape a ray hit, if `hit`.
B2_Ray_Result :: struct {
    shape: B2_Shape;
    point: Vector2;
    normal: Vector2;
    fraction: float; // Of the translation, from 0 to 1.
    node_visits: s32;
    leaf_visits: s32;
    hit: bool;
}

// Casts a ray from `origin` along `translation` and returns the first shape it meets, ignoring any it starts inside.
//
// ```jai
// #import "Math";
// world := create_world();
// defer close(*world);
// wall := create_body(world, .{ position = .{ 10, 0 } });
// create_shape(wall, make_box(1, 5));
//
// result := cast_ray_closest(world, .{ 0, 0 }, .{ 20, 0 });
// assert(result.hit && result.point == Vector2.{ 9, 0 } && result.normal == Vector2.{ -1, 0 });
// assert(abs(result.fraction - 0.45) < 0.0001);
// ```
cast_ray_closest :: (world: B2_World, origin: Vector2, translation: Vector2, filter := B2_Query_Filter.{}) -> B2_Ray_Result {
    check_unlocked(world, "cast_ray_closest");
    return from_c(C.World_CastRayClosest(to_c(world), origin, translation, to_c(filter)));
} @UseResult

// One shape a ray met, for [cast_ray]'s callback.
B2_Ray_Hit :: struct {
    shape: B2_Shape;
    point: Vector2;
    normal: Vector2;
    fraction: float;
}

// Casts a ray from `origin` along `translation`, calling `callback` with `user` for each shape it meets, in no
// particular order. The callback returns what to do next: -1 to ignore this shape, 0 to stop, `hit.fraction` to look
// only for nearer ones, or 1 to go on to all. It runs on this thread, in this context.
cast_ray :: (world: B2_World, origin: Vector2, translation: Vector2, user: *$T, callback: (user: *T, hit: B2_Ray_Hit) -> float, filter := B2_Query_Filter.{}) {
    check_unlocked(world, "cast_ray");
    Bound :: struct {
        f: type_of(callback);
        user: *T;
        caller: *#Context;
    }
    thunk :: (shape: C.ShapeId, point: Vector2, normal: Vector2, fraction: float, user_context: *void) -> float #c_call {
        b := cast(*Bound) user_context;
        result: float;
        push_context b.caller.* {
            result = b.f(b.user, .{ from_c(shape), point, normal, fraction });
        }
        return result;
    }
    bound := Bound.{ callback, user, *context };
    C.World_CastRay(to_c(world), origin, translation, to_c(filter), xx thunk, *bound);
}

// Calls `callback` with `user` for each shape whose bounding box overlaps `aabb`, until it returns false. It runs on
// this thread, in this context. The shapes themselves may not overlap the box: test them with [test_point] or
// [overlap_shape].
overlap_aabb :: (world: B2_World, aabb: B2_AABB, user: *$T, callback: (user: *T, shape: B2_Shape) -> bool, filter := B2_Query_Filter.{}) {
    check_unlocked(world, "overlap_aabb");
    assert(in_order(aabb.lower_bound, aabb.upper_bound), "box2d.overlap_aabb: the box's lower bound is above its upper bound");
    Bound :: struct {
        f: type_of(callback);
        user: *T;
        caller: *#Context;
    }
    thunk :: (shape: C.ShapeId, user_context: *void) -> bool #c_call {
        b := cast(*Bound) user_context;
        result: bool;
        push_context b.caller.* {
            result = b.f(b.user, from_c(shape));
        }
        return result;
    }
    bound := Bound.{ callback, user, *context };
    C.World_OverlapAABB(to_c(world), .{}, to_c(aabb), to_c(filter), xx thunk, *bound);
}

// The shapes whose bounding boxes overlap `aabb`, in an array from `context.allocator`.
overlap_aabb :: (world: B2_World, aabb: B2_AABB, filter := B2_Query_Filter.{}) -> [..] B2_Shape {
    found: [..] B2_Shape;
    overlap_aabb(world, aabb, *found, (found: *[..] B2_Shape, shape: B2_Shape) -> bool {
        array_add(found, shape);
        return true;
    }, filter);
    return found;
} @UseResult

// Calls `callback` with `user` for each shape that overlaps `proxy`, in world coordinates, until it returns false. It
// runs on this thread, in this context.
overlap_shape :: (world: B2_World, proxy: B2_Shape_Proxy, user: *$T, callback: (user: *T, shape: B2_Shape) -> bool, filter := B2_Query_Filter.{}) {
    check_unlocked(world, "overlap_shape");
    assert(proxy.count >= 1 && proxy.count <= 8, "box2d.overlap_shape: the proxy has % points; make it with make_proxy", proxy.count);
    Bound :: struct {
        f: type_of(callback);
        user: *T;
        caller: *#Context;
    }
    thunk :: (shape: C.ShapeId, user_context: *void) -> bool #c_call {
        b := cast(*Bound) user_context;
        result: bool;
        push_context b.caller.* {
            result = b.f(b.user, from_c(shape));
        }
        return result;
    }
    bound := Bound.{ callback, user, *context };
    C.World_OverlapShape(to_c(world), .{}, cast(*C.ShapeProxy) *proxy, to_c(filter), xx thunk, *bound);
}

// The shapes that overlap `proxy`, in an array from `context.allocator`.
//
// ```jai
// #import "Math";
// world := create_world();
// defer close(*world);
// crate := create_body(world, .{ position = .{ 3, 0 } });
// create_shape(crate, make_box(1, 1));
//
// near, _ := make_proxy(.[Vector2.{ 1.5, 0 }], radius = 0.6); // a circle reaching x = 2.1
// far, _ := make_proxy(.[Vector2.{ 1.5, 0 }], radius = 0.4); // one reaching x = 1.9
// assert(overlap_shape(world, near).count == 1);
// assert(overlap_shape(world, far).count == 0);
// ```
overlap_shape :: (world: B2_World, proxy: B2_Shape_Proxy, filter := B2_Query_Filter.{}) -> [..] B2_Shape {
    found: [..] B2_Shape;
    overlap_shape(world, proxy, *found, (found: *[..] B2_Shape, shape: B2_Shape) -> bool {
        array_add(found, shape);
        return true;
    }, filter);
    return found;
} @UseResult

// Casts `proxy`, in world coordinates, along `translation`, calling `callback` with `user` for each shape it meets, in
// no particular order, as [cast_ray] does for a ray. `hit.point` is where the proxy first touches the shape. A shape the
// proxy already overlaps is reported with a fraction of 0 and a zero normal. It runs on this thread, in this context.
cast_shape :: (world: B2_World, proxy: B2_Shape_Proxy, translation: Vector2, user: *$T, callback: (user: *T, hit: B2_Ray_Hit) -> float, filter := B2_Query_Filter.{}) {
    check_unlocked(world, "cast_shape");
    assert(proxy.count >= 1 && proxy.count <= 8, "box2d.cast_shape: the proxy has % points; make it with make_proxy", proxy.count);
    assert(finite(translation), "box2d.cast_shape: the translation % isn't finite", translation);
    Bound :: struct {
        f: type_of(callback);
        user: *T;
        caller: *#Context;
    }
    thunk :: (shape: C.ShapeId, point: Vector2, normal: Vector2, fraction: float, user_context: *void) -> float #c_call {
        b := cast(*Bound) user_context;
        result: float;
        push_context b.caller.* {
            result = b.f(b.user, .{ from_c(shape), point, normal, fraction });
        }
        return result;
    }
    bound := Bound.{ callback, user, *context };
    C.World_CastShape(to_c(world), .{}, cast(*C.ShapeProxy) *proxy, translation, to_c(filter), xx thunk, *bound);
}

// Casts `proxy`, in world coordinates, along `translation`, and returns the first shape it meets, if `hit`: where it
// touches, the shape's normal there, and the fraction of `translation` travelled. A shape the proxy starts inside is a
// hit at fraction 0 with a zero normal.
//
// ```jai
// #import "Math";
// world := create_world();
// defer close(*world);
// wall := create_body(world, .{ position = .{ 10, 0 } });
// create_shape(wall, make_box(1, 5)); // its face at x = 9
//
// ball, _ := make_proxy(.[Vector2.{ 0, 0 }], radius = 0.5);
// result := cast_shape_closest(world, ball, .{ 20, 0 });
// assert(result.hit && abs(result.fraction - 8.5 / 20) < 0.001); // the ball's edge reaches x = 9 after 8.5 m
// assert(abs(result.point.x - 9) < 0.01 && abs(result.normal.x + 1) < 0.001);
// ```
cast_shape_closest :: (world: B2_World, proxy: B2_Shape_Proxy, translation: Vector2, filter := B2_Query_Filter.{}) -> B2_Ray_Result {
    result: B2_Ray_Result;
    result.fraction = 1;
    cast_shape(world, proxy, translation, *result, (r: *B2_Ray_Result, hit: B2_Ray_Hit) -> float {
        if hit.fraction <= r.fraction {
            r.shape = hit.shape;
            r.point = hit.point;
            r.normal = hit.normal;
            r.fraction = hit.fraction;
            r.hit = true;
        }
        return hit.fraction;
    }, filter);
    return result;
} @UseResult

// ---- Character movers -----------------------------------------------------------------------------------------------

// A line, or the half plane beside it: the points `p` with `dot(normal, p) - offset` positive are in front.
B2_Plane :: struct {
    normal: Vector2;
    offset: float;
}

// Where a mover touches a shape, from [collide_mover]: `plane.normal` points from the shape towards the mover, and
// `plane.offset` is how far the mover must go along it to stop touching. `point` is the nearest point on the shape, in
// world coordinates.
B2_Plane_Result :: struct {
    plane: B2_Plane;
    point: Vector2;
    hit: bool; // False if the mover doesn't touch the shape; ignore the plane then.
}

// A plane for [solve_planes] and [clip_vector], usually one from [collide_mover].
B2_Collision_Plane :: struct {
    plane: B2_Plane;
    push_limit: float = FLOAT32_MAX; // The farthest the plane may push the mover, in meters: lower makes it soft.
    push: float; // How far it pushed, as [solve_planes] found.
    clip_velocity := true; // Whether [clip_vector] clips against it; turn it off for a soft plane.
}

// How far `mover`, a capsule in world coordinates, can go along `translation` before it hits something, as a fraction
// of `translation` from 0 to 1. It stops touching the shape, 0.005 m (Box2D's linear slop) into it. Unlike
// [cast_shape], shapes the mover already overlaps don't stop it, so that it can move out of them, and one it only
// touches lets it move 0.005 m closer. The capsule's radius must be above 0.01 m.
cast_mover :: (world: B2_World, mover: B2_Capsule, translation: Vector2, filter := B2_Query_Filter.{}) -> float {
    check_unlocked(world, "cast_mover");
    assert(mover.radius == mover.radius && mover.radius > 2 * LINEAR_SLOP, "box2d.cast_mover: the capsule's radius % must be above %", mover.radius, 2 * LINEAR_SLOP);
    assert(finite(translation), "box2d.cast_mover: the translation % isn't finite", translation);
    return C.World_CastMover(to_c(world), .{}, cast(*C.Capsule) *mover, translation, to_c(filter));
} @UseResult

// Calls `callback` with `user` for each shape that `mover`, a capsule in world coordinates, touches, with the plane it
// touches it on, until it returns false. Feed the planes to [solve_planes] to push the mover out. It runs on this
// thread, in this context.
collide_mover :: (world: B2_World, mover: B2_Capsule, user: *$T, callback: (user: *T, shape: B2_Shape, plane: B2_Plane_Result) -> bool, filter := B2_Query_Filter.{}) {
    check_unlocked(world, "collide_mover");
    assert(mover.radius == mover.radius && mover.radius >= 0, "box2d.collide_mover: the capsule's radius % is negative", mover.radius);
    Bound :: struct {
        f: type_of(callback);
        user: *T;
        caller: *#Context;
    }
    thunk :: (shape: C.ShapeId, plane: *C.PlaneResult, user_context: *void) -> bool #c_call {
        b := cast(*Bound) user_context;
        result: bool;
        push_context b.caller.* {
            // Box2D gives the point in the shape's body frame, though its header says world coordinates.
            p := (cast(*B2_Plane_Result) plane).*;
            p.point = transform_point(from_c(C.Body_GetTransform(C.Shape_GetBody(shape))), p.point);
            result = b.f(b.user, from_c(shape), p);
        }
        return result;
    }
    bound := Bound.{ callback, user, *context };
    C.World_CollideMover(to_c(world), .{}, cast(*C.Capsule) *mover, to_c(filter), xx thunk, *bound);
}

// The planes on which `mover` touches the world, as rigid planes that clip velocity, in an array from
// `context.allocator`: what [solve_planes] takes.
collide_mover :: (world: B2_World, mover: B2_Capsule, filter := B2_Query_Filter.{}) -> [..] B2_Collision_Plane {
    found: [..] B2_Collision_Plane;
    collide_mover(world, mover, *found, (found: *[..] B2_Collision_Plane, shape: B2_Shape, plane: B2_Plane_Result) -> bool {
        if plane.hit array_add(found, .{ plane = plane.plane });
        return true;
    }, filter);
    return found;
} @UseResult

// Finds how far a mover can go towards `target_delta` from where `planes` were found, pushing it out along each plane
// as far as that plane's `push_limit`, and records each plane's `push`. Box2D leaves the mover 0.005 m (its linear
// slop) into each plane, so that it stays in contact. Returns the movement and how many iterations it took, at most 20.
//
// ```jai
// #import "Math";
// floor := B2_Collision_Plane.[.{ plane = .{ normal = .{ 0, 1 }, offset = 0.1 } }]; // 0.1 m into the floor
// delta := solve_planes(.{ 1, 0 }, floor);
// assert(abs(delta.x - 1) < 0.0001 && abs(delta.y - 0.095) < 0.0001); // pushed out, less the slop
// assert(clip_vector(.{ 3, -2 }, floor) == Vector2.{ 3, 0 }); // no more falling into it
// ```
solve_planes :: (target_delta: Vector2, planes: [] B2_Collision_Plane) -> delta: Vector2, iterations: int {
    result := C.SolvePlanes(target_delta, cast(*C.CollisionPlane) planes.data, cast(s32) planes.count);
    return result.delta, result.iterationCount;
}

// `vector`, such as a velocity, without the part going into any of `planes` that pushed the mover in the last
// [solve_planes] and has `clip_velocity` set.
clip_vector :: (vector: Vector2, planes: [] B2_Collision_Plane) -> Vector2 {
    return C.ClipVector(vector, cast(*C.CollisionPlane) planes.data, cast(s32) planes.count);
} @UseResult

// ---- Explosions -----------------------------------------------------------------------------------------------------

// An explosion, for [explode].
B2_Explosion_Def :: struct {
    mask_bits: u64 = 0xFFFF_FFFF_FFFF_FFFF; // Only shapes whose category meets these are pushed.
    position: Vector2; // The center, in world coordinates.
    radius: float; // Within this distance, shapes get the full impulse.
    falloff: float; // Beyond `radius`, the impulse falls linearly to 0 over this distance.
    impulse_per_length: float; // In newton-seconds per meter of the shape's width facing the center. Negative implodes.
}

// Pushes every dynamic body with a circle, capsule or polygon within `radius + falloff` of the center, as an impulse
// at each shape's point nearest the center, directed away from it:
//
// ```text
// impulse = impulse_per_length * width * scale
// ```
//
// where width is the shape's extent across the line from the center, and scale is 1 up to `radius` and falls
// linearly to 0 at `radius + falloff`. Sleeping bodies are woken. Fails on a closed world, during a step, or for
// values Box2D rejects: a negative or non-finite radius or falloff, or a non-finite position or impulse.
//
// ```jai
// #import "Math";
// world := create_world(.{ gravity = .{ 0, 0 } });
// defer close(*world);
// ball := create_body(world, .{ type = .DYNAMIC, position = .{ 2, 0 } });
// create_shape(ball, B2_Circle.{ radius = 0.5 }, .{ density = 1 });
//
// assert(explode(world, .{ radius = 5, impulse_per_length = 3 }) == "");
// // 3 N·s/m on a ball 1 m wide, of mass π/4 kg, away from the origin.
// assert(abs(linear_velocity(ball).x - 3 / (PI / 4)) < 0.001 && abs(linear_velocity(ball).y) < 0.0001);
// ```
explode :: (world: B2_World, def: B2_Explosion_Def) -> error: string {
    error := unlocked_error(world, "explode");
    if error return error;
    c := C.ExplosionDef.{ def.mask_bits, def.position, def.radius, def.falloff, def.impulse_per_length };
    begin_capture();
    C.World_Explode(to_c(world), *c);
    reason := end_capture();
    if reason return tprint("box2d.explode: %", reason);
    return "";
}

// ---- Snapshots ------------------------------------------------------------------------------------------------------

// Saves everything that decides what the world does next, as bytes from `context.allocator`; free them with
// `array_free`. [restore] puts the world back as it was, and [create_world_from_snapshot] makes a copy, which then
// steps exactly as the original would. User data and callbacks aren't saved. The format may change with Box2D's
// version, which marks snapshots experimental.
//
// ```jai
// #import "Math";
// world := create_world();
// defer close(*world);
// ball := create_body(world, .{ type = .DYNAMIC, position = .{ 0, 10 } });
// create_shape(ball, B2_Circle.{ radius = 0.5 });
//
// saved := snapshot(world);
// defer array_free(saved);
// for 1..30 step(world, 1.0 / 60);
// later := position(ball);
//
// assert(restore(world, saved) == "");
// assert(position(ball) == Vector2.{ 0, 10 }); // the same id, back where it was
// for 1..30 step(world, 1.0 / 60);
// assert(position(ball) == later); // and it falls exactly as before
// ```
snapshot :: (world: B2_World) -> [] u8 {
    check_unlocked(world, "snapshot");
    size := C.World_GetSnapshot(to_c(world), null, 0);
    image := NewArray(size, u8, false);
    written := C.World_GetSnapshot(to_c(world), image.data, size);
    assert(written == size, "box2d.snapshot: Box2D asked for % bytes and then for %", size, written);
    return image;
} @UseResult

// Puts the world back as it was when `image` was saved from it with [snapshot]. Every id
// from this world stays valid for the objects that existed then; objects made since are gone. User data on bodies,
// shapes and joints becomes null; the world's own user data and callbacks stay. Not allowed during a step.
//
// Fails, leaving the world as it was, for an image that isn't a snapshot of this version of Box2D. An image that
// passes that check but is damaged further in leaves the world unusable: close it.
restore :: (world: B2_World, image: [] u8) -> error: string {
    error := unlocked_error(world, "restore");
    if error return error;
    if image.count < 1 || image.count > S32_MAX return tprint("box2d.restore: an image of % bytes isn't a snapshot", image.count);
    begin_capture();
    ok := C.World_RestoreFromSnapshot(to_c(world), image.data, cast(s32) image.count);
    reason := end_capture();
    if !ok return tprint("box2d.restore: %", ifx reason then reason else "the image isn't a snapshot of this version of Box2D");
    return "";
}

// Makes a new world from an image saved with [snapshot], running on `worker_count` threads. Its bodies, shapes and
// joints have the original's slots, so it steps exactly as the original would, but they have no user data, and the
// world has no callbacks. Pair it with [close], which is safe even when this fails. Fails for an image that isn't a
// snapshot of this version of Box2D, or when 128 worlds are open.
create_world_from_snapshot :: (image: [] u8, worker_count := 1) -> B2_World, error: string {
    if worker_count < 1 return .{}, tprint("box2d.create_world_from_snapshot: worker_count is %; it must be at least 1", worker_count);
    if image.count < 1 || image.count > S32_MAX return .{}, tprint("box2d.create_world_from_snapshot: an image of % bytes isn't a snapshot", image.count);
    install_log_hook();
    workers := cast(s32) min(worker_count, C.MAX_WORKERS);
    begin_capture();
    id := C.CreateWorldFromSnapshot(image.data, cast(s32) image.count, workers);
    reason := end_capture();
    if id.index1 == 0 {
        return .{}, tprint("box2d.create_world_from_snapshot: %", ifx reason then reason else "the image isn't a snapshot of this version of Box2D, or all worlds are in use");
    }
    state := New(World_State);
    state.allocator = context.allocator;
    state.worker_count = workers;
    C.World_SetUserData(id, state);
    return from_c(id), "";
} @Opens

// ---- Debug drawing --------------------------------------------------------------------------------------------------

// Procedures that draw what [draw] describes, each given `user`. Leave out any you don't need. Points, circles,
// capsules, segments and boxes are in world coordinates; polygons and solid circles are in their body's frame, placed
// by `transform`. Colors are 0xRRGGBB. Slices and text are borrowed for the call.
B2_Debug_Draw :: struct(T: Type) {
    polygon: (user: *T, transform: B2_Transform, vertices: [] Vector2, color: u32); // An outline.
    solid_polygon: (user: *T, transform: B2_Transform, vertices: [] Vector2, radius: float, color: u32); // Rounded by `radius`.
    circle: (user: *T, circle: B2_Circle, color: u32); // An outline.
    solid_circle: (user: *T, transform: B2_Transform, circle: B2_Circle, color: u32); // Draw a line to show its rotation.
    solid_capsule: (user: *T, capsule: B2_Capsule, color: u32);
    segment: (user: *T, segment: B2_Segment, color: u32);
    transform: (user: *T, transform: B2_Transform); // Axes of a length of your choosing.
    point: (user: *T, point: Vector2, size: float, color: u32); // `size` is in pixels.
    text: (user: *T, point: Vector2, text: string, color: u32);
    bounds: (user: *T, aabb: B2_AABB, color: u32);
}

// What [draw] draws. The defaults are Box2D's: shapes only.
B2_Draw_Options :: struct {
    drawing_bounds := B2_AABB.{ .{ -FLOAT32_MAX, -FLOAT32_MAX }, .{ FLOAT32_MAX, FLOAT32_MAX } }; // Only what's inside.
    force_scale: float = 1; // Meters per newton, for contact and joint forces.
    joint_scale: float = 1;
    shapes := true;
    joints: bool;
    joint_extras: bool;
    bounds: bool; // Each shape's bounding box.
    mass: bool; // Each dynamic body's center of mass and mass.
    body_names: bool;
    contacts: bool;
    anchor_a: bool; // Contact points on shape A, instead of B.
    contact_normals: bool;
    contact_forces: bool;
    friction_forces: bool;
    contact_features: bool;
    chain_normals: bool;
    graph_colors: bool; // Color shapes by Box2D's constraint graph.
    islands: bool;
}

// Describes the world to the procedures in `drawer`, each called with `user`, for drawing it as Box2D's own samples
// do. Shapes come in colors by their state, such as asleep or static, or in `B2_Surface_Material.custom_color` where
// that isn't 0. It runs on this thread, in this context. Not allowed during a step.
//
// ```jai
// #import "Math";
// world := create_world();
// defer close(*world);
// box := create_body(world, .{ type = .DYNAMIC, position = .{ 1, 2 } });
// create_shape(box, make_box(0.5, 0.25));
//
// Seen :: struct {
//     count: int;
//     transform: B2_Transform;
//     vertices: int;
// }
// seen: Seen;
// draw(world, *seen, B2_Debug_Draw(Seen).{ solid_polygon = (s: *Seen, transform: B2_Transform, vertices: [] Vector2, radius: float, color: u32) {
//     s.count += 1;
//     s.transform = transform;
//     s.vertices = vertices.count;
// } });
// assert(seen.count == 1 && seen.vertices == 4 && seen.transform.p == Vector2.{ 1, 2 });
// ```
draw :: (world: B2_World, user: *$T, drawer: B2_Debug_Draw(T), options := B2_Draw_Options.{}) {
    check_unlocked(world, "draw");
    assert(in_order(options.drawing_bounds.lower_bound, options.drawing_bounds.upper_bound),
           "box2d.draw: the drawing bounds' lower bound is above their upper bound");
    Bound :: struct {
        d: B2_Debug_Draw(T);
        user: *T;
        caller: *#Context;
    }
    polygon :: (transform: C.Transform, vertices: *Vector2, count: s32, color: C.HexColor, user_context: *void) #c_call {
        b := cast(*Bound) user_context;
        push_context b.caller.* {
            b.d.polygon(b.user, from_c(transform), view(Vector2, vertices, count), cast(u32) color);
        }
    }
    solid_polygon :: (transform: C.Transform, vertices: *Vector2, count: s32, radius: float, color: C.HexColor, user_context: *void) #c_call {
        b := cast(*Bound) user_context;
        push_context b.caller.* {
            b.d.solid_polygon(b.user, from_c(transform), view(Vector2, vertices, count), radius, cast(u32) color);
        }
    }
    circle :: (center: Vector2, radius: float, color: C.HexColor, user_context: *void) #c_call {
        b := cast(*Bound) user_context;
        push_context b.caller.* {
            b.d.circle(b.user, .{ center, radius }, cast(u32) color);
        }
    }
    solid_circle :: (transform: C.Transform, center: Vector2, radius: float, color: C.HexColor, user_context: *void) #c_call {
        b := cast(*Bound) user_context;
        push_context b.caller.* {
            b.d.solid_circle(b.user, from_c(transform), .{ center, radius }, cast(u32) color);
        }
    }
    solid_capsule :: (p1: Vector2, p2: Vector2, radius: float, color: C.HexColor, user_context: *void) #c_call {
        b := cast(*Bound) user_context;
        push_context b.caller.* {
            b.d.solid_capsule(b.user, .{ p1, p2, radius }, cast(u32) color);
        }
    }
    segment :: (p1: Vector2, p2: Vector2, color: C.HexColor, user_context: *void) #c_call {
        b := cast(*Bound) user_context;
        push_context b.caller.* {
            b.d.segment(b.user, .{ p1, p2 }, cast(u32) color);
        }
    }
    transform :: (transform: C.Transform, user_context: *void) #c_call {
        b := cast(*Bound) user_context;
        push_context b.caller.* {
            b.d.transform(b.user, from_c(transform));
        }
    }
    point :: (p: Vector2, size: float, color: C.HexColor, user_context: *void) #c_call {
        b := cast(*Bound) user_context;
        push_context b.caller.* {
            b.d.point(b.user, p, size, cast(u32) color);
        }
    }
    text :: (p: Vector2, s: *u8, color: C.HexColor, user_context: *void) #c_call {
        b := cast(*Bound) user_context;
        push_context b.caller.* {
            b.d.text(b.user, p, to_string(s), cast(u32) color);
        }
    }
    bounds :: (aabb: C.AABB, color: C.HexColor, user_context: *void) #c_call {
        b := cast(*Bound) user_context;
        push_context b.caller.* {
            b.d.bounds(b.user, from_c(aabb), cast(u32) color);
        }
    }
    bound := Bound.{ drawer, user, *context };
    c := C.DefaultDebugDraw();
    if drawer.polygon c.DrawPolygonFcn = polygon;
    if drawer.solid_polygon c.DrawSolidPolygonFcn = solid_polygon;
    if drawer.circle c.DrawCircleFcn = circle;
    if drawer.solid_circle c.DrawSolidCircleFcn = solid_circle;
    if drawer.solid_capsule c.DrawSolidCapsuleFcn = solid_capsule;
    if drawer.segment c.DrawLineFcn = segment;
    if drawer.transform c.DrawTransformFcn = transform;
    if drawer.point c.DrawPointFcn = point;
    if drawer.text c.DrawStringFcn = text;
    if drawer.bounds c.DrawBoundsFcn = bounds;
    c.drawingBounds = to_c(options.drawing_bounds);
    c.forceScale = options.force_scale;
    c.jointScale = options.joint_scale;
    c.drawShapes = options.shapes;
    c.drawJoints = options.joints;
    c.drawJointExtras = options.joint_extras;
    c.drawBounds = options.bounds;
    c.drawMass = options.mass;
    c.drawBodyNames = options.body_names;
    c.drawContacts = options.contacts;
    c.drawAnchorA = options.anchor_a;
    c.drawContactNormals = options.contact_normals;
    c.drawContactForces = options.contact_forces;
    c.drawFrictionForces = options.friction_forces;
    c.drawContactFeatures = options.contact_features;
    c.drawChainNormals = options.chain_normals;
    c.drawGraphColors = options.graph_colors;
    c.drawIslands = options.islands;
    c._context = *bound;
    C.World_Draw(to_c(world), *c);
}

// ---- World callbacks ------------------------------------------------------------------------------------------------

// Calls `callback` with `user` for each contact of shapes with `enable_pre_solve_events`, after Box2D updates the
// contact and before it solves it, during [step]. Set `manifold.point_count` to 0 to cancel the contact for this step.
// Don't change the world from inside. With one worker it runs in the context that called [step]; with more, it may
// run on Box2D's threads, at the same time as itself, in a fresh context. Replaces any earlier one.
set_pre_solve :: (world: B2_World, user: *$T, callback: (user: *T, shape_a: B2_Shape, shape_b: B2_Shape, manifold: *B2_Manifold)) {
    check_unlocked(world, "set_pre_solve");
    state := world_state(world, "set_pre_solve");
    state.pre_solve_user = user;
    state.pre_solve_proc = cast(*void) callback;
    state.pre_solve_call = (state: *World_State, a: B2_Shape, b: B2_Shape, manifold: *B2_Manifold) {
        f := cast(type_of(callback)) state.pre_solve_proc;
        f(cast(*T) state.pre_solve_user, a, b, manifold);
    };
    C.World_SetPreSolveCallback(to_c(world), xx pre_solve_thunk, null, state);
}

// Removes the pre-solve callback.
clear_pre_solve :: (world: B2_World) {
    check_unlocked(world, "clear_pre_solve");
    state := world_state(world, "clear_pre_solve");
    state.pre_solve_call = null;
    C.World_SetPreSolveCallback(to_c(world), null, null, null);
}

// Calls `callback` with `user` when a pair of shapes, one with `enable_custom_filtering`, might start a contact; it
// returns false to keep them from colliding. It runs during [step] and [create_shape], as [set_pre_solve] says.
// Replaces any earlier one.
set_custom_filter :: (world: B2_World, user: *$T, callback: (user: *T, shape_a: B2_Shape, shape_b: B2_Shape) -> bool) {
    check_unlocked(world, "set_custom_filter");
    state := world_state(world, "set_custom_filter");
    state.filter_user = user;
    state.filter_proc = cast(*void) callback;
    state.filter_call = (state: *World_State, a: B2_Shape, b: B2_Shape) -> bool {
        f := cast(type_of(callback)) state.filter_proc;
        return f(cast(*T) state.filter_user, a, b);
    };
    C.World_SetCustomFilterCallback(to_c(world), xx custom_filter_thunk, state);
}

// Removes the custom filter callback: every pair the filters allow collides.
clear_custom_filter :: (world: B2_World) {
    check_unlocked(world, "clear_custom_filter");
    state := world_state(world, "clear_custom_filter");
    state.filter_call = null;
    C.World_SetCustomFilterCallback(to_c(world), null, null);
}

// ---- Geometry -------------------------------------------------------------------------------------------------------

// The rotation by `radians`, counter-clockwise. Box2D's own cosine and sine, the same on every platform, are within
// 0.002 of the true ones, and always of unit length.
make_rot :: (radians: float) -> B2_Rot {
    cs := C.ComputeCosSin(radians);
    return .{ cs.cosine, cs.sine };
} @UseResult

// The rotation's angle in radians, from -π to π. Box2D's own arctangent, the same on every platform, is within about
// 0.0001 of the true one.
angle :: (q: B2_Rot) -> float {
    return C.Atan2(q.s, q.c);
} @UseResult

// `v` rotated by `q`.
rotate :: (q: B2_Rot, v: Vector2) -> Vector2 {
    return .{ q.c * v.x - q.s * v.y, q.s * v.x + q.c * v.y };
} @UseResult

// `point` moved from the transform's frame into the one it's relative to.
transform_point :: (t: B2_Transform, point: Vector2) -> Vector2 {
    return rotate(t.q, point) + t.p;
} @UseResult

// A box `2 * half_width` wide and `2 * half_height` high, centered on the body's origin. Both must be positive.
//
// ```jai
// #import "Math";
// box := make_box(2, 1);
// assert(box.count == 4 && box.vertices[0] == Vector2.{ -2, -1 } && box.vertices[2] == Vector2.{ 2, 1 });
// assert(abs(compute_mass(box, density = 3).mass - 24) < 0.0001); // 4 by 2, at 3 kg/m²
// ```
make_box :: (half_width: float, half_height: float) -> B2_Polygon {
    check_extents(half_width, half_height, "make_box");
    return from_c(C.MakeBox(half_width, half_height));
} @UseResult

// A box centered on `center` in the body's frame and turned by `rotation`.
make_box :: (half_width: float, half_height: float, center: Vector2, rotation := B2_Rot.{}) -> B2_Polygon {
    check_extents(half_width, half_height, "make_box");
    return from_c(C.MakeOffsetBox(half_width, half_height, center, to_c(rotation)));
} @UseResult

// A box with corners rounded by `radius`, which adds to its size.
make_rounded_box :: (half_width: float, half_height: float, radius: float) -> B2_Polygon {
    check_extents(half_width, half_height, "make_rounded_box");
    assert(radius == radius && radius >= 0, "box2d.make_rounded_box: the radius % is negative", radius);
    return from_c(C.MakeRoundedBox(half_width, half_height, radius));
} @UseResult

// A square, `2 * half_width` on each side.
make_square :: (half_width: float) -> B2_Polygon {
    return make_box(half_width, half_width);
} @UseResult

// The convex hull of 3 to 8 points, with corners rounded by `radius`. Fails for other counts, or when the points are
// nearly in a line, or closer together than 0.005, so that no hull remains.
//
// ```jai
// #import "Math";
// triangle, error := make_polygon(.[Vector2.{ 0, 0 }, .{ 2, 0 }, .{ 0, 2 }, .{ 0.5, 0.5 }]); // the last is inside
// assert(error == "" && triangle.count == 3);
// _, flat := make_polygon(.[Vector2.{ 0, 0 }, .{ 1, 0 }, .{ 2, 0 }]);
// assert(flat != "");
// ```
make_polygon :: (points: [] Vector2, radius := 0.0) -> B2_Polygon, error: string {
    if points.count < 3 || points.count > 8 return .{}, tprint("box2d.make_polygon: % points; a polygon needs 3 to 8", points.count);
    if !(radius == radius && radius >= 0) return .{}, tprint("box2d.make_polygon: the radius % is negative", radius);
    for points if !finite(it) return .{}, tprint("box2d.make_polygon: point % is %", it_index, it);
    hull := C.ComputeHull(points.data, cast(s32) points.count);
    if hull.count == 0 return .{}, "box2d.make_polygon: the points have no hull: they're in a line, or too close together";
    return from_c(C.MakePolygon(*hull, radius)), "";
} @UseResult

// A shape proxy for [overlap_shape]: the convex hull of 1 to 8 points, grown by `radius`. One point and a radius is a
// circle, two a capsule. Fails for other counts or a negative radius.
make_proxy :: (points: [] Vector2, radius := 0.0) -> B2_Shape_Proxy, error: string {
    if points.count < 1 || points.count > 8 return .{}, tprint("box2d.make_proxy: % points; a proxy needs 1 to 8", points.count);
    if !(radius == radius && radius >= 0) return .{}, tprint("box2d.make_proxy: the radius % is negative", radius);
    return from_c(C.MakeProxy(points.data, cast(s32) points.count, radius)), "";
} @UseResult

// A shape proxy made from 1 to 8 points in a frame of their own, placed at `position` and turned by `rotation`.
make_proxy :: (points: [] Vector2, radius: float, position: Vector2, rotation := B2_Rot.{}) -> B2_Shape_Proxy, error: string {
    if points.count < 1 || points.count > 8 return .{}, tprint("box2d.make_proxy: % points; a proxy needs 1 to 8", points.count);
    if !(radius == radius && radius >= 0) return .{}, tprint("box2d.make_proxy: the radius % is negative", radius);
    return from_c(C.MakeOffsetProxy(points.data, cast(s32) points.count, radius, position, to_c(rotation))), "";
} @UseResult

// The mass of a circle of this density, with its center and its inertia about that center.
compute_mass :: (circle: B2_Circle, density: float) -> B2_Mass_Data {
    return from_c(C.ComputeCircleMass(cast(*C.Circle) *circle, density));
} @UseResult
// The mass of a capsule of this density.
compute_mass :: (capsule: B2_Capsule, density: float) -> B2_Mass_Data {
    return from_c(C.ComputeCapsuleMass(cast(*C.Capsule) *capsule, density));
} @UseResult
// The mass of a polygon of this density.
compute_mass :: (polygon: B2_Polygon, density: float) -> B2_Mass_Data {
    return from_c(C.ComputePolygonMass(cast(*C.Polygon) *polygon, density));
} @UseResult

// True if `point` is inside the circle. Both are in the same frame.
contains :: (circle: B2_Circle, point: Vector2) -> bool {
    return C.PointInCircle(cast(*C.Circle) *circle, point);
} @UseResult
// True if `point` is inside the capsule.
contains :: (capsule: B2_Capsule, point: Vector2) -> bool {
    return C.PointInCapsule(cast(*C.Capsule) *capsule, point);
} @UseResult
// True if `point` is inside the polygon, rounding included.
contains :: (polygon: B2_Polygon, point: Vector2) -> bool {
    return C.PointInPolygon(cast(*C.Polygon) *polygon, point);
} @UseResult

// Casts a ray at a circle, from `origin` along `translation`, both in the circle's frame.
cast_ray :: (circle: B2_Circle, origin: Vector2, translation: Vector2) -> B2_Cast_Output {
    input := C.RayCastInput.{ origin, translation, 1 };
    return from_c(C.CastRayCircle(cast(*C.Circle) *circle, *input));
} @UseResult
// Casts a ray at a capsule.
cast_ray :: (capsule: B2_Capsule, origin: Vector2, translation: Vector2) -> B2_Cast_Output {
    input := C.RayCastInput.{ origin, translation, 1 };
    return from_c(C.CastRayCapsule(cast(*C.Capsule) *capsule, *input));
} @UseResult
// Casts a ray at a polygon.
cast_ray :: (polygon: B2_Polygon, origin: Vector2, translation: Vector2) -> B2_Cast_Output {
    input := C.RayCastInput.{ origin, translation, 1 };
    return from_c(C.CastRayPolygon(cast(*C.Polygon) *polygon, *input));
} @UseResult
// Casts a ray at a segment, which a one-sided segment only stops from its right side.
cast_ray :: (segment: B2_Segment, origin: Vector2, translation: Vector2, one_sided := false) -> B2_Cast_Output {
    input := C.RayCastInput.{ origin, translation, 1 };
    return from_c(C.CastRaySegment(cast(*C.Segment) *segment, *input, one_sided));
} @UseResult

// Casts `proxy` along `translation` at a circle, both in the circle's frame. With `can_encroach`, a proxy with a radius
// that starts touching may move a little closer. A proxy that starts overlapping hits at fraction 0.
cast_shape :: (circle: B2_Circle, proxy: B2_Shape_Proxy, translation: Vector2, can_encroach := false) -> B2_Cast_Output {
    input := C.ShapeCastInput.{ (cast(*C.ShapeProxy) *proxy).*, translation, 1, can_encroach };
    return from_c(C.CastShapeCircle(cast(*C.Circle) *circle, *input));
} @UseResult
// Casts `proxy` at a capsule.
cast_shape :: (capsule: B2_Capsule, proxy: B2_Shape_Proxy, translation: Vector2, can_encroach := false) -> B2_Cast_Output {
    input := C.ShapeCastInput.{ (cast(*C.ShapeProxy) *proxy).*, translation, 1, can_encroach };
    return from_c(C.CastShapeCapsule(cast(*C.Capsule) *capsule, *input));
} @UseResult
// Casts `proxy` at a segment.
cast_shape :: (segment: B2_Segment, proxy: B2_Shape_Proxy, translation: Vector2, can_encroach := false) -> B2_Cast_Output {
    input := C.ShapeCastInput.{ (cast(*C.ShapeProxy) *proxy).*, translation, 1, can_encroach };
    return from_c(C.CastShapeSegment(cast(*C.Segment) *segment, *input));
} @UseResult
// Casts `proxy` at a polygon.
//
// ```jai
// #import "Math";
// box := make_box(1, 1); // its right face at x = 1
// ball, _ := make_proxy(.[Vector2.{ 5, 0 }], radius = 0.5);
// out := cast_shape(box, ball, .{ -10, 0 });
// assert(out.hit && abs(out.fraction - 0.35) < 0.001); // 3.5 m of the 10
// ```
cast_shape :: (polygon: B2_Polygon, proxy: B2_Shape_Proxy, translation: Vector2, can_encroach := false) -> B2_Cast_Output {
    input := C.ShapeCastInput.{ (cast(*C.ShapeProxy) *proxy).*, translation, 1, can_encroach };
    return from_c(C.CastShapePolygon(cast(*C.Polygon) *polygon, *input));
} @UseResult

#scope_module

SECRET_COOKIE :: 1152023; // B2_SECRET_COOKIE, which Box2D's definitions carry.

LINEAR_SLOP :: 0.005; // B2_LINEAR_SLOP at one length unit per meter.
HUGE :: 100000.0; // B2_HUGE at one length unit per meter.

// What this module keeps for each world, pointed to by Box2D's world user data.
World_State :: struct {
    allocator: Allocator;
    caller: *#Context; // The context that called step, while it runs.
    stepping: bool;
    worker_count: s32;
    user_data: *void;
    pre_solve_user: *void;
    pre_solve_proc: *void;
    pre_solve_call: (state: *World_State, a: B2_Shape, b: B2_Shape, manifold: *B2_Manifold);
    filter_user: *void;
    filter_proc: *void;
    filter_call: (state: *World_State, a: B2_Shape, b: B2_Shape) -> bool;
}

world_state :: (world: B2_World, $name: string) -> *World_State {
    assert(is_valid(world), "box2d.%: the world is zero or closed", name);
    return cast(*World_State) C.World_GetUserData(to_c(world));
}

// The state of the world an object is in. The object must be valid.
state_of :: (x: B2_Body) -> *World_State {
    return cast(*World_State) C.World_GetUserData(C.Body_GetWorld(to_c(x)));
}

state_of :: (x: B2_Shape) -> *World_State {
    return cast(*World_State) C.World_GetUserData(C.Shape_GetWorld(to_c(x)));
}

state_of :: (x: B2_Chain) -> *World_State {
    return cast(*World_State) C.World_GetUserData(C.Chain_GetWorld(to_c(x)));
}

state_of :: (x: B2_Joint) -> *World_State {
    return cast(*World_State) C.World_GetUserData(C.Joint_GetWorld(to_c(x)));
}

check :: (world: B2_World, $name: string) #expand {
    assert(is_valid(world), "box2d.%: the world is zero or closed", name);
}

check :: (id: $T, $name: string) #expand {
    #if T == B2_Body kind :: "body";
    else #if T == B2_Shape kind :: "shape";
    else kind :: "joint";
    assert(is_valid(id), "box2d.%: the % is zero, closed, or in a closed world", name, kind);
}

check_unlocked :: (world: B2_World, $name: string) #expand {
    assert(is_valid(world), "box2d.%: the world is zero or closed", name);
    assert(!world_state(world, name).stepping, "box2d.%: not allowed during a step, from a callback", name);
}

check_unlocked :: (id: $T, $name: string) #expand {
    check(id, name);
    assert(!state_of(id).stepping, "box2d.%: not allowed during a step, from a callback", name);
}

check_type :: (shape: B2_Shape, type: B2_Shape_Type, $name: string) {
    check(shape, name);
    actual := shape_type(shape);
    assert(actual == type, "box2d.%: the shape is a %, not a %", name, actual, type);
}

check_extents :: (half_width: float, half_height: float, $name: string) {
    assert(half_width == half_width && half_height == half_height && half_width > 0 && half_height > 0 && half_width < FLOAT32_INFINITY && half_height < FLOAT32_INFINITY,
           "box2d.%: half extents % and % must be positive and finite", name, half_width, half_height);
}

unlocked_error :: (world: B2_World, $name: string) -> string {
    if !is_valid(world) return tprint("box2d.%: the world is zero or closed", name);
    if world_state(world, name).stepping return tprint("box2d.%: not allowed during a step, from a callback", name);
    return "";
}

unlocked_error :: (body: B2_Body, $name: string) -> string {
    if !is_valid(body) return tprint("box2d.%: the body is zero, closed, or in a closed world", name);
    if state_of(body).stepping return tprint("box2d.%: not allowed during a step, from a callback", name);
    return "";
}

make_shape :: (body: B2_Body, def: B2_Shape_Def, $name: string, call: Code) -> B2_Shape, error: string #expand {
    error := unlocked_error(body, name);
    if error return .{}, error;
    if def.internal_value != SECRET_COOKIE return .{}, tprint("box2d.%: internal_value was changed", name);
    state := state_of(body);
    // Making a shape can call the custom filter, in this context.
    state.caller = *context;
    begin_capture();
    id := #insert call;
    reason := end_capture();
    state.caller = null;
    if id.index1 == 0 return .{}, tprint("box2d.%: %", name, ifx reason then reason else "Box2D refused the definition");
    return from_c(id), "";
}

make_joint :: (world: B2_World, def: $D, call: Code) -> B2_Joint, error: string #expand {
    error := unlocked_error(world, "create_joint");
    if error return .{}, error;
    if !is_valid(def.body_a) return .{}, "box2d.create_joint: body_a is zero, closed, or in a closed world";
    if !is_valid(def.body_b) return .{}, "box2d.create_joint: body_b is zero, closed, or in a closed world";
    if def.body_a.world0 != world.index1 - 1 || def.body_b.world0 != world.index1 - 1 return .{}, "box2d.create_joint: the bodies must be in this world";
    if def.internal_value != SECRET_COOKIE return .{}, "box2d.create_joint: internal_value was changed";
    begin_capture();
    id := #insert call;
    reason := end_capture();
    if id.index1 == 0 return .{}, tprint("box2d.create_joint: %", ifx reason then reason else "Box2D refused the definition");
    return from_c(id), "";
}

// Whether a box's bounds are the right way round. A NaN isn't in order with anything: see [finite].
in_order :: (lower: Vector2, upper: Vector2) -> bool {
    return lower.x == lower.x && lower.y == lower.y && upper.x == upper.x && upper.y == upper.y && lower.x <= upper.x && lower.y <= upper.y;
}

finite :: (v: Vector2) -> bool {
    // Each compared with itself first: the official compiler takes a NaN for being in order with anything, inside `&&` and as a value (round 9).
    return v.x == v.x && v.y == v.y && v.x > -FLOAT32_INFINITY && v.x < FLOAT32_INFINITY && v.y > -FLOAT32_INFINITY && v.y < FLOAT32_INFINITY;
}

view :: ($T: Type, data: *$U, count: s32) -> [] T {
    #assert size_of(T) == size_of(U);
    result: [] T;
    result.data = cast(*T) data;
    result.count = count;
    return result;
}

// Conversions between this module's types and C's, which have the same layout (checked below).
to_c :: (x: B2_World) -> C.WorldId #expand {
    return (cast(*C.WorldId) *x).*;
}

to_c :: (x: B2_Body) -> C.BodyId #expand {
    return (cast(*C.BodyId) *x).*;
}

to_c :: (x: B2_Shape) -> C.ShapeId #expand {
    return (cast(*C.ShapeId) *x).*;
}

to_c :: (x: B2_Chain) -> C.ChainId #expand {
    return (cast(*C.ChainId) *x).*;
}

to_c :: (x: B2_Joint) -> C.JointId #expand {
    return (cast(*C.JointId) *x).*;
}

to_c :: (x: B2_Rot) -> C.Rot #expand {
    return (cast(*C.Rot) *x).*;
}

to_c :: (x: B2_AABB) -> C.AABB #expand {
    return (cast(*C.AABB) *x).*;
}

to_c :: (x: B2_Filter) -> C.Filter #expand {
    return (cast(*C.Filter) *x).*;
}

to_c :: (x: B2_Query_Filter) -> C.QueryFilter #expand {
    return (cast(*C.QueryFilter) *x).*;
}

to_c :: (x: B2_Mass_Data) -> C.MassData #expand {
    return (cast(*C.MassData) *x).*;
}

to_c :: (x: B2_Surface_Material) -> C.SurfaceMaterial #expand {
    return (cast(*C.SurfaceMaterial) *x).*;
}

from_c :: (x: C.WorldId) -> B2_World #expand {
    return (cast(*B2_World) *x).*;
}

from_c :: (x: C.BodyId) -> B2_Body #expand {
    return (cast(*B2_Body) *x).*;
}

from_c :: (x: C.ShapeId) -> B2_Shape #expand {
    return (cast(*B2_Shape) *x).*;
}

from_c :: (x: C.ChainId) -> B2_Chain #expand {
    return (cast(*B2_Chain) *x).*;
}

from_c :: (x: C.JointId) -> B2_Joint #expand {
    return (cast(*B2_Joint) *x).*;
}

from_c :: (x: C.Rot) -> B2_Rot #expand {
    return (cast(*B2_Rot) *x).*;
}

from_c :: (x: C.Transform) -> B2_Transform #expand {
    return (cast(*B2_Transform) *x).*;
}

from_c :: (x: C.AABB) -> B2_AABB #expand {
    return (cast(*B2_AABB) *x).*;
}

from_c :: (x: C.Filter) -> B2_Filter #expand {
    return (cast(*B2_Filter) *x).*;
}

from_c :: (x: C.MassData) -> B2_Mass_Data #expand {
    return (cast(*B2_Mass_Data) *x).*;
}

from_c :: (x: C.Polygon) -> B2_Polygon #expand {
    return (cast(*B2_Polygon) *x).*;
}

from_c :: (x: C.Circle) -> B2_Circle #expand {
    return (cast(*B2_Circle) *x).*;
}

from_c :: (x: C.Capsule) -> B2_Capsule #expand {
    return (cast(*B2_Capsule) *x).*;
}

from_c :: (x: C.Segment) -> B2_Segment #expand {
    return (cast(*B2_Segment) *x).*;
}

from_c :: (x: C.ShapeProxy) -> B2_Shape_Proxy #expand {
    return (cast(*B2_Shape_Proxy) *x).*;
}

from_c :: (x: C.CastOutput) -> B2_Cast_Output #expand {
    return (cast(*B2_Cast_Output) *x).*;
}

from_c :: (x: C.RayResult) -> B2_Ray_Result #expand {
    return (cast(*B2_Ray_Result) *x).*;
}

// Every pair with the same layout, field by field: same offsets and sizes.
#run {
    same_layout :: (a: Type, b: Type) -> bool {
        sa := cast(*Type_Info_Struct) a;
        sb := cast(*Type_Info_Struct) b;
        if sa.runtime_size != sb.runtime_size return false;
        fields :: (s: *Type_Info_Struct) -> [..] Type_Info_Struct_Member {
            result: [..] Type_Info_Struct_Member;
            for s.members if !(it.flags & (.CONSTANT | .OVERLAY)) array_add(*result, it);
            return result;
        }
        fa := fields(sa);
        fb := fields(sb);
        if fa.count != fb.count return false;
        for fa if it.offset_in_bytes != fb[it_index].offset_in_bytes || it.type.runtime_size != fb[it_index].type.runtime_size return false;
        return true;
    }
    pairs :: Type.[
        B2_World, C.WorldId, B2_Body, C.BodyId, B2_Shape, C.ShapeId, B2_Chain, C.ChainId, B2_Joint, C.JointId,
        B2_Contact, C.ContactId, B2_Rot, C.Rot, B2_Transform, C.Transform, B2_AABB, C.AABB, B2_Circle, C.Circle,
        B2_Capsule, C.Capsule, B2_Segment, C.Segment, B2_Polygon, C.Polygon, B2_Shape_Proxy, C.ShapeProxy,
        B2_Mass_Data, C.MassData, B2_Filter, C.Filter, B2_Query_Filter, C.QueryFilter,
        B2_Surface_Material, C.SurfaceMaterial, B2_Manifold_Point, C.ManifoldPoint, B2_Manifold, C.Manifold,
        B2_Cast_Output, C.CastOutput, B2_Ray_Result, C.RayResult, B2_Contact_Data, C.ContactData,
        B2_Shape_Def, C.ShapeDef, B2_Joint_Def, C.JointDef, B2_Distance_Joint_Def, C.DistanceJointDef,
        B2_Filter_Joint_Def, C.FilterJointDef, B2_Motor_Joint_Def, C.MotorJointDef,
        B2_Prismatic_Joint_Def, C.PrismaticJointDef, B2_Revolute_Joint_Def, C.RevoluteJointDef,
        B2_Weld_Joint_Def, C.WeldJointDef, B2_Wheel_Joint_Def, C.WheelJointDef,
        B2_Contact_Begin_Event, C.ContactBeginTouchEvent, B2_Contact_End_Event, C.ContactEndTouchEvent,
        B2_Contact_Hit_Event, C.ContactHitEvent, B2_Sensor_Begin_Event, C.SensorBeginTouchEvent,
        B2_Sensor_End_Event, C.SensorEndTouchEvent, B2_Body_Move_Event, C.BodyMoveEvent, B2_Joint_Event, C.JointEvent,
        B2_Mover_Joint_Def, C.MoverJointDef, B2_Pogo_Joint_Def, C.PogoJointDef, B2_Explosion_Def, C.ExplosionDef,
        B2_Plane, C.Plane, B2_Plane_Result, C.PlaneResult, B2_Collision_Plane, C.CollisionPlane,
    ];
    for i: 0..pairs.count / 2 - 1 {
        if !same_layout(pairs[i * 2], pairs[i * 2 + 1]) {
            print("box2d: % doesn't have the layout of %\n", pairs[i * 2], pairs[i * 2 + 1]);
            assert(false);
        }
    }
}

pre_solve_thunk :: (a: C.ShapeId, b: C.ShapeId, manifold: *C.Manifold, user_context: *void) #c_call {
    state := cast(*World_State) user_context;
    with_world_context(state, #code {
        if state.pre_solve_call state.pre_solve_call(state, from_c(a), from_c(b), cast(*B2_Manifold) manifold);
    });
}

custom_filter_thunk :: (a: C.ShapeId, b: C.ShapeId, user_context: *void) -> bool #c_call {
    state := cast(*World_State) user_context;
    result := true;
    with_world_context(state, #code {
        if state.filter_call result = state.filter_call(state, from_c(a), from_c(b));
    });
    return result;
}

// Runs `body` from inside a #c_call: in the context that called step when Box2D runs single-threaded, and otherwise in
// a fresh context with its own temporary storage, since the call may be on one of Box2D's threads.
with_world_context :: (state: *World_State, body: Code) #expand {
    if state.caller && state.worker_count <= 1 {
        push_context state.caller.* {
            mark := get_temporary_storage_mark();
            defer set_temporary_storage_mark(mark);
            #insert body;
        }
    } else {
        with_fresh_context(body);
    }
}

with_fresh_context :: (body: Code) #expand {
    new_context: #Context;
    push_context new_context {
        page: [4096] u8 = ---;
        storage: Temporary_Storage_Paged_Alloc;
        storage.data = page.data;
        storage.size = page.count;
        storage.original_data = page.data;
        storage.original_size = page.count;
        storage.overflow_allocator = context.allocator;
        context.temporary_storage = *storage.base;
        defer reset_temporary_storage();
        #insert body;
    }
}

// Box2D's log goes through here. While a call that makes something runs, its message is kept as that call's error;
// otherwise it goes to the logger given to use_box2d_context_logger, or to stdout as Box2D's own does.
log_hook_installed := false;
capturing := false;
captured: [256] u8;
captured_count := 0;
log_target: Logger;
log_target_data: *void;

install_log_hook :: () {
    if log_hook_installed return;
    C.SetLogCallback(xx log_hook);
    log_hook_installed = true;
}

log_hook :: (message: *u8) #c_call {
    if capturing {
        n := 0;
        while message[n] && n < captured.count {
            captured[n] = message[n];
            n += 1;
        }
        captured_count = n;
        return;
    }
    with_fresh_context(#code {
        text := to_string(message);
        while text && (text[text.count - 1] == #char "\n") text.count -= 1;
        if log_target {
            context.logger = log_target;
            context.logger_data = log_target_data;
            log("Box2D: %", text, flags = .WARNING);
        } else {
            print("Box2D: %\n", text);
        }
    });
}

begin_capture :: () {
    install_log_hook();
    captured_count = 0;
    capturing = true;
}

// The message Box2D logged since begin_capture, in temporary storage, or "".
end_capture :: () -> string {
    capturing = false;
    text := copy_temporary_string(to_string(captured.data, captured_count));
    while text && (text[text.count - 1] == #char "\n") text.count -= 1;
    return text;
}
