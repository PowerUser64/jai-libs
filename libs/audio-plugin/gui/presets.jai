// The preset selector: a bar with the current preset's name between a previous and a next button, and a list that opens
// over the rest of the editor when the name is pressed. The generic editor has one when a plugin has presets; a
// plugin's own `editor` adds one with [preset_selector].

PRESET_BAR_H :: 26.0;           // how much taller the generic editor is for its bar
PRESET_EDITOR_MIN_W :: 220;     // and how wide it is at least, for a name to fit
PRESET_CONTROL_H :: 20.0;       // the bar's own height
PRESET_BUTTON_W :: 22.0;
PRESET_ROW_H :: 18.0;           // a row of the open list

// The list's state, across passes.
Preset_List :: struct {
    open: bool;
    drawn: bool;        // this pass's selector asked for it, so it's where they said
    x: float64;
    y: float64;
    w: float64;
    first: int;         // the preset in its top row, when they don't all fit

    // Input to the list while it's open. The widgets under it get none of it.
    mouse_x: float64 = -1;
    mouse_y: float64 = -1;
    pressed: bool;
    wheel: float64;
}

// Which preset the parameters' values are, or -1 if they're none: after a knob moved, or a state that isn't a preset.
current_preset :: (ui: *Ui) -> int {
    if matches_preset(ui, ui.chosen_preset) return ui.chosen_preset;
    for ui.presets if matches_preset(ui, it_index) return it_index;
    return -1;
} @UseResult

// Applies preset `index` from the editor, as the user's own edits: each parameter that changes is a whole gesture to the
// host, through the same path as [set_param], and all of them reach the audio thread at the same block. A drag going on
// ends first. Parameters already at their value are left alone, so a host's undo list isn't filled with them.
apply_preset :: (ui: *Ui, index: int) {
    if index < 0 || index >= ui.presets.count return;
    end_drag(ui);
    h := ui.host;
    if ui.instance begin_request_batch(ui.instance);
    for p, i: ui.params {
        if !preset_sets(p) continue;
        v := preset_value(ui.presets[index], p, i);
        if h.value(h.data, i) != v set_param(ui, i, v);
    }
    if ui.instance end_request_batch(ui.instance);
    ui.chosen_preset = index;
    ui.redraw_again = true;     // what's already drawn in this pass shows the old values
    if ui.preset_chosen ui.preset_chosen(h.data, index);
}

// The selector, its top left at (x, y), `w` wide: PRESET_CONTROL_H tall, and a list below it when open. Press the arrows
// for the previous and next preset, wrapping round; turn the wheel over the name for the same without wrapping; press
// the name for the list, where the wheel scrolls, a press on a row applies it and a press elsewhere closes it. Draws
// nothing for a plugin with no presets. Call it after the widgets it may cover are drawn or before, as the list goes on
// top at the end of the pass either way. Returns whether a button or the wheel applied a preset in this pass.
preset_selector :: (ui: *Ui, x: float64, y: float64, w: float64) -> changed: bool {
    count := ui.presets.count;
    if !count return false;
    current := current_preset(ui);
    name_x := x + PRESET_BUTTON_W;
    name_w := max(w - 2 * PRESET_BUTTON_W, 0);
    h := PRESET_CONTROL_H;
    in_previous := mouse_in(ui, x, y, PRESET_BUTTON_W, h);
    in_next := mouse_in(ui, name_x + name_w, y, PRESET_BUTTON_W, h);
    in_name := mouse_in(ui, name_x, y, name_w, h);

    chosen := -1;
    if ui.pressed {
        if in_previous chosen = ifx current <= 0 then count - 1 else current - 1;
        if in_next     chosen = (current + 1) % count;
        if in_name {
            ui.preset_list.open = true;
            ui.preset_list.first = -1;
            ui.preset_list.mouse_x, ui.preset_list.mouse_y = -1, -1;
        }
    } else if in_name && ui.wheel != 0 { // no NaN: the mouse's, from the system
        step := ifx ui.wheel > 0 then -1 else 1;
        if current < 0 chosen = ifx step > 0 then 0 else count - 1;
        else if current + step >= 0 && current + step < count chosen = current + step;
    }
    if chosen >= 0 {
        apply_preset(ui, chosen);
        current = chosen;
    }

    theme := *ui.theme;
    fill_rect_l(ui, name_x, y, name_w, h, ifx ui.preset_list.open then theme.track else theme.knob);
    fill_rect_l(ui, x, y, PRESET_BUTTON_W, h, ifx in_previous then theme.track else theme.header);
    fill_rect_l(ui, name_x + name_w, y, PRESET_BUTTON_W, h, ifx in_next then theme.track else theme.header);
    label_centered(ui, x + PRESET_BUTTON_W / 2, y + (h - 8) / 2, "<", theme.text);
    label_centered(ui, name_x + name_w + PRESET_BUTTON_W / 2, y + (h - 8) / 2, ">", theme.text);
    text := ifx current >= 0 then ui.presets[current].name else "Custom";
    color := ifx current >= 0 then theme.text else theme.dim_text;
    label(ui, name_x + 6, y + (h - 8) / 2, fit_label(ui, text, name_w - 12), color);

    list := *ui.preset_list;
    list.x, list.y, list.w = name_x, y + h, name_w;
    list.drawn = true;
    return chosen >= 0;
}

#scope_module

// Takes this pass's input for the open list, leaving the widgets under it with none. Before they run.
withhold_input_for_preset_list :: (ui: *Ui) {
    list := *ui.preset_list;
    if !list.open return;
    list.mouse_x, list.mouse_y = ui.mouse_x, ui.mouse_y;
    list.pressed = ui.pressed;
    list.wheel = ui.wheel;
    ui.mouse_x, ui.mouse_y = -1, -1;
    ui.pressed = false;
    ui.double_clicked = false;
    ui.wheel = 0;
}

// Handles the open list's input and draws it over everything else, last in a pass. A pass with no selector closes it.
preset_list_pass :: (ui: *Ui) {
    list := *ui.preset_list;
    if !list.open return;
    if !list.drawn { list.open = false; return; }
    count := ui.presets.count;
    rows := clamp(cast(int) floor((ui.height - list.y - 2) / PRESET_ROW_H), 1, count);
    current := current_preset(ui);
    if list.first < 0 list.first = clamp(current - rows / 2, 0, count - rows);     // just opened: show the current one

    if list.wheel != 0 {
        list.first = clamp(list.first - (ifx list.wheel > 0 then 1 else -1), 0, count - rows);
        list.wheel = 0;
    }
    hover := -1;
    if mouse_in_list(list, rows) hover = list.first + cast(int) floor((list.mouse_y - list.y) / PRESET_ROW_H);
    if list.pressed {
        list.pressed = false;
        list.open = false;
        if hover >= 0 apply_preset(ui, hover);
        return;
    }

    theme := *ui.theme;
    fill_rect_l(ui, list.x, list.y, list.w, rows * PRESET_ROW_H, theme.header);
    for row: 0..rows - 1 {
        index := list.first + row;
        y := list.y + row * PRESET_ROW_H;
        if index == hover fill_rect_l(ui, list.x, y, list.w, PRESET_ROW_H, theme.track);
        color := ifx index == current then theme.accent else theme.text;
        label(ui, list.x + 6, y + (PRESET_ROW_H - 8) / 2, fit_label(ui, ui.presets[index].name, list.w - 12), color);
    }
}

#scope_file

mouse_in_list :: (list: *Preset_List, rows: int) -> bool {
    return list.mouse_x >= list.x && list.mouse_x < list.x + list.w && list.mouse_y >= list.y && list.mouse_y < list.y + rows * PRESET_ROW_H;
}

// Whether the parameters' values are this preset's. Within a millionth of a range, as a format may hold them in 32 bits.
matches_preset :: (ui: *Ui, index: int) -> bool {
    if index < 0 || index >= ui.presets.count return false;
    h := ui.host;
    for p, i: ui.params {
        if !preset_sets(p) continue;
        if abs(h.value(h.data, i) - preset_value(ui.presets[index], p, i)) > 1.0e-6 * (p.max - p.min) return false;
    }
    return true;
}

#scope_module

// `text`, cut short with dots to fit `w` logical pixels. Temporary, if cut.
fit_label :: (ui: *Ui, text: string, w: float64) -> string {
    if label_width(ui, text) <= w return text;
    n := text.count;
    while n > 0 {
        n -= 1;
        // Not in the middle of a UTF-8 character.
        if n < text.count && (text[n] & 0xC0) == 0x80 continue;
        short := tprint("%...", slice(text, 0, n));
        if label_width(ui, short) <= w return short;
    }
    return "";
}
