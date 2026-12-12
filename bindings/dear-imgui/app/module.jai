// A window with a Dear ImGui interface in it, on Linux (X11), Windows and macOS.
//
// ```jai,no_run
// #import "Basic";
// #import "dear-imgui";
// #import "dear-imgui/app";
//
// main :: () {
//     app, error := open_app("My tool", 800, 600);
//     if error { print("%\n", error); exit(1); }
//     defer close(*app);
//
//     clicks := 0;
//     while next_frame(*app) {
//         window("Hello", #code {
//             if button("Click") clicks += 1;
//             text("% clicks", clicks);
//         });
//     }
// }
// ```
//
// It's made of Jai's own modules Window_Creation, Input, Clipboard and Simp, which draws with OpenGL. A program can draw with Simp, too: what it draws between two calls of [next_frame] is below the interface.
//
// One app at a time, as Input has one list of events for the whole program, and on the main thread, as macOS wants.

#import "Basic";
#import "Math";
#import "dear-imgui";

// A window and the interface in it. From [open_app], released with [close].
Imgui_App :: struct {
    ui: Imgui;                                          // For add_font, set_theme and such.
    window: Window_Creation.Window_Type;
    background := Vector4.{ 0.10, 0.11, 0.13, 1 };      // What's behind the interface.
    should_quit: bool;                                  // Set when the window's close button is clicked. Set it to false to stay, or to true to end: next_frame then returns false.
    width, height: int;                                 // Of the window's content, in the unit of the mouse.

    last_time: float64;
}

// Opens a window with this size of its content.
//
// - options: as for [create_imgui]. Its `scale` is multiplied by the screen's own scale, so leave it at 1.
//
// `error` is empty if it worked. It fails without a screen, as on a server, or without OpenGL.
open_app :: (title: string, width: int, height: int, options := Imgui_Options.{}) -> Imgui_App, error: string {
    app: Imgui_App;
    if is_open return app, "an app is open already, and there can only be one";
    if width <= 0 || height <= 0 return app, tprint("a window can't be % * %", width, height);
    window: Window_Creation.Window_Type;
    {
        // These modules keep lists for the whole program, which mustn't be from an allocator of the caller's.
        push_allocator(context.default_allocator);
        // Dear ImGui smooths its own edges, so the window needs no multisampling, which Simp would otherwise turn on.
        window = Window_Creation.create_window(width, height, title, wanted_msaa = 0);
        if window == Window_Creation.WT.INVALID_WINDOW return app, "can't open a window. Is there a screen?";
        Simp.set_render_target(window, .LEFT_HANDED);
    }
    app.window = window;

    screen_options := options;
    screen_options.scale *= interface_scale();
    app.ui = create_imgui(screen_options);
    set_clipboard(*app.ui, *no_user, get_system_clipboard, set_system_clipboard);
    app.last_time = seconds_since_init();
    is_open = true;
    return app, "";
} @Opens

// Ends the last frame and shows it, takes what the user did, and begins a new one. False when the window was closed, and then there's no frame.
next_frame :: (app: *Imgui_App) -> bool {
    assert(app.ui.raw != null, "dear-imgui: next_frame with an app that isn't open");
    if in_frame(app.ui) show_frame(app);

    Input.update_window_events();
    take_events(app);
    if app.should_quit return false;

    now := seconds_since_init();
    // Where nothing waits for the screen, as without vertical sync or while the window is hidden, this stops the program from using all of a processor.
    if now - app.last_time < 0.002 {
        sleep_milliseconds(2);
        now = seconds_since_init();
    }
    seconds := now - app.last_time;
    app.last_time = now;

    Simp.set_render_target(app.window, .LEFT_HANDED);
    Simp.update_window(app.window);
    width, height := Simp.get_render_dimensions(app.window);
    app.width = width;
    app.height = height;
    Simp.clear_render_target(app.background.x, app.background.y, app.background.z, app.background.w);
    begin_frame(*app.ui, width, height, seconds, pixel_scale());
    return true;
}

// Closes the window. Twice is fine.
close :: (app: *Imgui_App) {
    if !app.ui.raw return;
    // The graphics card's copies of Dear ImGui's textures.
    for textures { Simp.texture_destroy(it); free(it); }
    array_reset(*textures);
    forget_textures(*app.ui);
    close(*app.ui);
    destroy_window(app.window);
    is_open = false;
    app.* = .{};
}

// A Simp texture as a picture for [image]. It must stay where it is until the frame is shown.
simp_texture :: (texture: *Simp.Texture) -> Imgui_Texture {
    return .{ id = cast(u64) texture };
} @UseResult

// Draws a frame with Simp, into what `Simp.set_render_target(..., .LEFT_HANDED)` chose. [next_frame] does it. For programs that have their own window and loop, and use Simp.
draw_frame_with_simp :: (frame: Imgui_Frame) {
    auto_release_temp();
    for request: texture_requests(frame) {
        if request.kind == .DESTROY {
            texture := cast(*Simp.Texture) texture_id(request.texture);
            if texture {
                Simp.texture_destroy(texture);
                array_unordered_remove_by_value(*textures, texture);
                free(texture);
            }
            finish_texture(request);
            continue;
        }
        bitmap: Simp.Bitmap;
        bitmap.width = cast(s32) request.width;
        bitmap.height = cast(s32) request.height;
        bitmap.stride = bitmap.width * 4;
        bitmap.format = .RGBA8;
        bitmap.data.data = cast(*u8) request.pixels.data;
        bitmap.data.count = request.pixels.count * 4;
        if request.kind == .CREATE {
            texture := New(Simp.Texture);
            ok := Simp.texture_load_from_bitmap(texture, *bitmap);
            assert(ok, "dear-imgui: the graphics card didn't take a texture of % * %", request.width, request.height);
            array_add(*textures, texture);
            finish_texture(request, cast(u64) texture);
        } else {
            Simp.backend_update_texture(cast(*Simp.Texture) texture_id(request.texture), *bitmap);
            finish_texture(request);
        }
    }

    for draw: draw_commands(frame) {
        // The rectangle is in pixels, and Simp wants the window's unit.
        Simp.set_scissor(cast(s32) (draw.x0 / frame.pixel_scale.x), cast(s32) (draw.y0 / frame.pixel_scale.y), cast(s32) (draw.x1 / frame.pixel_scale.x), cast(s32) (draw.y1 / frame.pixel_scale.y));
        texture := cast(*Simp.Texture) texture_id(draw.texture);
        assert(texture != null, "dear-imgui: an image has no texture. With Simp, it's from simp_texture");
        Simp.set_shader_for_images(texture);
        for index: draw.indices {
            vertex := *draw.vertices[index];
            color := vertex.color;
            Simp.immediate_vertex(.{ vertex.position.x - frame.position.x, vertex.position.y - frame.position.y, 0 },
                .{ (color & 0xFF) / 255.0, ((color >> 8) & 0xFF) / 255.0, ((color >> 16) & 0xFF) / 255.0, (color >> 24) / 255.0 }, vertex.uv);
        }
        Simp.immediate_flush();
    }
    Simp.clear_scissor();
}

// Passes what Input collected to an interface. [next_frame] does it. For programs that have their own window and loop, after `update_window_events`.
take_input :: (ui: *Imgui, window: Window_Creation.Window_Type) {
    for event: Input.events_this_frame {
        if event.window != window && event.type != .QUIT continue;
        held: Imgui_Modifiers;
        if event.ctrl_pressed     held |= .CTRL;
        if event.shift_pressed    held |= .SHIFT;
        if event.alt_pressed      held |= .ALT;
        if event.cmd_meta_pressed held |= .SUPER;
        if event.type == {
            case .KEYBOARD;
                down := event.key_pressed != 0;
                // The mouse's place belongs to the click, and not to where the mouse is at the end of the frame, but Input doesn't have it.
                if event.key_code == {
                    case .MOUSE_BUTTON_LEFT;   take_mouse(ui, window); add_modifiers(ui, held); add_mouse_button(ui, .LEFT, down);
                    case .MOUSE_BUTTON_RIGHT;  take_mouse(ui, window); add_modifiers(ui, held); add_mouse_button(ui, .RIGHT, down);
                    case .MOUSE_BUTTON_MIDDLE; take_mouse(ui, window); add_modifiers(ui, held); add_mouse_button(ui, .MIDDLE, down);
                    case;
                        // On X11, the flags are from before the event.
                        own := modifier_of(event.key_code);
                        if own { if down held |= own; else held &= ~own; }
                        add_modifiers(ui, held);
                        key := imgui_key(event.key_code);
                        if key != .NONE && !event.repeat add_key(ui, key, down);
                }
            case .TEXT_INPUT;
                if event.utf32 < 32 || event.utf32 == 127 continue;
                // Keys held with Ctrl, or Cmd on macOS, are commands. AltGr is Ctrl and Alt on Windows, and types.
                if (held & (.CTRL | .SUPER)) && !(held & .ALT) continue;
                add_character(ui, event.utf32);
            case .MOUSE_WHEEL;
                typical := ifx event.typical_wheel_delta then cast(float) event.typical_wheel_delta else 120;
                amount := event.wheel_delta / typical;
                add_modifiers(ui, held);
                if event.key_code == .UNKNOWN add_mouse_wheel(ui, 0, -amount);     // sideways
                else add_mouse_wheel(ui, amount);
            case .WINDOW;
                if event.window_event_type == .GAINED_FOCUS add_focus(ui, true);
                if event.window_event_type == .LOST_FOCUS   add_focus(ui, false);
        }
    }
    take_mouse(ui, window);
}

#scope_module

Window_Creation :: #import "Window_Creation";
Input :: #import "Input";
Simp :: #import "Simp";
Clipboard :: #import "Clipboard";
#if OS == .LINUX   X11 :: #import "X11";
#if OS == .WINDOWS Windows :: #import "Windows";
#if OS == .MACOS   AppKit :: #import "Objective_C/AppKit";

is_open := false;
textures: [..] *Simp.Texture;
no_user: u8;

show_frame :: (app: *Imgui_App) {
    frame := end_frame(*app.ui);
    Simp.set_render_target(app.window, .LEFT_HANDED);
    draw_frame_with_simp(frame);
    Simp.swap_buffers(app.window);
}

take_events :: (app: *Imgui_App) {
    for Input.events_this_frame if it.type == .QUIT app.should_quit = true;
    take_input(*app.ui, app.window);
}

take_mouse :: (ui: *Imgui, window: Window_Creation.Window_Type) {
    x, y, ok := Window_Creation.get_mouse_pointer_position(window, false);
    if ok add_mouse_position(ui, cast(float) x, cast(float) y);
}

// What a screen's scale means differs: on macOS, the window's unit is two pixels or so, and on the others it's a pixel, and things must be made larger.
#if #exists(BUILD_OS) {
    screen_scale :: () -> float { return max(Simp.immediate_state.current_window_info.pixel_scale, cast(float) 0.25); }
} else {
    screen_scale :: () -> float { return 1; }   // not known how to ask for it there
}
#if OS == .MACOS {
    pixel_scale :: () -> float { return screen_scale(); }
    interface_scale :: () -> float { return 1; }
} else {
    pixel_scale :: () -> float { return 1; }
    interface_scale :: () -> float { return screen_scale(); }
}

destroy_window :: (window: Window_Creation.Window_Type) {
    #if OS == .LINUX {
        // Window_Creation's own connection can't be reached, and X lets another one close the window too. Input hears of it.
        display := X11.XOpenDisplay(null);
        if !display return;
        X11.XDestroyWindow(display, window);
        X11.XCloseDisplay(display);
    } else #if OS == .WINDOWS {
        Windows.DestroyWindow(window);
    } else #if OS == .MACOS {
        AppKit.NSWindow.close(window);
    }
}

get_system_clipboard :: (user: *u8) -> string {
    push_allocator(temp);
    return Clipboard.os_clipboard_get_text();
}
set_system_clipboard :: (user: *u8, value: string) { Clipboard.os_clipboard_set_text(value); }

modifier_of :: (code: Input.Key_Code) -> Imgui_Modifiers {
    if code == .CTRL  return .CTRL;
    if code == .SHIFT return .SHIFT;
    if code == .ALT   return .ALT;
    if code == .CMD   return .SUPER;
    return 0;
}

imgui_key :: (code: Input.Key_Code) -> Imgui_Key {
    value := cast(s32) code;
    if value >= #char "A" && value <= #char "Z" return cast(Imgui_Key) (cast(s32) Imgui_Key.A + value - #char "A");
    if value >= #char "0" && value <= #char "9" return cast(Imgui_Key) (cast(s32) Imgui_Key.DIGIT_0 + value - #char "0");
    if code >= .F1 && code <= .F24 return cast(Imgui_Key) (cast(s32) Imgui_Key.F1 + value - cast(s32) Input.Key_Code.F1);
    if value == {
        case #char "'";  return .APOSTROPHE;
        case #char ",";  return .COMMA;
        case #char "-";  return .MINUS;
        case #char ".";  return .PERIOD;
        case #char "/";  return .SLASH;
        case #char ";";  return .SEMICOLON;
        case #char "=";  return .EQUAL;
        case #char "[";  return .LEFT_BRACKET;
        case #char "\\"; return .BACKSLASH;
        case #char "]";  return .RIGHT_BRACKET;
        case #char "`";  return .GRAVE_ACCENT;
    }
    if code == {
        case .BACKSPACE;    return .BACKSPACE;
        case .TAB;          return .TAB;
        case .LINEFEED;     return .ENTER;
        case .ENTER;        return .ENTER;
        case .ESCAPE;       return .ESCAPE;
        case .SPACEBAR;     return .SPACE;
        case .DELETE;       return .DELETE;
        case .ARROW_UP;     return .UP_ARROW;
        case .ARROW_DOWN;   return .DOWN_ARROW;
        case .ARROW_LEFT;   return .LEFT_ARROW;
        case .ARROW_RIGHT;  return .RIGHT_ARROW;
        case .PAGE_UP;      return .PAGE_UP;
        case .PAGE_DOWN;    return .PAGE_DOWN;
        case .HOME;         return .HOME;
        case .END;          return .END;
        case .INSERT;       return .INSERT;
        case .PAUSE;        return .PAUSE;
        case .SCROLL_LOCK;  return .SCROLL_LOCK;
        case .PRINT_SCREEN; return .PRINT_SCREEN;
        case .ALT;          return .LEFT_ALT;
        case .CTRL;         return .LEFT_CTRL;
        case .SHIFT;        return .LEFT_SHIFT;
        case .CMD;          return .LEFT_SUPER;
    }
    return .NONE;
}
