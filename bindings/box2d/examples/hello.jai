// Box2D's "hello world": a box falls onto the ground and comes to rest. Run from bindings/box2d/:
//   jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && examples/hello.bin
#import "Basic";
#import "Math";
#import "box2d";

main :: () {
    major, minor, revision := box2d_version();
    print("Box2D %.%.%\n", major, minor, revision);

    world, error := create_world(.{ gravity = .{ 0, -10 } });
    defer close(*world);
    if error {
        print("%\n", error);
        exit(1);
    }

    // A static ground box, 100 m wide, whose top is at y = 0.
    ground := create_body(world, .{ position = .{ 0, -10 } });
    create_shape(ground, make_box(50, 10));

    // A 2 m dynamic box, 4 m up, tilted a little.
    box := create_body(world, .{ type = .DYNAMIC, position = .{ 0, 4 }, rotation = make_rot(0.25) });
    create_shape(box, make_box(1, 1), .{ density = 1, material = .{ friction = 0.3 }, enable_contact_events = true });

    for i: 0..89 {
        step(world, 1.0 / 60, 4);
        for contact_events(world).begin print("contact began at step %\n", i);
        if i % 10 == 0 {
            p := position(box);
            print("step %: (%, %) at % radians\n", i, formatFloat(p.x, trailing_width = 3, zero_removal = .NO), formatFloat(p.y, trailing_width = 3, zero_removal = .NO), formatFloat(angle(box), trailing_width = 3, zero_removal = .NO));
        }
    }

    p := position(box);
    print("at rest: (%, %), awake: %\n", formatFloat(p.x, trailing_width = 3, zero_removal = .NO), formatFloat(p.y, trailing_width = 3, zero_removal = .NO), is_awake(box));
    if abs(p.y - 1) > 0.01 {
        print("expected the box to rest with its center at y = 1\n");
        exit(1);
    }
}
