// The widgets. Most return true in the frame in which they were clicked or changed.
//
// A label is what a widget shows and what it's known by, so two in the same window need different ones. What follows "##" isn't shown: "Delete##2". Or use [with_id].

// ---- Layout -------------------------------------------------------------------------------------------------------------------------------------------

// A line across.
separator :: () { C.Separator(); }
// A line across with a heading in it.
separator_text :: (label: string) {
    auto_release_temp();
    C.SeparatorText(temp_c_string(label));
}
// Puts the next widget beside the last one, at `offset` from the left edge if it isn't 0, and `gap` apart if it isn't negative.
same_line :: (offset: float = 0, gap: float = -1) { C.SameLine(offset, gap); }
new_line :: () { C.NewLine(); }
// A small gap.
spacing :: () { C.Spacing(); }
// Takes up room with nothing in it.
empty_space :: (size: Vector2) { C.Dummy(size); }
// Moves what follows to the right. 0 is the style's own width.
indent :: (width: float = 0) { C.Indent(width); }
unindent :: (width: float = 0) { C.Unindent(width); }
// Lowers text that comes before a button or slider on the same line to the height of theirs.
align_text_to_widgets :: () { C.AlignTextToFramePadding(); }

// The width of the next slider, field or such. A negative number leaves that much to the right.
set_next_item_width :: (width: float) { C.SetNextItemWidth(width); }
// Where the next widget goes, on the whole area, as the mouse's position counts. For [window_draw_list].
cursor_position :: () -> Vector2 { return C.GetCursorScreenPos(); } @UseResult
set_cursor_position :: (position: Vector2) { C.SetCursorScreenPos(position); }
// The height of a line of text, and of a widget with a frame, such as a button.
line_height :: () -> float { return C.GetTextLineHeight(); } @UseResult
widget_height :: () -> float { return C.GetFrameHeight(); } @UseResult

// ---- Text ---------------------------------------------------------------------------------------------------------------------------------------------

// Text, in `print`'s style: `text("% of %", done, total)`. With no arguments it's shown as it is, percent signs too, so text from outside is safe.
text :: (format: string, args: ..Any) {
    auto_release_temp();
    s := formatted(format, args);
    C.TextUnformatted(s.data, s.data + s.count);
}
// Text in a color, red, green, blue and alpha from 0 to 1.
text_colored :: (color: Vector4, format: string, args: ..Any) {
    C.PushStyleColorImVec4(cast(s32) Imgui_Color.TEXT, color);
    text(format, ..args);
    C.PopStyleColor(1);
}
// Text in the color of things that can't be used.
text_disabled :: (format: string, args: ..Any) {
    text_colored(C.GetStyle().Colors[Imgui_Color.TEXT_DISABLED], format, ..args);
}
// Text that's broken into lines at the window's edge.
text_wrapped :: (format: string, args: ..Any) {
    C.PushTextWrapPos(0);
    text(format, ..args);
    C.PopTextWrapPos();
}
// Text with a dot before it.
bullet_text :: (format: string, args: ..Any) {
    auto_release_temp();
    C.BulletTextUnformatted(temp_c_string(formatted(format, args)));
}
// A value with a label, lined up as a field's are.
label_text :: (label: string, format: string, args: ..Any) {
    auto_release_temp();
    C.LabelTextUnformatted(temp_c_string(label), temp_c_string(formatted(format, args)));
}
// Text that can be clicked, as a link. It opens nothing by itself.
text_link :: (label: string) -> bool {
    auto_release_temp();
    return C.TextLink(temp_c_string(label));
}
// How large a text will be. `wrap_width` breaks it into lines, if it isn't negative.
text_size :: (value: string, wrap_width: float = -1) -> Vector2 { return C.CalcTextSize(value.data, value.data + value.count, false, wrap_width); } @UseResult

// ---- Buttons and choices ------------------------------------------------------------------------------------------------------------------------------

// A button. `size` 0 fits the label, and a negative number leaves that much to the edge.
button :: (label: string, size := Vector2.{}) -> bool {
    auto_release_temp();
    return C.Button(temp_c_string(label), size);
}
// A button as high as text.
small_button :: (label: string) -> bool {
    auto_release_temp();
    return C.SmallButton(temp_c_string(label));
}
// An area that can be clicked and dragged, with nothing to see: for widgets of your own.
invisible_button :: (name: string, size: Vector2, flags: Imgui_Button_Flags = 0) -> bool {
    auto_release_temp();
    return C.InvisibleButton(temp_c_string(name), size, bits(flags));
}
arrow_button :: (name: string, direction: Imgui_Direction) -> bool {
    auto_release_temp();
    return C.ArrowButton(temp_c_string(name), cast(C.Dir) direction);
}

checkbox :: (label: string, value: *bool) -> bool {
    auto_release_temp();
    return C.Checkbox(temp_c_string(label), value);
}
// A checkbox for a flag of an `enum_flags` value: `checkbox("Bold", *style, .BOLD)`. For a flag of several bits, it's half checked when some are set.
checkbox :: (label: string, flags: *$T, flag: T) -> bool
#modify { return is_flags(T), "dear-imgui.checkbox: takes a *bool, or a pointer to an enum_flags value and a flag"; } {
    auto_release_temp();
    all := (flags.* & flag) == flag;
    some := !all && (flags.* & flag) != 0;
    if some C.PushItemFlag(cast(s32) C.ItemFlags_.MixedValue, true);
    changed := C.Checkbox(temp_c_string(label), *all);
    if some C.PopItemFlag();
    if changed {
        if all flags.* |= flag; else flags.* &= ~flag;
    }
    return changed;
}

// One of several round buttons, filled if `active`.
radio_button :: (label: string, active: bool) -> bool {
    auto_release_temp();
    return C.RadioButton(temp_c_string(label), active);
}
// The same, filled if `value` is `choice`, which clicking it makes it: `radio_button("Saw", *shape, .SAW)`.
radio_button :: (label: string, value: *$T, choice: T) -> bool {
    auto_release_temp();
    clicked := C.RadioButton(temp_c_string(label), value.* == choice);
    if clicked value.* = choice;
    return clicked;
}

// A bar that's filled from 0 to 1. `overlay` is text on it, the percentage if it's empty. `size` as for a [button], with a width of -1 for all there is.
progress_bar :: (fraction: float, size := Vector2.{ -FLOAT32_MIN, 0 }, overlay := "") {
    auto_release_temp();
    C.ProgressBar(fraction, size, optional(overlay));
}

// A choice of an enum's values, by their names: `combo("Shape", *shape)`.
combo :: (label: string, value: *$T, flags: Imgui_Combo_Flags = 0) -> bool
#modify { return is_plain_enum(T), "dear-imgui.combo: takes a pointer to an enum, or a pointer to an integer and the texts to choose from"; } {
    info := type_info(T);
    current := "";
    for info.values if cast(T) it == value.* { current = info.names[it_index]; break; }
    if !begin_combo_box(label, current, flags) return false;
    defer end_combo_box();
    changed := false;
    for info.values {
        choice := cast(T) it;
        if choice_row(info.names[it_index], it_index, choice == value.*) && choice != value.* {
            value.* = choice;
            changed = true;
        }
    }
    return changed;
}
// A choice of texts. `index` is the chosen one's, or anything else for none.
combo :: (label: string, index: *$T, items: [] string, flags: Imgui_Combo_Flags = 0) -> bool
#modify { return is_number(T, integers_only = true), "dear-imgui.combo: the index must be an integer"; } {
    current := ifx index.* >= 0 && index.* < items.count then items[index.*] else "";
    if !begin_combo_box(label, current, flags) return false;
    defer end_combo_box();
    changed := false;
    for items {
        if choice_row(it, it_index, index.* == it_index) && index.* != it_index {
            index.* = cast(T) it_index;
            changed = true;
        }
    }
    return changed;
}
// The same as a list that's always open, `rows` high. With -1, as many rows as there are items, but 7 at most. The height is upstream's ListBox's.
list_box :: (label: string, index: *$T, items: [] string, rows := -1) -> bool
#modify { return is_number(T, integers_only = true), "dear-imgui.list_box: the index must be an integer"; } {
    shown := ifx rows < 0 then min(items.count, 7) else rows;
    height := C.GetTextLineHeightWithSpacing() * (cast(float) shown + 0.25) + C.GetStyle().FramePadding.y * 2;    // BeginListBox rounds it down, as ListBox does
    if !begin_list_area(label, .{ 0, height }) return false;
    defer end_list_area();
    changed := false;
    for visible_rows(items.count) {
        if choice_row(items[it], it, index.* == it) && index.* != it {
            index.* = cast(T) it;
            changed = true;
        }
    }
    return changed;
}

// A line that can be clicked, marked if `selected`. `size` 0 takes the whole width.
selectable :: (label: string, selected := false, flags: Imgui_Selectable_Flags = 0, size := Vector2.{}) -> bool {
    auto_release_temp();
    return C.Selectable(temp_c_string(label), selected, bits(flags), size);
}
// The same, which changes `selected` when clicked.
selectable :: (label: string, selected: *bool, flags: Imgui_Selectable_Flags = 0, size := Vector2.{}) -> bool {
    auto_release_temp();
    return C.SelectableBoolPtr(temp_c_string(label), selected, bits(flags), size);
}

// A line in a [menu]. `shortcut` is only shown: see [shortcut]. `selected` puts a mark before it.
menu_item :: (label: string, shortcut_text := "", selected := false, enabled := true) -> bool {
    auto_release_temp();
    return C.MenuItem(temp_c_string(label), optional(shortcut_text), selected, enabled);
}
// The same, which changes `selected` when clicked.
menu_item :: (label: string, shortcut_text: string, selected: *bool, enabled := true) -> bool {
    auto_release_temp();
    return C.MenuItemBoolPtr(temp_c_string(label), optional(shortcut_text), selected, enabled);
}

// ---- Numbers ------------------------------------------------------------------------------------------------------------------------------------------
//
// `value` points to any integer or float, or to several at once: a fixed array, a Vector2, a Vector3 or a Vector4.
//
// `format` is how a number is shown. Its first `%` is the number, and everything else is shown as it is: "% dB", "% %", "x%". Empty is just the number. `decimals` is how many digits follow
// the point of a float, and -1 is three. A slider's value is rounded to what's shown, unless the flag `.NO_ROUND_TO_FORMAT` is set.

// A number between `low` and `high`, by dragging. Ctrl and a click, or Tab, allow typing it, and then it may be outside them without `.CLAMP_ON_INPUT`.
slider :: (label: string, value: *$T, low: T, high: T, format := "", decimals := -1, flags: Imgui_Slider_Flags = 0) -> bool
#modify { return is_number(T), "dear-imgui.slider: takes a pointer to an integer, a float, a fixed array of them, or a Vector2, 3 or 4"; } {
    auto_release_temp();
    low_, high_ := low, high;
    return C.SliderScalar(temp_c_string(label), data_type(T), value, *low_, *high_, number_format(T, format, decimals), bits(flags));
}
slider :: (label: string, values: *[$N] $T, low: T, high: T, format := "", decimals := -1, flags: Imgui_Slider_Flags = 0) -> bool
#modify { return is_number(T), "dear-imgui.slider: takes a pointer to an integer, a float, a fixed array of them, or a Vector2, 3 or 4"; } {
    auto_release_temp();
    low_, high_ := low, high;
    return C.SliderScalarN(temp_c_string(label), data_type(T), values.data, N, *low_, *high_, number_format(T, format, decimals), bits(flags));
}
slider :: (label: string, value: *Vector2, low: float, high: float, format := "", decimals := -1, flags: Imgui_Slider_Flags = 0) -> bool { return slider(label, cast(*[2] float) value, low, high, format, decimals, flags); }
slider :: (label: string, value: *Vector3, low: float, high: float, format := "", decimals := -1, flags: Imgui_Slider_Flags = 0) -> bool { return slider(label, cast(*[3] float) value, low, high, format, decimals, flags); }
slider :: (label: string, value: *Vector4, low: float, high: float, format := "", decimals := -1, flags: Imgui_Slider_Flags = 0) -> bool { return slider(label, cast(*[4] float) value, low, high, format, decimals, flags); }

// An upright slider.
vertical_slider :: (label: string, size: Vector2, value: *$T, low: T, high: T, format := "", decimals := -1, flags: Imgui_Slider_Flags = 0) -> bool
#modify { return is_number(T), "dear-imgui.vertical_slider: takes a pointer to an integer or a float"; } {
    auto_release_temp();
    low_, high_ := low, high;
    return C.VSliderScalar(temp_c_string(label), size, data_type(T), value, *low_, *high_, number_format(T, format, decimals), bits(flags));
}

// An angle in radians, shown in degrees.
slider_angle :: (label: string, radians: *float, low_degrees: float = -360, high_degrees: float = 360, flags: Imgui_Slider_Flags = 0) -> bool {
    auto_release_temp();
    return C.SliderAngle(temp_c_string(label), radians, low_degrees, high_degrees, temp_c_string("%.0f deg"), bits(flags));
}

// A number that's changed by dragging, by `speed` for each unit of the mouse. With `low` and `high` equal, there's no limit.
drag :: (label: string, value: *$T, speed: float = 1, low: T = 0, high: T = 0, format := "", decimals := -1, flags: Imgui_Slider_Flags = 0) -> bool
#modify { return is_number(T), "dear-imgui.drag: takes a pointer to an integer, a float, a fixed array of them, or a Vector2, 3 or 4"; } {
    auto_release_temp();
    low_, high_ := low, high;
    return C.DragScalar(temp_c_string(label), data_type(T), value, speed, *low_, *high_, number_format(T, format, decimals), bits(flags));
}
drag :: (label: string, values: *[$N] $T, speed: float = 1, low: T = 0, high: T = 0, format := "", decimals := -1, flags: Imgui_Slider_Flags = 0) -> bool
#modify { return is_number(T), "dear-imgui.drag: takes a pointer to an integer, a float, a fixed array of them, or a Vector2, 3 or 4"; } {
    auto_release_temp();
    low_, high_ := low, high;
    return C.DragScalarN(temp_c_string(label), data_type(T), values.data, N, speed, *low_, *high_, number_format(T, format, decimals), bits(flags));
}
drag :: (label: string, value: *Vector2, speed: float = 1, low: float = 0, high: float = 0, format := "", decimals := -1, flags: Imgui_Slider_Flags = 0) -> bool { return drag(label, cast(*[2] float) value, speed, low, high, format, decimals, flags); }
drag :: (label: string, value: *Vector3, speed: float = 1, low: float = 0, high: float = 0, format := "", decimals := -1, flags: Imgui_Slider_Flags = 0) -> bool { return drag(label, cast(*[3] float) value, speed, low, high, format, decimals, flags); }
drag :: (label: string, value: *Vector4, speed: float = 1, low: float = 0, high: float = 0, format := "", decimals := -1, flags: Imgui_Slider_Flags = 0) -> bool { return drag(label, cast(*[4] float) value, speed, low, high, format, decimals, flags); }

// A number that's typed. `step` adds - and + buttons, which go by `fast_step` with Ctrl held.
input_number :: (label: string, value: *$T, step: T = 0, fast_step: T = 0, format := "", decimals := -1, flags: Imgui_Input_Text_Flags = 0) -> bool
#modify { return is_number(T), "dear-imgui.input_number: takes a pointer to an integer, a float, a fixed array of them, or a Vector2, 3 or 4"; } {
    auto_release_temp();
    step_, fast_step_ := step, fast_step;
    return C.InputScalar(temp_c_string(label), data_type(T), value, ifx step != 0 then *step_, ifx fast_step != 0 then *fast_step_, number_format(T, format, decimals), bits(flags));
}
input_number :: (label: string, values: *[$N] $T, format := "", decimals := -1, flags: Imgui_Input_Text_Flags = 0) -> bool
#modify { return is_number(T), "dear-imgui.input_number: takes a pointer to an integer, a float, a fixed array of them, or a Vector2, 3 or 4"; } {
    auto_release_temp();
    return C.InputScalarN(temp_c_string(label), data_type(T), values.data, N, null, null, number_format(T, format, decimals), bits(flags));
}
input_number :: (label: string, value: *Vector2, format := "", decimals := -1, flags: Imgui_Input_Text_Flags = 0) -> bool { return input_number(label, cast(*[2] float) value, format, decimals, flags); }
input_number :: (label: string, value: *Vector3, format := "", decimals := -1, flags: Imgui_Input_Text_Flags = 0) -> bool { return input_number(label, cast(*[3] float) value, format, decimals, flags); }
input_number :: (label: string, value: *Vector4, format := "", decimals := -1, flags: Imgui_Input_Text_Flags = 0) -> bool { return input_number(label, cast(*[4] float) value, format, decimals, flags); }

// A color, red, green and blue from 0 to 1, and alpha in a Vector4. A click on it opens a [color_picker].
color_edit :: (label: string, color: *Vector3, flags: Imgui_Color_Edit_Flags = 0) -> bool {
    auto_release_temp();
    return C.ColorEdit3(temp_c_string(label), *color.x, bits(flags));
}
color_edit :: (label: string, color: *Vector4, flags: Imgui_Color_Edit_Flags = 0) -> bool {
    auto_release_temp();
    return C.ColorEdit4(temp_c_string(label), *color.x, bits(flags));
}
// The large one, with a field and a bar to choose from.
color_picker :: (label: string, color: *Vector3, flags: Imgui_Color_Edit_Flags = 0) -> bool {
    auto_release_temp();
    return C.ColorPicker3(temp_c_string(label), *color.x, bits(flags));
}
color_picker :: (label: string, color: *Vector4, flags: Imgui_Color_Edit_Flags = 0) -> bool {
    auto_release_temp();
    return C.ColorPicker4(temp_c_string(label), *color.x, bits(flags), null);
}
// A square in a color.
color_button :: (name: string, color: Vector4, flags: Imgui_Color_Edit_Flags = 0, size := Vector2.{}) -> bool {
    auto_release_temp();
    return C.ColorButton(temp_c_string(name), color, bits(flags), size);
}

// ---- Text fields --------------------------------------------------------------------------------------------------------------------------------------

// A line of text to type in. It can become as long as needed.
//
// When the text changes, the old one is freed and a new one allocated, both with `context.allocator`. So `value` must be empty or come from there, and not be a literal: `name := copy_string("Untitled");`.
//
// - hint: shown while it's empty.
//
// Returns true when the text changed, or with the flag `.ENTER_RETURNS_TRUE`, when Enter was pressed.
input_text :: (label: string, value: *string, hint := "", flags: Imgui_Input_Text_Flags = 0) -> bool { return edit_string(label, value, hint, false, .{}, flags); }
// The same, for an array that's yours: it grows as arrays do, with the allocator it has.
input_text :: (label: string, value: *[..] u8, hint := "", flags: Imgui_Input_Text_Flags = 0) -> bool { return edit_array(label, value, hint, false, .{}, flags); }

// Several lines of text to type in. `size` as for [child], with a height of 0 for some eight lines. See [input_text]. With a text of many kilobytes, use an array, as a string is copied in each frame.
input_text_lines :: (label: string, value: *string, size := Vector2.{}, flags: Imgui_Input_Text_Flags = 0) -> bool { return edit_string(label, value, "", true, size, flags); }
input_text_lines :: (label: string, value: *[..] u8, size := Vector2.{}, flags: Imgui_Input_Text_Flags = 0) -> bool { return edit_array(label, value, "", true, size, flags); }

// ---- Pictures and curves ------------------------------------------------------------------------------------------------------------------------------

// A picture. `uv0` and `uv1` are the part of it to show, from 0 to 1.
image :: (texture: Imgui_Texture, size: Vector2, uv0 := Vector2.{ 0, 0 }, uv1 := Vector2.{ 1, 1 }) { C.Image(texture_ref(texture), size, uv0, uv1); }
image_button :: (name: string, texture: Imgui_Texture, size: Vector2, uv0 := Vector2.{ 0, 0 }, uv1 := Vector2.{ 1, 1 }, background := Vector4.{}, tint := Vector4.{ 1, 1, 1, 1 }) -> bool {
    auto_release_temp();
    return C.ImageButton(temp_c_string(name), texture_ref(texture), size, uv0, uv1, background, tint);
}

// Numbers as a curve. With `low` and `high` equal, they're the smallest and largest of them. `first` is where to begin, for a ring buffer.
plot_lines :: (label: string, values: [] float, low: float = 0, high: float = 0, size := Vector2.{}, overlay := "", first := 0) {
    auto_release_temp();
    a, b := plot_limits(low, high);
    C.PlotLines(temp_c_string(label), values.data, cast(s32) values.count, cast(s32) first, optional(overlay), a, b, size, size_of(float));
}
// Numbers as bars.
plot_bars :: (label: string, values: [] float, low: float = 0, high: float = 0, size := Vector2.{}, overlay := "", first := 0) {
    auto_release_temp();
    a, b := plot_limits(low, high);
    C.PlotHistogram(temp_c_string(label), values.data, cast(s32) values.count, cast(s32) first, optional(overlay), a, b, size, size_of(float));
}

// ---- Dragging and dropping ----------------------------------------------------------------------------------------------------------------------------

// Lets the last widget be dragged, with a copy of `value`, which must not be larger than it has to be: it's copied as it is. `type` names the kind of value, in at most 32 bytes. `shown` is what's by the mouse while dragging.
drag_source :: (type: string, value: $T, shown: string, flags: Imgui_Drag_Drop_Flags = 0) -> bool {
    auto_release_temp();
    assert(type.count > 0 && type.count <= 32, "dear-imgui.drag_source: the type's name must have 1 to 32 bytes, and % has %", type, type.count);
    if !C.BeginDragDropSource(bits(flags)) return false;
    copy := value;
    C.SetDragDropPayload(temp_c_string(type), *copy, size_of(T), 0);
    text(shown);
    C.EndDragDropSource();
    return true;
}
// Takes what's dropped on the last widget, if it was dragged with this name and a value of the same size.
drop_target :: (type: string, value: *$T, flags: Imgui_Drag_Drop_Flags = 0) -> bool {
    auto_release_temp();
    if !C.BeginDragDropTarget() return false;
    defer C.EndDragDropTarget();
    payload := C.AcceptDragDropPayload(temp_c_string(type), bits(flags));
    if !payload return false;
    assert(payload.DataSize == size_of(T), "dear-imgui.drop_target: \"%\" was dragged with a value of % bytes, and % are expected", type, payload.DataSize, size_of(T));
    memcpy(value, payload.Data, size_of(T));
    return true;
}

// ---- The last widget, keys and the mouse --------------------------------------------------------------------------------------------------------------

is_item_hovered :: (flags: Imgui_Hovered_Flags = 0) -> bool { return C.IsItemHovered(bits(flags)); } @UseResult
// Whether it's held with the mouse, or typed into.
is_item_active :: () -> bool { return C.IsItemActive(); } @UseResult
is_item_focused :: () -> bool { return C.IsItemFocused(); } @UseResult
is_item_visible :: () -> bool { return C.IsItemVisible(); } @UseResult
is_item_clicked :: (which := Imgui_Mouse_Button.LEFT) -> bool { return C.IsItemClicked(cast(s32) which); } @UseResult
is_item_edited :: () -> bool { return C.IsItemEdited(); } @UseResult
is_item_activated :: () -> bool { return C.IsItemActivated(); } @UseResult
is_item_deactivated :: () -> bool { return C.IsItemDeactivated(); } @UseResult
// When the user has finished changing it: the moment for an undo step, or for work that's too slow for each frame.
is_item_deactivated_after_edit :: () -> bool { return C.IsItemDeactivatedAfterEdit(); } @UseResult
// Its upper left and lower right corner, as the mouse's position counts.
item_rect :: () -> low: Vector2, high: Vector2 { return C.GetItemRectMin(), C.GetItemRectMax(); } @UseResult
// Gives the keyboard to the next widget, or the one `offset` after it. -1 is the last one.
set_keyboard_focus_here :: (offset := 0) { C.SetKeyboardFocusHere(cast(s32) offset); }
// Makes the last widget the one that has the keyboard when its window appears.
set_item_default_focus :: () { C.SetItemDefaultFocus(); }

is_key_down :: (key: Imgui_Key) -> bool { return C.IsKeyDown(cast(C.Key) key); } @UseResult
// Whether a key went down in this frame, or was held long enough to repeat.
is_key_pressed :: (key: Imgui_Key, repeat := true) -> bool { return C.IsKeyPressed(cast(C.Key) key, repeat); } @UseResult
is_key_released :: (key: Imgui_Key) -> bool { return C.IsKeyReleased(cast(C.Key) key); } @UseResult
// Whether keys were pressed together, such as `shortcut(.CTRL, .S)`, while this window has the keyboard and nothing in it wants them more.
shortcut :: (held: Imgui_Modifiers, key: Imgui_Key, flags: Imgui_Input_Flags = 0) -> bool { return C.Shortcut((cast(s32) held) | (cast(s32) key), bits(flags)); } @UseResult

mouse_position :: () -> Vector2 { return C.GetMousePos(); } @UseResult
is_mouse_down :: (which := Imgui_Mouse_Button.LEFT) -> bool { return C.IsMouseDown(cast(s32) which); } @UseResult
is_mouse_clicked :: (which := Imgui_Mouse_Button.LEFT, repeat := false) -> bool { return C.IsMouseClicked(cast(s32) which, repeat); } @UseResult
is_mouse_released :: (which := Imgui_Mouse_Button.LEFT) -> bool { return C.IsMouseReleased(cast(s32) which); } @UseResult
is_mouse_double_clicked :: (which := Imgui_Mouse_Button.LEFT) -> bool { return C.IsMouseDoubleClicked(cast(s32) which); } @UseResult
// How far the mouse is from where the button went down, or 0 if it was hardly moved. `reset_mouse_drag` starts again from here.
mouse_drag :: (which := Imgui_Mouse_Button.LEFT, threshold: float = -1) -> Vector2 { return C.GetMouseDragDelta(cast(s32) which, threshold); } @UseResult
reset_mouse_drag :: (which := Imgui_Mouse_Button.LEFT) { C.ResetMouseDragDelta(cast(s32) which); }

#scope_module

// `format` with its arguments, in temporary storage, or as it is if there are none.
formatted :: (format: string, args: [] Any) -> string {
    if !args.count return format;
    return tprint(format, ..args);
}

choice_row :: (label: string, index: int, selected: bool) -> bool {
    push_id(index);     // two may have the same text
    defer pop_id();
    clicked := selectable(ifx label then label else "##", selected);
    if selected C.SetItemDefaultFocus();
    return clicked;
}

plot_limits :: (low: float, high: float) -> float, float {
    if low == high return FLOAT32_MAX, FLOAT32_MAX;     // Dear ImGui looks for them
    return low, high;
}

texture_ref :: (texture: Imgui_Texture) -> C.ImTextureRef {
    ref: C.ImTextureRef;
    ref._TexData = texture.managed;
    if !texture.managed ref._TexID = texture.id;
    return ref;
}

is_number :: (T: Type, integers_only := false) -> bool {
    info := cast(*Type_Info) T;
    if info.type == .FLOAT return !integers_only && (info.runtime_size == 4 || info.runtime_size == 8);
    return info.type == .INTEGER && info.runtime_size <= 8;
}

is_flags :: (T: Type) -> bool {
    info := cast(*Type_Info) T;
    return info.type == .ENUM && ((cast(*Type_Info_Enum) info).enum_type_flags & .FLAGS) != 0;
}

is_plain_enum :: (T: Type) -> bool {
    info := cast(*Type_Info) T;
    return info.type == .ENUM && ((cast(*Type_Info_Enum) info).enum_type_flags & .FLAGS) == 0;
}

data_type :: ($T: Type) -> s32 {
    #if T == s8           return cast(s32) C.DataType_.S8;
    else #if T == u8      return cast(s32) C.DataType_.U8;
    else #if T == s16     return cast(s32) C.DataType_.S16;
    else #if T == u16     return cast(s32) C.DataType_.U16;
    else #if T == s32     return cast(s32) C.DataType_.S32;
    else #if T == u32     return cast(s32) C.DataType_.U32;
    else #if T == s64     return cast(s32) C.DataType_.S64;
    else #if T == u64     return cast(s32) C.DataType_.U64;
    else #if T == float32 return cast(s32) C.DataType_.Float;
    else #if T == float64 return cast(s32) C.DataType_.Double;
    else #assert false "dear-imgui: not a number";
}

// The C format for a number of this type from one in this module's style.
number_format :: ($T: Type, format: string, decimals: int) -> *u8 {
    KIND :: #run number_kind(T);
    #if KIND == .FLOAT  conversion := tprint("%1.%2f", "%", ifx decimals < 0 then 3 else min(decimals, 99));
    else #if KIND == .S64 conversion := "%lld";
    else #if KIND == .U64 conversion := "%llu";
    else #if KIND == .UNSIGNED conversion := "%u";
    else conversion := "%d";
    if !format return temp_c_string(conversion);
    result: [..] u8;
    result.allocator = temp;
    placed := false;
    for c: cast([] u8) format {
        if c != #char "%" array_add(*result, c);
        else if !placed { for cast([] u8) conversion array_add(*result, it); placed = true; }
        else array_add(*result, #char "%", #char "%");
    }
    array_add(*result, 0);
    return result.data;
}

Number_Kind :: enum { SIGNED; UNSIGNED; S64; U64; FLOAT; }

number_kind :: (T: Type) -> Number_Kind {
    info := cast(*Type_Info) T;
    if info.type == .FLOAT return .FLOAT;
    signed := (cast(*Type_Info_Integer) info).signed;
    if info.runtime_size == 8 return ifx signed then .S64 else .U64;
    return ifx signed then .SIGNED else .UNSIGNED;
}

// Dear ImGui keeps the text that's being typed, and writes it into the program's at the end of the call. If there isn't room for it, or the length changes, it calls [on_text_change] first.
Text_Change :: struct {
    caller: *#Context;
    value: *[..] u8;
    changed: bool;
}

edit_array :: (label: string, value: *[..] u8, hint: string, lines: bool, size: Vector2, flags: Imgui_Input_Text_Flags) -> bool {
    change: Text_Change;
    return edit(*change, label, value, hint, lines, size, flags);
}

edit_string :: (label: string, value: *string, hint: string, lines: bool, size: Vector2, flags: Imgui_Input_Text_Flags) -> bool {
    auto_release_temp();
    copy: [..] u8;
    copy.allocator = temp;
    array_reserve(*copy, value.count + 1);
    memcpy(copy.data, value.data, value.count);
    copy.count = value.count;
    change: Text_Change;
    result := edit(*change, label, *copy, hint, lines, size, flags);
    if change.changed {
        // Only if it's another text: Dear ImGui compares before it writes.
        old := value.*;
        value.* = copy_string(view_of(copy.data, copy.count));
        if old.data free(old);
    }
    return result;
}

edit :: (change: *Text_Change, label: string, value: *[..] u8, hint: string, lines: bool, size: Vector2, flags: Imgui_Input_Text_Flags) -> bool {
    array_reserve(value, value.count + 1);
    value.data[value.count] = 0;
    mark := get_temporary_storage_mark();
    c_label := temp_c_string(label);
    c_hint := optional(hint);
    change.caller = *context;
    change.value = value;
    all_flags := bits(flags) | cast(s32) C.InputTextFlags_.CallbackResize;
    result: bool;
    if lines           result = C.InputTextMultiline(c_label, value.data, cast(u64) value.allocated, size, all_flags, on_text_change, change);
    else if c_hint     result = C.InputTextWithHint(c_label, c_hint, value.data, cast(u64) value.allocated, all_flags, on_text_change, change);
    else               result = C.InputText(c_label, value.data, cast(u64) value.allocated, all_flags, on_text_change, change);
    // An array in temporary storage, as a string's copy is, may have grown there, and keeps that. Other storage is given back.
    if !change.changed || value.allocator.proc != temp.proc set_temporary_storage_mark(mark);
    return result;
}

on_text_change :: (data: *C.InputTextCallbackData) -> s32 #c_call {
    if data.EventFlag != cast(s32) C.InputTextFlags_.CallbackResize return 0;
    change := cast(*Text_Change) data.UserData;
    push_context change.caller.* {
        count := cast(int) data.BufTextLen;
        if count + 1 > change.value.allocated {
            change.value.count = min(change.value.count, count);
            array_reserve(change.value, max(count + 1, change.value.allocated * 2));
        }
        change.value.count = count;
        change.changed = true;
        data.Buf = change.value.data;
        data.BufSize = cast(s32) change.value.allocated;
    }
    return 0;
}
