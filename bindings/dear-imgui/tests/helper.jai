// Shared by the tests here: frames with a script of what the user does.
#import "Basic";
#import "Math";
#import "dear-imgui";
C :: #import "dear-imgui/c";

// Runs frames of `body`, which sees their number as `frame`, with a window at (0, 0) of 400 * 400 around it. Textures are acknowledged as a renderer would.
run_frames :: (ui: *Imgui, count: int, body: Code) #expand {
    for `frame: 0..count - 1 {
        begin_frame(ui, 400, 400);
        set_next_window_position(.{});
        set_next_window_size(.{ 400, 400 });
        window("Test", #code { #insert body; });
        finish_test_frame(ui);
    }
}

finish_test_frame :: (ui: *Imgui) -> Imgui_Frame {
    drawn := end_frame(ui);
    for texture_requests(drawn) finish_texture(it, 1);
    return drawn;
}

Rect :: struct { low, high: Vector2; }

last_rect :: () -> Rect {
    r: Rect;
    r.low, r.high = item_rect();
    return r;
}

middle_of :: (r: Rect) -> Vector2 { return .{ (r.low.x + r.high.x) / 2, (r.low.y + r.high.y) / 2 }; }

move_to :: (ui: *Imgui, r: Rect) {
    at := middle_of(r);
    add_mouse_position(ui, at.x, at.y);
}

press_key :: (ui: *Imgui, key: Imgui_Key) {
    add_key(ui, key, true);
    add_key(ui, key, false);
}
