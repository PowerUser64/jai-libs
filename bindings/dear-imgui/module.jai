// Dear ImGui: windows, buttons, sliders, tables, text fields and menus for tools and debug views, written as plain procedure calls that run each frame.
//
// ```jai
// ui := create_imgui();
// defer close(*ui);
//
// gain: float = 0.5;
// muted := false;
// for frame: 1..3 {
//     begin_frame(*ui, 640, 480);          // the size of what you draw on
//     window("Mixer", #code {
//         text("Frame % of %", frame, 3);
//         slider("Gain", *gain, 0, 1);
//         checkbox("Mute", *muted);
//     });
//     drawn := end_frame(*ui);             // give this to a renderer
//     if frame == 3 assert(draw_commands(drawn).count > 0);
// }
// ```
//
// This module has no window and draws nothing by itself. `dear-imgui/app` opens a window on Linux, Windows and macOS. `dear-imgui/software` draws into
// pixels in memory. For anything else, see "Your own window and renderer" below: [begin_frame], the `add_*` procedures, [end_frame], [draw_commands] and
// [texture_requests].
//
// Memory: Dear ImGui allocates with `malloc`, not `context.allocator`, and [close] frees it. Each procedure that returns text or an array says where it's from.
// The text you pass is copied if it's needed after the call.
//
// Threads: each thread has a current interface of its own, the one it's in a frame of. Several threads may each work on their own [Imgui]. One [Imgui]
// belongs to one thread at a time.
//
// Widget calls belong between [begin_frame] and [end_frame]. Outside, they crash.
//
// The raw C API stays out of plain imports. To reach it, write `C :: #import "dear-imgui/c";`, which is the module this one uses, so `ui.raw` passes straight to it.
// Its functions work on the current interface: [make_current].

#import "Basic";
#import "Math";
#import "File";

#load "raw.jai";
#load "enums.jai";
#load "scopes.jai";
#load "widgets.jai";
#load "draw.jai";

// The version of Dear ImGui in the archive.
imgui_version :: () -> string {
    return C.IMGUI_VERSION;
} @UseResult

// ---- An interface -------------------------------------------------------------------------------------------------------------------------------------

// One user interface: its windows, what's typed and clicked, its fonts and its style. From [create_imgui], released with [close].
Imgui :: struct {
    raw: *C.Context;        // Dear ImGui's own context.
    state: *Imgui_State;    // This module's part. Not for use.
}

// Sets of colors that Dear ImGui comes with.
Imgui_Theme :: enum u8 {
    DARK;
    LIGHT;
    CLASSIC;
}

// What [create_imgui] can be told.
Imgui_Options :: struct {
    theme := Imgui_Theme.DARK;

    // The size of everything, text too. 2 for a screen with twice as many pixels as usual. See [set_scale].
    scale: float = 1;

    // The size of text, before `scale`. 0 is Dear ImGui's own, 13.
    font_size: float = 0;

    // Where the positions of windows are kept between runs. It's read in the first frame, and written now and then and by [close]. Nothing is read or written
    // without it. See also [settings_text].
    settings_file: string;

    // Windows can be dragged into each other and to the edges of a [dock_space].
    docking := false;

    // The Tab and arrow keys move between widgets.
    keyboard_navigation := true;

    // Called when the program uses Dear ImGui wrongly in a way that it can repair, such as a [begin_window] without [end_window]. The frame then goes on. Without one, the program stops
    // with a failed assertion that says what's wrong. What can't be repaired stops the program either way: see "Mistakes" in the README.
    mistake_handler: (message: string);
}

// Makes an interface. It's a program's mistake if this fails, so it has no error result.
create_imgui :: (options := Imgui_Options.{}) -> Imgui {
    check_archive();
    assert(options.scale > 0, "dear-imgui: a scale of % can't be used", options.scale);
    C.imgui_shim_set_failure_handler(on_failure);

    ui: Imgui;
    previous := C.GetCurrentContext();
    defer C.SetCurrentContext(previous);
    ui.raw = C.CreateContext(null);
    C.SetCurrentContext(ui.raw);

    state := New(Imgui_State);
    ui.state = state;
    state.allocator = context.allocator;
    remember_context(state);
    state.io = C.GetIO();
    state.mistake_handler = options.mistake_handler;
    state.scale = 1;

    io := state.io;
    io.UserData = state;
    io.BackendFlags |= cast(s32) (C.BackendFlags_.RendererHasVtxOffset | .RendererHasTextures);
    io.IniFilename = null;
    io.LogFilename = null;
    if options.settings_file {
        state.settings_file = to_c_string(options.settings_file);
        io.IniFilename = state.settings_file;
    }
    if options.docking io.ConfigFlags |= cast(s32) C.ConfigFlags_.DockingEnable;
    if options.keyboard_navigation io.ConfigFlags |= cast(s32) C.ConfigFlags_.NavEnableKeyboard;
    // Mistakes go to on_mistake, and not to Dear ImGui's own assertion, tooltip and log.
    io.ConfigErrorRecoveryEnableAssert = false;
    io.ConfigErrorRecoveryEnableDebugLog = false;
    io.ConfigErrorRecoveryEnableTooltip = false;
    C.imgui_shim_set_mistake_handler(ui.raw, on_mistake);

    if options.font_size > 0 C.GetStyle().FontSizeBase = options.font_size;
    set_theme(*ui, options.theme);
    set_scale(*ui, options.scale);
    return ui;
} @Opens

// Releases an interface. Writes the settings file if there is one. A frame that was begun is dropped. Close a renderer that keeps textures of it first.
close :: (ui: *Imgui) {
    if !ui.raw return;
    state := ui.state;
    previous := C.GetCurrentContext();
    C.SetCurrentContext(ui.raw);
    if state.in_frame {
        previous = state.previous;
        C.EndFrame();
    }
    if previous == ui.raw previous = null;
    forget_textures(ui);
    C.DestroyContext(ui.raw);
    C.SetCurrentContext(previous);

    push_allocator(state.allocator);
    free(state.settings_file);
    free(state.clipboard_text);
    free(state);
    ui.* = .{};
}

// Makes `ui` the one that this thread's widget calls and raw calls go to. [begin_frame] does it too, and [end_frame] goes back to the one before.
make_current :: (ui: *Imgui) {
    if ui.raw remember_context(ui.state);
    C.SetCurrentContext(ui.raw);
}

// Begins a frame. Between this and [end_frame], the widget calls say what the interface consists of now.
//
// - width, height: the size of the area to draw on, in the unit of the mouse's position.
// - seconds: the time since the last frame, which animations, double clicks and repeating keys go by.
// - pixel_scale: how many pixels there are to a unit, as 2 on a Retina Mac. Not for screens where a unit is a pixel: see [set_scale].
begin_frame :: (ui: *Imgui, width: int, height: int, seconds: float64 = 1.0 / 60, pixel_scale: float = 1) {
    assert(ui.raw != null, "dear-imgui: begin_frame with an interface that isn't open");
    state := ui.state;
    assert(!state.in_frame, "dear-imgui: begin_frame, but the last frame has no end_frame");
    remember_context(state);
    state.previous = C.GetCurrentContext();
    state.in_frame = true;
    C.SetCurrentContext(ui.raw);
    io := state.io;
    io.DisplaySize = .{ cast(float) max(width, 0), cast(float) max(height, 0) };
    io.DisplayFramebufferScale = .{ pixel_scale, pixel_scale };
    io.DeltaTime = max(cast(float) seconds, 0.00001);   // Dear ImGui wants time to pass
    C.NewFrame();
}

// Whether `ui` is between [begin_frame] and [end_frame].
in_frame :: (ui: Imgui) -> bool {
    return ui.raw != null && ui.state.in_frame;
} @UseResult

// Ends the frame and gives what's to be drawn. It's valid until the next [begin_frame] or [close].
end_frame :: (ui: *Imgui) -> Imgui_Frame {
    assert(in_frame(ui.*), "dear-imgui: end_frame without begin_frame");
    state := ui.state;
    C.SetCurrentContext(ui.raw);
    C.Render();
    data := C.GetDrawData();
    frame: Imgui_Frame;
    frame.raw = data;
    frame.position = data.DisplayPos;
    frame.size = data.DisplaySize;
    frame.pixel_scale = data.FramebufferScale;
    state.in_frame = false;
    C.SetCurrentContext(ifx state.previous == ui.raw then null else state.previous);
    return frame;
}

// ---- Style and fonts ----------------------------------------------------------------------------------------------------------------------------------

// Takes one of Dear ImGui's sets of colors.
set_theme :: (ui: *Imgui, theme: Imgui_Theme) {
    style := style_of(ui);
    if theme == {
        case .DARK;    C.StyleColorsDark(style);
        case .LIGHT;   C.StyleColorsLight(style);
        case .CLASSIC; C.StyleColorsClassic(style);
    }
}

// Sets the color of one part of the interface, red, green, blue and alpha from 0 to 1, for good. [with_style_color] does it for a few widgets.
set_style_color :: (ui: *Imgui, part: Imgui_Color, color: Vector4) {
    style_of(ui).Colors[part] = color;
}

// The color of one part of the interface.
get_style_color :: (ui: *Imgui, part: Imgui_Color) -> Vector4 {
    return style_of(ui).Colors[part];
} @UseResult

// Makes everything, text too, this many times its first size. Not within a frame. Sizes are rounded down to whole units each time, so going up and down again may not give exactly the first ones.
set_scale :: (ui: *Imgui, scale: float) {
    assert(scale > 0, "dear-imgui: a scale of % can't be used", scale);
    assert(!in_frame(ui.*), "dear-imgui: set_scale within a frame");
    if scale == ui.state.scale return;
    style := style_of(ui);
    C.Style_ScaleAllSizes(style, scale / ui.state.scale);
    style.FontScaleDpi = scale;
    ui.state.scale = scale;
}

// Turns one of Dear ImGui's features on or off.
enable_feature :: (ui: *Imgui, feature: Imgui_Config_Flags, on := true) {
    if on ui.state.io.ConfigFlags |= cast(s32) feature;
    else  ui.state.io.ConfigFlags &= ~(cast(s32) feature);
}

// A font of an interface, for [with_font]. It's gone when the interface is closed.
Imgui_Font :: struct {
    raw: *C.ImFont;
}

// Adds a font from a TrueType or OpenType file's bytes, such as libs/font's `FONT_NOTO_SANS_DATA`. The first one added becomes the font of everything. Before that, it's
// Dear ImGui's own, which has few letters beyond English. The bytes are copied.
//
// - size: the size that text has when [with_font] doesn't say. 0 leaves it.
// - merge: adds the letters that the font before lacks, instead of making a new font. The result is then that font.
//
// Letters are drawn when they're first used, so a font with thousands costs nothing more. `error` is empty if it worked.
add_font :: (ui: *Imgui, bytes: [] u8, size: float = 0, merge := false) -> Imgui_Font, error: string {
    if !ui.raw return .{}, "the interface isn't open";
    problem := font_problem(bytes);
    if problem return .{}, problem;
    if merge && ui.state.io.Fonts.Fonts.Size == 0 return .{}, "there's no font to merge with";
    previous := enter(ui);
    defer C.SetCurrentContext(previous);
    config: C.ImFontConfig;
    init_font_config(*config);
    config.MergeMode = merge;
    copy := C.MemAlloc(cast(u64) bytes.count);  // Dear ImGui frees it
    memcpy(copy, bytes.data, bytes.count);
    font := C.ImFontAtlas_AddFontFromMemoryTTF(ui.state.io.Fonts, copy, cast(s32) bytes.count, size, *config, null);
    if !font return .{}, "Dear ImGui can't read this font";
    return .{font}, "";
}

// The same, with the bytes as a string.
add_font :: (ui: *Imgui, bytes: string, size: float = 0, merge := false) -> Imgui_Font, error: string {
    view: [] u8;
    view.data = bytes.data;
    view.count = bytes.count;
    font, error := add_font(ui, view, size, merge);
    return font, error;
}

// Adds a font from a file. See [add_font].
add_font_file :: (ui: *Imgui, path: string, size: float = 0, merge := false) -> Imgui_Font, error: string {
    data, ok := read_entire_file(path, log_errors = false);
    if !ok return .{}, tprint("can't read %", path);
    defer free(data);
    font, error := add_font(ui, data, size, merge);
    return font, error;
}

// ---- Settings and clipboard ---------------------------------------------------------------------------------------------------------------------------

// Where the windows are, which are collapsed, how tables are sorted, as text for [load_settings]. From `context.allocator`.
settings_text :: (ui: *Imgui) -> string {
    previous := enter(ui);
    defer C.SetCurrentContext(previous);
    count: u64;
    data := C.SaveIniSettingsToMemory(*count);
    return copy_string(view_of(data, cast(int) count));
} @UseResult

// Takes what [settings_text] gave. Before the first frame, or later.
load_settings :: (ui: *Imgui, settings: string) {
    previous := enter(ui);
    defer C.SetCurrentContext(previous);
    C.LoadIniSettingsFromMemory(settings.data, cast(u64) settings.count);
}

// Tells where copied text goes to and comes from. Without this, each interface has a clipboard of its own, in memory. `dear-imgui/app` sets it to the system's.
//
// - user: passed to both.
// - get: the text to paste. The result is copied.
// - set: takes what was copied. The text is only valid in the call.
set_clipboard :: (ui: *Imgui, user: *$T, get: (user: *T) -> string, set: (user: *T, text: string)) {
    ui.state.clipboard_user = user;
    ui.state.clipboard_get = xx get;
    ui.state.clipboard_set = xx set;
    previous := enter(ui);
    defer C.SetCurrentContext(previous);
    platform := C.GetPlatformIO();
    platform.Platform_GetClipboardTextFn = get_clipboard_for_imgui;
    platform.Platform_SetClipboardTextFn = set_clipboard_for_imgui;
}

// What's on the clipboard, in temporary storage. Within a frame.
clipboard_text :: () -> string {
    data := C.GetClipboardText();
    if !data return "";
    return copy_temporary_string(to_string(data));
} @UseResult

// Puts text on the clipboard. Within a frame.
set_clipboard_text :: (value: string) {
    auto_release_temp();
    C.SetClipboardText(temp_c_string(value));
}

// ---- Your own window and renderer ---------------------------------------------------------------------------------------------------------------------
//
// Each frame: the add_* calls for what happened, begin_frame, the widgets, end_frame, texture_requests, and then drawing what draw_commands gives.

// The mouse is here now, in the unit of [begin_frame]'s size.
add_mouse_position :: (ui: *Imgui, x: float, y: float) {
    C.IO_AddMousePosEvent(ui.state.io, x, y);
}

// The mouse has left the window.
add_mouse_gone :: (ui: *Imgui) {
    C.IO_AddMousePosEvent(ui.state.io, -FLOAT32_MAX, -FLOAT32_MAX);
}

// A mouse button went down or up.
add_mouse_button :: (ui: *Imgui, button: Imgui_Mouse_Button, down: bool) {
    C.IO_AddMouseButtonEvent(ui.state.io, cast(s32) button, down);
}

// The wheel turned: 1 is a notch. `up` is positive away from the user, `left` to the left.
add_mouse_wheel :: (ui: *Imgui, up: float, left: float = 0) {
    C.IO_AddMouseWheelEvent(ui.state.io, left, up);
}

// A key went down or up. For Ctrl, Shift, Alt and the Windows or Cmd key, call [add_modifiers] as well.
add_key :: (ui: *Imgui, key: Imgui_Key, down: bool) {
    C.IO_AddKeyEvent(ui.state.io, cast(s32) key, down);
}

// Which of Ctrl, Shift, Alt and Super are held now. `.SUPER` is the Windows key, and on macOS the Cmd key, which Dear ImGui then takes for `.CTRL`.
add_modifiers :: (ui: *Imgui, held: Imgui_Modifiers) {
    for modifier: Imgui_Modifiers.[.CTRL, .SHIFT, .ALT, .SUPER] C.IO_AddKeyEvent(ui.state.io, cast(s32) modifier, (held & modifier) != 0);
}

// Text was typed, in UTF-8.
add_text :: (ui: *Imgui, typed: string) {
    auto_release_temp();
    C.IO_AddInputCharactersUTF8(ui.state.io, temp_c_string(typed));
}

// The same, for one character, by its Unicode number.
add_character :: (ui: *Imgui, character: u32) {
    C.IO_AddInputCharacter(ui.state.io, character);
}

// The window got or lost the keyboard.
add_focus :: (ui: *Imgui, focused: bool) {
    C.IO_AddFocusEvent(ui.state.io, focused);
}

// Whether the mouse is on the interface or held by it, so the program should leave it alone. As of the last [begin_frame], like the next two.
wants_mouse :: (ui: Imgui) -> bool { return ui.state.io.WantCaptureMouse; } @UseResult

// Whether the interface uses the keyboard.
wants_keyboard :: (ui: Imgui) -> bool { return ui.state.io.WantCaptureKeyboard; } @UseResult

// Whether a text field is being typed into.
wants_text :: (ui: Imgui) -> bool { return ui.state.io.WantTextInput; } @UseResult

// The shape that the mouse pointer should have. After the widgets and before [end_frame].
mouse_cursor :: () -> Imgui_Mouse_Cursor { return cast(Imgui_Mouse_Cursor) C.GetMouseCursor(); } @UseResult

// What a frame looks like, from [end_frame].
Imgui_Frame :: struct {
    position: Vector2;      // The upper left corner, in the unit of the mouse. (0, 0) for now.
    size: Vector2;          // As given to begin_frame.
    pixel_scale: Vector2;   // Pixels to a unit, in both directions.
    raw: *C.ImDrawData;
}

// A corner of a triangle.
Imgui_Vertex :: struct {
    position: Vector2;      // In the unit of the mouse, so subtract the frame's position and multiply by its pixel_scale.
    uv: Vector2;            // In the texture, from 0 to 1.
    color: u32;             // Red in the lowest 8 bits, then green, blue and alpha. Not multiplied by alpha.
}

// Triangles to draw with one texture, inside one rectangle.
Imgui_Draw :: struct {
    vertices: [] Imgui_Vertex;
    indices: [] u16;                // Three to a triangle, into `vertices`.
    texture: Imgui_Texture;         // The color of a pixel is the texture's, read with linear filtering, times that between the corners.
    x0, y0, x1, y1: int;            // Draw only pixels from (x0, y0) up to, and without, (x1, y1). Within the frame, and never empty.
}

// What to draw, in this order, each over what's there: result = new color * its alpha + old color * (1 - its alpha). The array is from temporary storage and points at Dear ImGui's own memory,
// which is valid until the next [begin_frame]. Commands that a program added through the raw `ImDrawList_AddCallback` are left out.
draw_commands :: (frame: Imgui_Frame) -> [] Imgui_Draw {
    draws: [..] Imgui_Draw;
    draws.allocator = temp;
    data := frame.raw;
    if !data || !data.Valid return draws;
    width  := cast(int) (frame.size.x * frame.pixel_scale.x);
    height := cast(int) (frame.size.y * frame.pixel_scale.y);
    for i: 0..data.CmdLists.Size - 1 {
        list := data.CmdLists.Data[i];
        for j: 0..list.CmdBuffer.Size - 1 {
            command := *list.CmdBuffer.Data[j];
            if command.ElemCount == 0 || cast(*void) command.UserCallback != null continue;
            draw: Imgui_Draw;
            clip := command.ClipRect;
            draw.x0 = max(cast(int) ((clip.x - frame.position.x) * frame.pixel_scale.x), 0);
            draw.y0 = max(cast(int) ((clip.y - frame.position.y) * frame.pixel_scale.y), 0);
            draw.x1 = min(cast(int) ((clip.z - frame.position.x) * frame.pixel_scale.x), width);
            draw.y1 = min(cast(int) ((clip.w - frame.position.y) * frame.pixel_scale.y), height);
            if draw.x1 <= draw.x0 || draw.y1 <= draw.y0 continue;
            draw.vertices.data = cast(*Imgui_Vertex) (list.VtxBuffer.Data + command.VtxOffset);
            draw.vertices.count = list.VtxBuffer.Size - cast(int) command.VtxOffset;
            draw.indices.data = list.IdxBuffer.Data + command.IdxOffset;
            draw.indices.count = cast(int) command.ElemCount;
            draw.texture = .{ command.TexRef._TexID, command.TexRef._TexData };
            array_add(*draws, draw);
        }
    }
    return draws;
}

// A picture for [image]: one that the program has made in the renderer, with the number that the renderer knows it by, or one of Dear ImGui's own, which hold the letters.
//
// ```jai,ignore
// image(.{ id = my_gl_texture }, .{ 64, 64 });
// ```
Imgui_Texture :: struct {
    id: u64;                        // The renderer's number. For one of Dear ImGui's own, use texture_id.
    managed: *C.ImTextureData;      // Set for Dear ImGui's own. Not for use.
}

// The number that the renderer knows a texture by, as given to [finish_texture] for Dear ImGui's own.
texture_id :: (texture: Imgui_Texture) -> u64 {
    if texture.managed return texture.managed.TexID;
    return texture.id;
} @UseResult

// What Dear ImGui wants done with one of its own textures before the frame is drawn. They change while the program runs: a letter is drawn into one when it's first
// used, and a texture that's full is replaced.
Imgui_Texture_Request :: struct {
    kind: enum u8 {
        CREATE;     // Make a texture of width * height with these pixels, and pass its number to finish_texture.
        UPDATE;     // The part from (x, y), w wide and h high, has changed. The rest is as it was.
        DESTROY;    // It isn't used anymore. Release it.
    }
    texture: Imgui_Texture;
    width, height: int;
    pixels: [] u32;     // All of the texture, row by row, red in the lowest 8 bits, then green, blue and alpha. Not for DESTROY.
    x, y, w, h: int;
}

// What has to be done with textures before this frame is drawn. Do each, and call [finish_texture] for it. Temporary storage.
texture_requests :: (frame: Imgui_Frame) -> [] Imgui_Texture_Request {
    requests: [..] Imgui_Texture_Request;
    requests.allocator = temp;
    data := frame.raw;
    if !data || !data.Textures return requests;
    for i: 0..data.Textures.Size - 1 {
        texture := data.Textures.Data[i];
        request: Imgui_Texture_Request;
        request.texture.managed = texture;
        if texture.Status == {
            case .WantCreate;
                request.kind = .CREATE;
                request.w = texture.Width;
                request.h = texture.Height;
            case .WantUpdates;
                request.kind = .UPDATE;
                request.x = texture.UpdateRect.x;
                request.y = texture.UpdateRect.y;
                request.w = texture.UpdateRect.w;
                request.h = texture.UpdateRect.h;
            case .WantDestroy;
                if texture.UnusedFrames == 0 continue;  // this frame may still draw with it
                request.kind = .DESTROY;
            case;
                continue;
        }
        if request.kind != .DESTROY {
            assert(texture.Format == .RGBA32, "dear-imgui: a texture of format %", texture.Format);
            request.width = texture.Width;
            request.height = texture.Height;
            request.pixels.data = cast(*u32) texture.Pixels;
            request.pixels.count = request.width * request.height;
        }
        array_add(*requests, request);
    }
    return requests;
}

// Says that a request was carried out. `id` is the number of the new texture, for `.CREATE`, and anything but 0.
finish_texture :: (request: Imgui_Texture_Request, id: u64 = 0) {
    texture := request.texture.managed;
    if request.kind == .CREATE {
        assert(id != 0, "dear-imgui: finish_texture for a new texture needs its number");
        C.ImTextureData_SetTexID(texture, id);
    }
    if request.kind == .DESTROY {
        C.ImTextureData_SetTexID(texture, 0);
        C.ImTextureData_SetStatus(texture, .Destroyed);
    } else {
        C.ImTextureData_SetStatus(texture, .OK);
    }
}

// Says that the renderer has released all of Dear ImGui's textures, as when it's closed. The next frame asks for them again. Not within a frame.
forget_textures :: (ui: *Imgui) {
    if !ui.raw return;
    previous := enter(ui);
    defer C.SetCurrentContext(previous);
    textures := C.GetPlatformIO().Textures;
    for i: 0..textures.Size - 1 {
        texture := textures.Data[i];
        if texture.RefCount != 1 continue;  // another interface has it too
        C.ImTextureData_SetTexID(texture, 0);
        C.ImTextureData_SetStatus(texture, .Destroyed);
    }
}

// ---- For tools ----------------------------------------------------------------------------------------------------------------------------------------

// Shows Dear ImGui's own demonstration, which has every widget. Within a frame. It keeps its state in variables of its own, so call it for one interface only.
show_demo_window :: (open: *bool = null) { C.ShowDemoWindow(open); }

// Shows what's inside the interface: windows, draw lists, textures, tables. Within a frame, and for one interface only.
show_metrics_window :: (open: *bool = null) { C.ShowMetricsWindow(open); }

#scope_module

Imgui_State :: struct {
    io: *C.IO;
    allocator: Allocator;
    ctx: #Context;                  // for what Dear ImGui calls: see remember_context
    previous: *C.Context;           // what was current before this frame
    in_frame: bool;
    scale: float;
    settings_file: *u8;
    mistake_handler: (message: string);
    clipboard_user: *void;
    clipboard_get: (user: *void) -> string;
    clipboard_set: (user: *void, text: string);
    clipboard_text: *u8;            // what clipboard_get gave last, for Dear ImGui to read
}

enter :: (ui: *Imgui) -> *C.Context {
    assert(ui.raw != null, "dear-imgui: the interface isn't open");
    previous := C.GetCurrentContext();
    C.SetCurrentContext(ui.raw);
    return previous;
}

// The mistake handler, the clipboard's procedures and a failed check run in a copy of the context of the last begin_frame, make_current or create_imgui. So they run with
// the context of the thread that uses the interface now, and its temporary storage, and not with the one of the thread that made it. A copy and not a pointer: the caller's
// context can be popped before the next callback.
remember_context :: (state: *Imgui_State) {
    state.ctx = context;
    state.ctx.stack_trace = null;   // it's a list of this moment's callers, on the stack
}

style_of :: (ui: *Imgui) -> *C.Style {
    previous := enter(ui);
    defer C.SetCurrentContext(previous);
    return C.GetStyle();
}

view_of :: (data: *u8, count: int) -> string {
    s: string;
    s.data = data;
    s.count = count;
    return s;
}

// A C string, or null for an empty one.
optional :: (s: string) -> *u8 {
    if !s return null;
    return temp_c_string(s);
}

// The archive must be of the version and configuration that c/module.jai was made from.
check_archive :: () {
    IO :: size_of(C.IO);
    ok := C.DebugCheckVersionAndDataLayout(temp_version(), IO, size_of(C.Style), size_of(Vector2), size_of(Vector4), size_of(C.ImDrawVert), size_of(u16));
    assert(ok, "dear-imgui: the archive is another version than c/module.jai");
    ours := s32.[
        size_of(C.IO), size_of(C.Style), size_of(C.PlatformIO), size_of(C.Viewport), size_of(C.InputTextCallbackData),
        size_of(C.TableSortSpecs), size_of(C.Payload), size_of(C.ListClipper), size_of(C.ImDrawData), size_of(C.ImDrawList),
        size_of(C.ImDrawCmd), size_of(C.ImDrawVert), size_of(C.ImDrawIdx), size_of(C.ImTextureData), size_of(C.ImTextureRef), size_of(C.ImFontAtlas),
        size_of(C.ImFontConfig), size_of(C.ImFont), size_of(C.ImFontGlyph), size_of(C.ImWchar),
    ];
    theirs: [ours.count] s32;
    count := C.imgui_shim_sizes(theirs.data, cast(s32) theirs.count);
    assert(count == ours.count, "dear-imgui: the archive is another version than c/module.jai");
    for ours assert(it == theirs[it_index], "dear-imgui: struct % has % bytes in the archive, and % here. They're of different versions or configurations", it_index, theirs[it_index], it);
}
#assert size_of(Imgui_Vertex) == size_of(C.ImDrawVert) "Imgui_Vertex must be ImDrawVert";

temp_version :: () -> *u8 {
    version := C.IMGUI_VERSION;
    return temp_c_string(version);
}

// The C++ constructor's values, as far as they aren't 0.
init_font_config :: (config: *C.ImFontConfig) {
    config.FontDataOwnedByAtlas = true;
    config.GlyphMaxAdvanceX = FLOAT32_MAX;
    config.RasterizerMultiply = 1;
    config.RasterizerDensity = 1;
    config.ExtraSizeScale = 1;
}

// Dear ImGui trusts a font's bytes, and reads out of bounds if they aren't one. This checks the table directory and the tables that it uses.
font_problem :: (bytes: [] u8) -> string {
    NOT_A_FONT :: "this isn't a TrueType or OpenType font";
    u16_at :: (b: [] u8, at: int) -> int { return ((cast(int) b[at]) << 8) | b[at + 1]; }
    u32_at :: (b: [] u8, at: int) -> int { return (u16_at(b, at) << 16) | u16_at(b, at + 2); }
    if bytes.count > 0x7fff_ffff return "the font is too large";
    if bytes.count < 12 return NOT_A_FONT;
    start := 0;
    tag := view_of(bytes.data, 4);
    if tag == "ttcf" {
        if bytes.count < 16 || u32_at(bytes, 8) < 1 return NOT_A_FONT;
        start = u32_at(bytes, 12);
        if start + 12 > bytes.count return NOT_A_FONT;
        tag = view_of(bytes.data + start, 4);
    }
    if tag != "OTTO" && tag != "true" && tag != "\x00\x01\x00\x00" && tag != "\x31\x00\x00\x00" return NOT_A_FONT;
    tables := u16_at(bytes, start + 4);
    if start + 12 + tables * 16 > bytes.count return "the font's table directory is cut off";
    NEEDED :: string.["cmap", "head", "hhea", "hmtx"];
    found := 0;
    outlines := false;
    for 0..tables - 1 {
        entry := start + 12 + it * 16;
        name := view_of(bytes.data + entry, 4);
        offset := u32_at(bytes, entry + 8);
        length := u32_at(bytes, entry + 12);
        if offset > bytes.count || length > bytes.count - offset return tprint("the font's table '%' is cut off", name);
        if array_find(NEEDED, name) found += 1;
        if name == "glyf" || name == "CFF " outlines = true;
    }
    if found < NEEDED.count return "the font lacks a table that every font has";
    if !outlines return "the font has no outlines that Dear ImGui can read";
    return "";
}

// ---- What Dear ImGui calls ------------------------------------------------------------------------------------------------------------------------------

state_of :: (ctx: *C.Context) -> *Imgui_State #no_context {
    // The calls come while `ctx` is current.
    return cast(*Imgui_State) C.GetIO().UserData;
}

on_mistake :: (ctx: *C.Context, window_name: *u8, message: *u8) #c_call {
    state := state_of(ctx);
    push_context state.ctx {
        where := ifx window_name then tprint(" (in window \"%\")", to_string(window_name)) else "";
        full := tprint("dear-imgui: %1%2", to_string(message), where);
        if state.mistake_handler state.mistake_handler(full);
        else assert(false, "%", full);
    }
}

// The C side ends the program after this, whatever the program's assertion_failed says.
on_failure :: (expression: *u8, file: *u8, line: s32) #c_call {
    fail :: (expression: *u8, file: *u8, line: s32) {
        assert(false, "dear-imgui: a check inside Dear ImGui failed, and the program can't go on: % (%:%)", to_string(expression), path_filename_of(to_string(file)), line);
    }
    current := C.GetCurrentContext();
    state: *Imgui_State;
    if current state = state_of(current);
    if state {
        push_context state.ctx { fail(expression, file, line); }
    } else {
        new_context: #Context;
        push_context new_context { fail(expression, file, line); }
    }
}

path_filename_of :: (path: string) -> string {
    start := 0;
    for cast([] u8) path if it == #char "/" || it == #char "\\" start = it_index + 1;
    return view_of(path.data + start, path.count - start);
}

get_clipboard_for_imgui :: (ctx: *C.Context) -> *u8 #c_call {
    state := state_of(ctx);
    push_context state.ctx {
        got := state.clipboard_get(state.clipboard_user);
        push_allocator(state.allocator);
        free(state.clipboard_text);
        state.clipboard_text = to_c_string(got);
    }
    return state.clipboard_text;
}

set_clipboard_for_imgui :: (ctx: *C.Context, value: *u8) #c_call {
    state := state_of(ctx);
    push_context state.ctx {
        state.clipboard_set(state.clipboard_user, to_string(value));
    }
}
