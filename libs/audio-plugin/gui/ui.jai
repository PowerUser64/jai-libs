// Immediate-mode widgets: each call draws a widget and handles the input aimed at it, in one pass. The editor runs a
// pass for every input event and whenever a parameter's value changes, so nothing is missed between frames.
//
// Coordinates are logical pixels; the canvas is `scale` times larger, for HiDPI screens.

// What a widget changes a parameter through: the format adapter's begin, perform and end of an edit, which tell the
// host about the gesture, and the value as it is now. Values are plain, in the parameter's own range.
Editor_Host :: struct {
    data: *void;
    begin_edit: (data: *void, index: int);
    perform_edit: (data: *void, index: int, value: float64);
    end_edit: (data: *void, index: int);
    value: (data: *void, index: int) -> float64;
}

Ui_Event_Kind :: enum u8 {
    MOVE;
    PRESS;
    RELEASE;
    WHEEL;
    MENU;       // the right button went down
    KEY_DOWN;   // `key`, with `text` if it types something
    KEY_UP;
    TEXT;       // `text` typed with no key of its own: an input method's result, a Windows WM_CHAR, or a paste
    LEAVE;      // the pointer left the editor
    FOCUS_OUT;  // the editor's window lost the keyboard
}

// One input event, in logical pixels. `time_ms` is the platform's clock, for telling a double click.
Ui_Event :: struct {
    kind: Ui_Event_Kind;
    x: float64;
    y: float64;
    wheel: float64;     // WHEEL: notches, positive away from the user
    time_ms: s64;
    modifiers: Key_Modifiers;   // held at the time, for keys and presses
    key: Key;
    text: string;       // UTF-8, valid during the pass
}

Theme :: struct {
    background := #run rgb(0x24, 0x27, 0x2E);
    header := #run rgb(0x18, 0x1A, 0x1F);
    track := #run rgb(0x3A, 0x3F, 0x4A);
    accent := #run rgb(0x4F, 0xB3, 0xE8);
    text := #run rgb(0xE6, 0xE8, 0xEC);
    dim_text := #run rgb(0x9A, 0xA0, 0xAA);
    knob := #run rgb(0x2F, 0x33, 0x3C);
    modulation := #run rgb(0xF2, 0xA5, 0x4A);   // how far a host's modulation moves a parameter from its value
    field := #run rgb(0x16, 0x18, 0x1D);        // a text field's inside
    selection := #run rgb(0x2E, 0x5E, 0x86);    // selected text's background
    tooltip := #run rgb(0xF0, 0xF1, 0xF4);      // a tooltip's box, with `tooltip_text` on it
    tooltip_text := #run rgb(0x18, 0x1A, 0x1F);
}

DRAG_PIXELS :: 200.0;           // logical pixels of vertical drag for a knob's whole range
DOUBLE_CLICK_MS :: 400;
WHEEL_STEP :: 0.02;             // of the range, a notch, for continuous parameters

Ui :: struct {
    canvas: *Canvas;
    scale: float64 = 1;
    width: int;                 // the editor's size in logical pixels, which a host may change within EDITOR_LIMITS
    height: int;
    theme: Theme;
    params: [] Param_Info;
    host: Editor_Host;
    text_style: Ui_Text_Style;  // TRUETYPE, or BITMAP for the 8x8 font
    glyphs: Font_Glyph_Cache;   // the TrueType glyphs drawn so far, made on first use

    // This pass's input.
    mouse_x: float64 = -1;
    mouse_y: float64 = -1;
    mouse_down: bool;
    pressed: bool;
    released: bool;
    double_clicked: bool;
    wheel: float64;
    redraw_again: bool;         // set by [request_redraw]: draw another pass on the next timer tick

    // What's being dragged, across passes.
    active := -1;               // the parameter index, or -1
    drag_start_y: float64;
    drag_start: float64;        // normalized value when the drag began
    last_press_ms: s64;
    press_can_pair: bool;       // last_press_ms is a press a next one could make a double click with
    last_press_x: float64;
    last_press_y: float64;

    // The factory presets: see presets.jai in this folder.
    presets: [] Preset_Info;
    instance: *Plugin_Instance;
    chosen_preset := -1;        // the preset last applied, which [current_preset] prefers among equal ones
    preset_chosen: (data: *void, index: int);   // optional: this editor applied this preset, which a format may tell its host (host.data)
    preset_list: Preset_List;
    scale_menu: Scale_Menu;     // see user_scale.jai
    on_control: bool;           // the pointer is on a widget, or on something that [mouse_in] was asked about, in this pass

    // The keyboard: see keys.jai.
    modifiers: Key_Modifiers;   // this pass's, for keys and presses
    key: Key;                   // a key that went down in this pass, or NONE
    typed: string;              // text typed in this pass
    key_used: bool;             // a widget used this pass's key or text: the host doesn't get it
    keyboard: Keyboard_State;
    edit: Text_Edit;            // the text field being typed into: see text_field.jai
    value_entry: Value_Entry;   // a parameter's value being typed
    tips: Tooltip_State;        // see tooltip.jai
    tooltips := true;           // false: no tooltips in this editor
    now_ms: s64;                // a monotonic clock, for tooltips
    editor: *Editor;            // for the clipboard
}

// Sets up a pass for `event`, or for no input with `event = null`.
begin_pass :: (ui: *Ui, event: *Ui_Event) {
    ui.pressed = false;
    ui.released = false;
    ui.double_clicked = false;
    ui.wheel = 0;
    ui.redraw_again = false;
    ui.preset_list.drawn = false;
    ui.on_control = false;
    ui.scale_menu.asked = false;
    if ui.canvas unclip(ui.canvas);
    begin_keyboard_pass(ui, event);
    begin_tooltip_pass(ui, event);
    if !event return;
    if event.kind == .KEY_DOWN || event.kind == .KEY_UP || event.kind == .TEXT || event.kind == .FOCUS_OUT return;
    ui.mouse_x = event.x;
    ui.mouse_y = event.y;
    if event.kind == {
        case .LEAVE;
            ui.mouse_x, ui.mouse_y = -1, -1;
        case .PRESS;
            ui.pressed = true;
            ui.mouse_down = true;
            near := abs(event.x - ui.last_press_x) <= 4 && abs(event.y - ui.last_press_y) <= 4;
            // Platform clocks can be negative or wrap (Windows' is a signed 32 bits of milliseconds since boot, negative
            // after 24.8 days), so no time is special, and one that went backwards is no double click.
            since := event.time_ms - ui.last_press_ms;
            ui.double_clicked = ui.press_can_pair && near && since >= 0 && since <= DOUBLE_CLICK_MS;
            ui.press_can_pair = !ui.double_clicked;
            ui.last_press_ms = event.time_ms;
            ui.last_press_x = event.x;
            ui.last_press_y = event.y;
        case .RELEASE;
            ui.released = true;
            ui.mouse_down = false;
        case .WHEEL;
            ui.wheel = event.wheel;
        case .MENU;
            ui.scale_menu.asked = true;
    }
    withhold_input_for_scale_menu(ui);
    withhold_input_for_preset_list(ui);
}

// Ends a pass: a release outside every widget still ends a drag. An open preset list goes on top of the rest.
end_pass :: (ui: *Ui) {
    if ui.released end_drag(ui);
    end_text_pass(ui);
    end_keyboard_pass(ui);
    preset_list_pass(ui);
    tooltip_pass(ui);
}

// Ends the drag going on, if any, as a release would. The widget lets go until the next press.
end_drag :: (ui: *Ui) {
    if ui.active < 0 return;
    ui.host.end_edit(ui.host.data, ui.active);
    ui.active = -1;
}

// Asks for another pass soon, about 30 times a second, from an `editor` procedure showing something that moves by
// itself: a scope, a spectrum, a meter fed by a ring buffer. Call it on each pass for as long as it moves. A `readonly`
// parameter needs none of this: a change to its value already redraws.
request_redraw :: (ui: *Ui) {
    ui.redraw_again = true;
}

// Whether the pointer is in this rectangle, for a control of the plugin's own. A right click there doesn't open the editor's own menu, which
// is for the background.
mouse_in :: (ui: *Ui, x: float64, y: float64, w: float64, h: float64) -> bool {
    inside := ui.mouse_x >= x && ui.mouse_x < x + w && ui.mouse_y >= y && ui.mouse_y < y + h;
    if inside ui.on_control = true;
    return inside;
}

// Sets a parameter from a control of the plugin's own, as one whole gesture: for a button or a preset. For a drag,
// call ui.host's begin_edit once, perform_edit on each move, and end_edit on release.
set_param :: (ui: *Ui, index: int, value: float64) {
    if index < 0 || index >= ui.params.count || ui.params[index].flags & .READ_ONLY return;
    h := ui.host;
    h.begin_edit(h.data, index);
    h.perform_edit(h.data, index, value);
    h.end_edit(h.data, index);
}

set_param :: (ui: *Ui, field: string, value: float64) {
    set_param(ui, param_index(ui, field), value);
}

// What a parameter is with the host's modulation for all voices, for a control of the plugin's own: `ui.host.value` is the value without it.
// The same as that while nothing modulates it. The editor is drawn again when it changes.
modulated_value :: (ui: *Ui, index: int) -> float64 {
    if index < 0 || index >= ui.params.count return 0;
    value := ui.host.value(ui.host.data, index);
    offset := ifx ui.instance then param_offset(ui.instance, index) else 0.0;
    if offset == 0 return value;
    return clamp(value + offset, ui.params[index].min, ui.params[index].max);
}

modulated_value :: (ui: *Ui, field: string) -> float64 {
    return modulated_value(ui, param_index(ui, field));
}

// The index of the parameter whose struct field is `field`, or -1.
param_index :: (ui: *Ui, field: string) -> int {
    for ui.params if it.field == field return it_index;
    return -1;
}

// Through the parameter's scale (params.jai), so a log knob's travel is logarithmic.
normalized :: (p: Param_Info, plain: float64) -> float64 {
    return param_to_normalized(p, plain);
}

plain :: (p: Param_Info, normalized: float64) -> float64 {
    return clamp_param(p, param_from_normalized(p, normalized));
}

// --- Drawing helpers in logical pixels

fill_rect_l :: (ui: *Ui, x: float64, y: float64, w: float64, h: float64, color: Color) {
    s := ui.scale;
    fill_rect(ui.canvas, cast(int) floor(x * s + 0.5), cast(int) floor(y * s + 0.5), cast(int) floor(w * s + 0.5), cast(int) floor(h * s + 0.5), color);
}

// The text scale: whole font pixels, so the 8x8 font stays sharp.
text_scale :: (ui: *Ui) -> int {
    return max(1, cast(int) floor(ui.scale + 0.5));
}

// Text centred on x, its top at y.
label_centered :: (ui: *Ui, x: float64, y: float64, text: string, color: Color) {
    draw_label_text_centered(ui, x, y, text, color);
}

label :: (ui: *Ui, x: float64, y: float64, text: string, color: Color) {
    draw_label_text(ui, x, y, text, color);
}

// Limits drawing to a rectangle, in logical pixels, until [clear_clip] or the end of the pass: for a control that
// scrolls, or art that mustn't spill over its neighbours.
set_clip :: (ui: *Ui, x: float64, y: float64, w: float64, h: float64) {
    s := ui.scale;
    x0, y0 := cast(int) floor(x * s + 0.5), cast(int) floor(y * s + 0.5);
    clip(ui.canvas, x0, y0, cast(int) floor((x + w) * s + 0.5) - x0, cast(int) floor((y + h) * s + 0.5) - y0);
}

clear_clip :: (ui: *Ui) {
    unclip(ui.canvas);
}

// --- Widgets

KNOB_SIZE :: 56.0;      // logical pixels across

// A knob for parameter `index`, its top left at (x, y), with its name above and its value below. Drag up or down,
// turn the wheel, or double-click for the default. While a host modulates the parameter, an outer arc goes from the value to where it is.
// Returns whether it changed the value.
knob :: (ui: *Ui, index: int, x: float64, y: float64) -> bool {
    if index < 0 || index >= ui.params.count return false;
    p := ui.params[index];
    cx := x + KNOB_SIZE / 2;
    cy := y + 14 + KNOB_SIZE / 2;
    mouse_in(ui, x, y, KNOB_SIZE, KNOB_SIZE + 28);      // its name and value belong to it
    inside := mouse_in(ui, x, y + 14, KNOB_SIZE, KNOB_SIZE);
    on_value := mouse_in(ui, x - 14, y + 14 + KNOB_SIZE, KNOB_SIZE + 28, 14);
    changed := param_control(ui, index, inside, x, y + 14, KNOB_SIZE, KNOB_SIZE, vertical = true, on_value = on_value);

    value := ui.host.value(ui.host.data, index);
    n := normalized(p, value);
    s := ui.scale;
    label_centered(ui, cx, y, p.name, ui.theme.text);
    A0 :: -0.75 * PI64;
    A1 :: 0.75 * PI64;
    r := (KNOB_SIZE / 2 - 4) * s;
    fill_circle(ui.canvas, cx * s, cy * s, r - 5 * s, ui.theme.knob);
    draw_arc(ui.canvas, cx * s, cy * s, r, 4 * s, A0, A1, ui.theme.track);
    a := A0 + n * (A1 - A0);
    if n > 0.001 draw_arc(ui.canvas, cx * s, cy * s, r, 4 * s, A0, a, ui.theme.accent);
    draw_line(ui.canvas, cx * s, cy * s, cx * s + (r - 6 * s) * det_sin(a), cy * s - (r - 6 * s) * det_cos(a), 3 * s, ui.theme.text);
    m := normalized(p, modulated_value(ui, index));
    if abs(m - n) > 0.001 {
        b := A0 + m * (A1 - A0);
        draw_arc(ui.canvas, cx * s, cy * s, r + 4 * s, 2 * s, min(a, b), max(a, b), ui.theme.modulation);
    }
    if focus_ring_shown(ui, param_focus_id(index)) draw_focus_ring(ui, x - 2, y + 12, KNOB_SIZE + 4, KNOB_SIZE + 4);
    if !param_control_overlay(ui, index, x - 14, y + 14 + KNOB_SIZE + 1, KNOB_SIZE + 28)
        label_centered(ui, cx, y + 14 + KNOB_SIZE + 4, param_to_text(p, value), ui.theme.dim_text);
    return changed;
}

knob :: (ui: *Ui, field: string, x: float64, y: float64) -> bool {
    return knob(ui, param_index(ui, field), x, y);
}

TOGGLE_W :: 44.0;
TOGGLE_H :: 22.0;

// An on/off switch for a parameter, its name above. Click to flip it.
toggle :: (ui: *Ui, index: int, x: float64, y: float64) -> bool {
    if index < 0 || index >= ui.params.count return false;
    p := ui.params[index];
    mouse_in(ui, x, y, TOGGLE_W, TOGGLE_H + 14);
    inside := mouse_in(ui, x, y + 14, TOGGLE_W, TOGGLE_H);
    changed := false;
    id := param_focus_id(index);
    focused := focusable(ui, id, !(p.flags & .READ_ONLY));
    flip_key := focused && (ui.key == .SPACE || ui.key == .ENTER) && !ui.key_used;
    if flip_key ui.key_used = true;
    tooltip(ui, inside, id, param_tooltip(ui, index));
    if ((ui.pressed && inside) || flip_key) && !(p.flags & .READ_ONLY) {
        v := ui.host.value(ui.host.data, index);
        ui.host.begin_edit(ui.host.data, index);
        ui.host.perform_edit(ui.host.data, index, ifx v >= 0.5 * (p.min + p.max) then p.min else p.max);
        ui.host.end_edit(ui.host.data, index);
        changed = true;
    }
    on := normalized(p, ui.host.value(ui.host.data, index)) >= 0.5;
    s := ui.scale;
    label_centered(ui, x + TOGGLE_W / 2, y, p.name, ui.theme.text);
    fill_rounded_rect(ui.canvas, x * s, (y + 14) * s, TOGGLE_W * s, TOGGLE_H * s, TOGGLE_H / 2 * s, ifx on then ui.theme.accent else ui.theme.track);
    knob_x := ifx on then x + TOGGLE_W - TOGGLE_H / 2 else x + TOGGLE_H / 2;
    fill_circle(ui.canvas, knob_x * s, (y + 14 + TOGGLE_H / 2) * s, (TOGGLE_H / 2 - 3) * s, ui.theme.text);
    if focus_ring_shown(ui, id) draw_focus_ring(ui, x - 2, y + 12, TOGGLE_W + 4, TOGGLE_H + 4);
    return changed;
}

toggle :: (ui: *Ui, field: string, x: float64, y: float64) -> bool {
    return toggle(ui, param_index(ui, field), x, y);
}

// A horizontal slider `w` wide, its name above and value to its right. Drag along it, or wheel, or double-click.
slider :: (ui: *Ui, index: int, x: float64, y: float64, w: float64) -> bool {
    if index < 0 || index >= ui.params.count return false;
    p := ui.params[index];
    mouse_in(ui, x, y, w, 30);
    inside := mouse_in(ui, x, y + 12, w, 18);
    value_w := max(label_width(ui, param_to_text(p, ui.host.value(ui.host.data, index))), 40.0);
    on_value := mouse_in(ui, x + w + 6, y + 12, value_w + 8, 18);
    changed := param_control(ui, index, inside, x, y + 12, w, 18, vertical = false, on_value = on_value);
    n := normalized(p, ui.host.value(ui.host.data, index));
    s := ui.scale;
    label(ui, x, y, p.name, ui.theme.text);
    fill_rounded_rect(ui.canvas, x * s, (y + 18) * s, w * s, 6 * s, 3 * s, ui.theme.track);
    if n > 0 fill_rounded_rect(ui.canvas, x * s, (y + 18) * s, n * w * s, 6 * s, 3 * s, ui.theme.accent);
    fill_circle(ui.canvas, (x + n * w) * s, (y + 21) * s, 7 * s, ui.theme.text);
    m := normalized(p, modulated_value(ui, index));
    if abs(m - n) > 0.001 fill_rect_l(ui, x + min(m, n) * w, y + 26, abs(m - n) * w, 2, ui.theme.modulation);
    if focus_ring_shown(ui, param_focus_id(index)) draw_focus_ring(ui, x - 9, y + 11, w + 18, 20);
    if !param_control_overlay(ui, index, x + w + 6, y + 12, max(value_w + 8, 64))
        label(ui, x + w + 10, y + 17, param_to_text(p, ui.host.value(ui.host.data, index)), ui.theme.dim_text);
    return changed;
}

slider :: (ui: *Ui, field: string, x: float64, y: float64, w: float64) -> bool {
    return slider(ui, param_index(ui, field), x, y, w);
}

// The input of a control for parameter `index` whose moving part is the rectangle (x, y, w, h), for a control of the plugin's own that
// works as [knob] (`vertical`) or [slider] do: drag, wheel, a double click for the default, and the keys and a typed value once it has the
// keyboard; a Ctrl-click (Command on macOS) or a double click on its value (where `on_value`) opens the box to type one. It shows the
// parameter's tooltip. Draw the control after it, and then [param_control_overlay] where its value goes. Returns whether it changed the value.
param_control :: (ui: *Ui, index: int, inside: bool, x: float64, y: float64, w: float64, h: float64, vertical: bool, on_value := false) -> bool {
    if index < 0 || index >= ui.params.count return false;
    p := ui.params[index];
    id := param_focus_id(index);
    writable := !(p.flags & .READ_ONLY);
    focused := focusable(ui, id, writable);
    tooltip(ui, inside || on_value, id, param_tooltip(ui, index));
    if writable && ui.pressed && ((inside && ui.modifiers & SHORTCUT_MODIFIER) || (on_value && ui.double_clicked)) {
        open_value_entry(ui, index);
        return false;
    }
    if focused && param_keys(ui, index) return true;
    return interact(ui, index, inside, vertical, ifx vertical then DRAG_PIXELS else w);
}

#scope_file

// Dragging, wheel and double-click for a continuous control; `inside` says whether the mouse is over it.
interact :: (ui: *Ui, index: int, inside: bool, vertical: bool, length: float64 = DRAG_PIXELS) -> bool {
    p := ui.params[index];
    if p.flags & .READ_ONLY return false;
    h := ui.host;
    if ui.pressed && inside {
        if ui.double_clicked {
            h.begin_edit(h.data, index);
            h.perform_edit(h.data, index, p.default_value);
            h.end_edit(h.data, index);
            return true;
        }
        ui.active = index;
        ui.drag_start_y = ifx vertical then ui.mouse_y else ui.mouse_x;
        ui.drag_start = normalized(p, h.value(h.data, index));
        h.begin_edit(h.data, index);
        return false;
    }
    if ui.active == index && ui.mouse_down && !ui.pressed {
        moved := ifx vertical then ui.drag_start_y - ui.mouse_y else ui.mouse_x - ui.drag_start_y;
        v := plain(p, ui.drag_start + moved / length);
        if v != h.value(h.data, index) {
            h.perform_edit(h.data, index, v);
            return true;
        }
        return false;
    }
    if ui.wheel != 0 && inside && ui.active < 0 {
        current := h.value(h.data, index);
        v: float64;
        if p.flags & .STEPPED v = clamp_param(p, current + (ifx ui.wheel > 0 then 1.0 else -1.0));
        else v = plain(p, normalized(p, current) + ui.wheel * WHEEL_STEP);
        if v != current {
            h.begin_edit(h.data, index);
            h.perform_edit(h.data, index, v);
            h.end_edit(h.data, index);
            return true;
        }
    }
    return false;
}
