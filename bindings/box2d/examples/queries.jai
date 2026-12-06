// Ray casts and overlap queries over a small scene, with typed user data in the callbacks. Run from bindings/box2d/:
//   jaic examples/queries.jai -import_dir .. -exe examples/queries.bin && examples/queries.bin
#import "Basic";
#import "Math";
#import "box2d";

Thing :: struct {
    name: string;
}

main :: () {
    world := create_world(.{ gravity = .{ 0, 0 } });
    defer close(*world);

    things := Thing.[.{ "crate" }, .{ "barrel" }, .{ "rock" }];
    crate := create_body(world, .{ position = .{ 4, 0 }, user_data = *things[0] });
    create_shape(crate, make_box(1, 1));
    barrel := create_body(world, .{ position = .{ 8, 0.5 }, user_data = *things[1] });
    create_shape(barrel, B2_Circle.{ radius = 0.75 });
    rock := create_body(world, .{ position = .{ 0, 6 }, user_data = *things[2] });
    triangle, error := make_polygon(.[Vector2.{ -1, 0 }, .{ 1, 0 }, .{ 0, 1.5 }]);
    assert(error == "", error);
    create_shape(rock, triangle);

    // The nearest thing along +x from the origin: the crate's face at x = 3.
    hit := cast_ray_closest(world, .{ 0, 0 }, .{ 20, 0 });
    if hit.hit print("closest along +x: % at % (normal %)\n", user_data(body_of(hit.shape), Thing).name, hit.point, hit.normal);

    // Everything along the ray, in whatever order Box2D finds them.
    Seen :: struct {
        names: [..] string;
    }
    seen: Seen;
    cast_ray(world, .{ 0, 0.25 }, .{ 20, 0 }, *seen, (s: *Seen, h: B2_Ray_Hit) -> float {
        array_add(*s.names, user_data(body_of(h.shape), Thing).name);
        return 1; // keep going
    });
    print("everything along y = 0.25: %\n", seen.names);
    array_free(seen.names);

    // What's within 2.5 m of (2, 3)?
    near, _ := make_proxy(.[Vector2.{ 2, 3 }], radius = 2.5);
    found := overlap_shape(world, near);
    defer array_free(found);
    for found print("within 2.5 m of (2, 3): %\n", user_data(body_of(it), Thing).name);
}
