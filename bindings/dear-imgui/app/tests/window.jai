// A real window, on an X server: what it shows, against the software renderer, and that clicks, keys, the wheel and the clipboard arrive. On Linux only, where a test can press keys through the X server.
// Without one, the tests are skipped, but not with IMGUI_REQUIRE_SCREEN set, as in CI.
#import "Basic";
#import "Math";
#import "Extensions/Testing";
#import "Extensions/Environment";
#import "dear-imgui";
#import "dear-imgui/app";
#import "dear-imgui/software";
Simp :: #import "Simp";
C :: #import "dear-imgui/c";
Window_Creation :: #import "Window_Creation";
Fonts :: #import "font";
#if OS == .LINUX #import "X11";

#if OS == .LINUX {

NO_SCREEN :: "there's no X server. Run it with xvfb-run -a";

has_screen :: () -> bool {
    display := XOpenDisplay(null);
    if display { XCloseDisplay(display); return true; }
    assert(!environment_variable("IMGUI_REQUIRE_SCREEN"), "there's no X server");
    return false;
}

open_test_app :: () -> Imgui_App {
    app, error := open_app("Test", 400, 300);
    assert(!error, error);
    return app;
}

window_shows_what_the_software_renderer_draws :: (t: *Test) {
    if !has_screen() skip(t, NO_SCREEN);
    app := open_test_app();
    defer close(*app);
    add_font(*app.ui, Fonts.FONT_NOTO_SANS_DATA, 16);
    canvas := make_canvas(400, 300);
    defer free_canvas(*canvas);
    value: float = 0.4;
    for frame: 1..20 {
        assert(next_frame(*app));
        set_next_window_position(.{ 20, 20 });
        set_next_window_size(.{ 300, 200 });
        window("Shown", #code {
            text("Frame with Ä and Ω");
            slider("Slider", *value, 0, 1);
            button("Button");
            // Letters in many sizes, so that the texture is updated and replaced while it's in use.
            with_font(.{}, cast(float) (10 + frame * 2), #code { text("abc %", frame); });
            // Cut off by the window's edge, and by a rectangle inside of it.
            same_line(); button("A long button that doesn't fit", .{ 400, 30 });
            with_clip_rect(window_position() + .{ 20, 150 }, window_position() + .{ 101, 163 }, #code {
                draw_rect_filled(window_draw_list(), window_position(), window_position() + .{ 280, 190 }, .{ 0, 0.6, 0.3, 1 });
            });
        });
        draw_circle_filled(foreground_draw_list(), .{ 330, 230 }, 50, .{ 1, 0.5, 0, 0.5 });

        // The end of the frame by hand, to have it for both.
        drawn := end_frame(*app.ui);
        draw_frame_with_simp(drawn);
        Simp.swap_buffers(app.window);
        clear_canvas(*canvas, app.background);
        draw_frame(*canvas, drawn, owns_textures = false);
    }

    // A question to the X server on the window's own connection, so that everything sent before it has been done.
    Window_Creation.get_mouse_pointer_position(app.window, false);
    display := XOpenDisplay(null);
    defer XCloseDisplay(display);
    picture := XGetImage(display, app.window, 0, 0, 400, 300, 0xFFFF_FFFF, 2);
    assert(picture != null && picture.bits_per_pixel == 32);
    worst, off := 0, 0;
    for y: 0..299 for x: 0..399 {
        shown := (cast(*u32) (picture.data + y * picture.bytes_per_line))[x];      // 0x00RRGGBB
        drawn := canvas.pixels[y * 400 + x];
        for 0..2 {
            a := cast(int) ((shown >> cast(u32) (16 - it * 8)) & 0xFF);
            b := cast(int) ((drawn >> cast(u32) (it * 8)) & 0xFF);
            worst = max(worst, abs(a - b));
            if abs(a - b) > 2 off += 1;
        }
    }
    // A graphics card rounds differently by 1 or 2, and reads textures with fewer steps between two pixels.
    expect(off < 60, tprint("% values are off by more than 2, and % at most", off, worst));
} @test @serial

// Events as the X server sends them for a real mouse and keyboard.
Robot :: struct { display: *Display; window: Window; }

click_at :: (r: *Robot, x: float, y: float, down: bool, button: u32 = 1) {
    XWarpPointer(r.display, 0, r.window, 0, 0, 0, 0, cast(s32) x, cast(s32) y);
    e: XEvent;
    e.xbutton.type = cast(s32) ifx down then ButtonPress else ButtonRelease;
    e.xbutton.window = r.window;
    e.xbutton.root = XDefaultRootWindow(r.display);
    e.xbutton.x = cast(s32) x;
    e.xbutton.y = cast(s32) y;
    e.xbutton.button = button;
    e.xbutton.same_screen = 1;
    XSendEvent(r.display, r.window, 1, 0, *e);
    XSync(r.display, 0);
}

key :: (r: *Robot, symbol: KeySym, down: bool, state: u32 = 0) {
    e: XEvent;
    e.xkey.type = cast(s32) ifx down then KeyPress else KeyRelease;
    e.xkey.window = r.window;
    e.xkey.root = XDefaultRootWindow(r.display);
    e.xkey.state = state;
    e.xkey.keycode = cast(u32) XKeysymToKeycode(r.display, symbol);
    e.xkey.same_screen = 1;
    XSendEvent(r.display, r.window, 1, 0, *e);
    XSync(r.display, 0);
}

clicks_keys_and_the_wheel_arrive :: (t: *Test) {
    if !has_screen() skip(t, NO_SCREEN);
    app := open_test_app();
    defer close(*app);
    robot := Robot.{ XOpenDisplay(null), app.window };
    defer XCloseDisplay(robot.display);

    clicks := 0;
    name, pasted: string;
    defer free(name);
    defer free(pasted);
    button_low, button_high, field_low, field_high, other_low, other_high, scroll: Vector2;
    middle :: (a: Vector2, b: Vector2) -> float, float { return (a.x + b.x) / 2, (a.y + b.y) / 2; }
    frame := 0;
    show :: (frames: int) #expand {
        for 1..frames {
            assert(next_frame(*app));
            frame += 1;
            set_next_window_position(.{});
            set_next_window_size(.{ 300, 250 });
            window("Window", #code {
                if button("Button") clicks += 1;
                button_low, button_high = item_rect();
                input_text("Name", *name);
                field_low, field_high = item_rect();
                input_text("Pasted", *pasted);
                other_low, other_high = item_rect();
                child("Long", #code { empty_space(.{ 10, 3000 }); scroll = window_scroll(); }, .{ 0, 100 });
            });
        }
    }
    press :: (x: float, y: float, button: u32 = 1) #expand { click_at(*robot, x, y, true, button); show(3); click_at(*robot, x, y, false, button); show(3); }
    type :: (symbol: KeySym, state: u32 = 0) #expand { key(*robot, symbol, true, state); show(2); key(*robot, symbol, false, state); show(2); }
    show(3);

    x, y := middle(button_low, button_high);
    press(x, y);
    expect_equal(clicks, 1);

    XWarpPointer(robot.display, 0, robot.window, 0, 0, 0, 0, 100, 150);
    XSync(robot.display, 0);
    show(2);
    press(100, 150, button = 5);       // the wheel, down
    show(5);
    assert_that(scroll.y, greater_than(10));

    x, y = middle(field_low, field_high);
    press(x, y);
    for "abc" type(cast(KeySym) it);
    type(XK_BackSpace);
    type(cast(KeySym) #char "x", ShiftMask);
    expect_equal(name, "abX");

    // Ctrl+A and Ctrl+C in one field, and Ctrl+V in another: through the system's clipboard.
    key(*robot, XK_Control_L, true);
    type(cast(KeySym) #char "a", ControlMask);
    type(cast(KeySym) #char "c", ControlMask);
    x, y = middle(other_low, other_high);
    key(*robot, XK_Control_L, false, ControlMask);
    press(x, y);
    key(*robot, XK_Control_L, true);
    type(cast(KeySym) #char "v", ControlMask);
    key(*robot, XK_Control_L, false, ControlMask);
    show(2);
    expect_equal(pasted, "abX");
    expect_equal(name, "abX");

} @test @serial

// Each key as itself (Enter isn't Tab, F5 isn't F1), the Super key as a key and as a modifier, and the sideways wheel the right way round.
keys_and_the_sideways_wheel_arrive_as_themselves :: (t: *Test) {
    if !has_screen() skip(t, NO_SCREEN);
    app := open_test_app();
    defer close(*app);
    robot := Robot.{ XOpenDisplay(null), app.window };
    defer XCloseDisplay(robot.display);

    WATCHED :: Imgui_Key.[.ENTER, .TAB, .F1, .F2, .F5, .F12, .LEFT_SUPER];
    pressed: [..] Imgui_Key;
    defer array_free(pressed);
    super_held := false;    // in the last frame
    scroll: Vector2;
    show :: (frames: int) #expand {
        for 1..frames {
            assert(next_frame(*app));
            set_next_window_position(.{});
            set_next_window_size(.{ 300, 250 });
            window("Window", #code {
                child("Wide", #code { empty_space(.{ 3000, 10 }); scroll = window_scroll(); }, .{ 0, 100 }, window_flags = .HORIZONTAL_SCROLLBAR);
            });
            for WATCHED if is_key_pressed(it, repeat = false) array_add(*pressed, it);
            super_held = C.GetIO().KeySuper;
        }
    }
    type :: (symbol: KeySym, down_state: u32 = 0, up_state: u32 = 0) -> [] Imgui_Key #expand {
        pressed.count = 0;
        key(*robot, symbol, true, down_state); show(2); key(*robot, symbol, false, up_state); show(2);
        return pressed;
    }
    show(3);

    expect_equal(type(XK_Return), Imgui_Key.[.ENTER]);
    expect_equal(type(XK_F1), Imgui_Key.[.F1]);
    expect_equal(type(XK_F2), Imgui_Key.[.F2]);
    expect_equal(type(XK_F5), Imgui_Key.[.F5]);
    expect_equal(type(XK_F12), Imgui_Key.[.F12]);
    expect(!super_held);
    // Super as a key, and as a modifier while it's down. On X11, a key's flags are from before it: Mod4Mask is on when Super goes up.
    pressed.count = 0;
    key(*robot, XK_Super_L, true);
    show(2);
    expect(super_held, "Super is held");
    key(*robot, XK_Super_L, false, Mod4Mask);
    show(2);
    expect(!super_held, "Super isn't held anymore");
    expect_equal(pressed, Imgui_Key.[.LEFT_SUPER]);

    // Buttons 6 and 7 are the wheel to the left and to the right.
    wheel :: (button: u32) #expand { click_at(*robot, 100, 60, true, button); show(2); click_at(*robot, 100, 60, false, button); show(2); }
    XWarpPointer(robot.display, 0, robot.window, 0, 0, 0, 0, 100, 60);
    XSync(robot.display, 0);
    show(2);
    expect_equal(scroll.x, 0.0);
    for 1..3 wheel(7);
    show(3);
    assert_that(scroll.x, greater_than(10));
    right := scroll.x;
    wheel(6);
    show(3);
    assert_that(scroll.x, less_than(right));
} @test @serial

close_button_ends_the_loop :: (t: *Test) {
    if !has_screen() skip(t, NO_SCREEN);
    app := open_test_app();
    assert(next_frame(*app));
    display := XOpenDisplay(null);
    e: XEvent;
    e.xclient.type = ClientMessage;
    e.xclient.window = app.window;
    e.xclient.message_type = XInternAtom(display, "WM_PROTOCOLS", 0);
    e.xclient.format = 32;
    (cast(*u64) *e.xclient.data)[0] = XInternAtom(display, "WM_DELETE_WINDOW", 0);
    XSendEvent(display, app.window, 0, 0, *e);
    XSync(display, 0);
    frames := 0;
    while next_frame(*app) && frames < 100 frames += 1;
    assert_that(frames, less_than(100));
    expect(app.should_quit);

    _, error := open_app("Second", 100, 100);
    expect(error.count > 0);    // only one at a time
    close(*app);
    close(*app);

    // The window is gone, and another can be opened.
    XSync(display, 0);
    second:, error = open_app("Second", 100, 100);
    expect_equal(error, "");
    for 1..3 { expect(next_frame(*second)); window("Again", #code { text("again"); }); }
    close(*second);
    XCloseDisplay(display);
} @test @serial

}
