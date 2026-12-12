// What begins and ends: windows, child areas, menus, popups, tables, tabs, trees, and settings for a few widgets.
//
// Each comes in two forms. The first takes the content as a block, and can't be left open, not even by a `return`, `break` or `continue` inside it:
//
//     window("Tools", #code {
//         if button("Close") return;
//     });
//
// The second is a pair. The end belongs in a `defer`, and only if the begin said true. When it says false, there's nothing to end:
//
//     if begin_window("Tools") {
//         defer end_window();
//         ...
//     }
//
// Dear ImGui's own rule differs from one pair to the next, and isn't needed here.

// ---- Windows ------------------------------------------------------------------------------------------------------------------------------------------

// A window. The content runs only while the window isn't collapsed or hidden.
//
// - name: the title, and what the window is known by. What follows "##" isn't shown, and with "###", only that part is what it's known by: "Frame 12###stats".
// - open: gives the window a close button, which sets this to false. The window isn't shown while it's false.
window :: (name: string, body: Code, open: *bool = null, flags: Imgui_Window_Flags = 0) #expand {
    visible := begin_window(name, open, flags);
    defer if visible end_window();
    if visible #insert body;
}

// Begins a window. See [window]. False if there's nothing to see of it, and then there's nothing to end.
begin_window :: (name: string, open: *bool = null, flags: Imgui_Window_Flags = 0) -> bool {
    if open && !open.* {
        C.imgui_shim_skip_window();
        return false;
    }
    auto_release_temp();
    visible := C.Begin(temp_c_string(name), open, bits(flags));
    if !visible C.End();
    return visible;
}
end_window :: () { C.End(); }

// An area inside a window, with its own scrolling.
//
// - size: 0 takes what's left of the window, and a negative number leaves that much.
child :: (name: string, body: Code, size := Vector2.{}, flags: Imgui_Child_Flags = 0, window_flags: Imgui_Window_Flags = 0) #expand {
    visible := begin_child(name, size, flags, window_flags);
    defer if visible end_child();
    if visible #insert body;
}
begin_child :: (name: string, size := Vector2.{}, flags: Imgui_Child_Flags = 0, window_flags: Imgui_Window_Flags = 0) -> bool {
    auto_release_temp();
    visible := C.BeginChild(temp_c_string(name), size, bits(flags), bits(window_flags));
    if !visible C.EndChild();
    return visible;
}
end_child :: () { C.EndChild(); }

// Where the next window goes. `pivot` says which point of it: (0.5, 0.5) is its middle.
set_next_window_position :: (position: Vector2, condition := Imgui_Condition.ALWAYS, pivot := Vector2.{}) { C.SetNextWindowPos(position, cast(s32) condition, pivot); }
// How large the next window is. 0 in a direction fits the content.
set_next_window_size :: (size: Vector2, condition := Imgui_Condition.ALWAYS) { C.SetNextWindowSize(size, cast(s32) condition); }
// How small and large the next window can be made. -1 in a direction leaves it as it is.
set_next_window_size_limits :: (smallest: Vector2, largest: Vector2) { C.SetNextWindowSizeConstraints(smallest, largest, null, null); }
set_next_window_collapsed :: (collapsed: bool, condition := Imgui_Condition.ALWAYS) { C.SetNextWindowCollapsed(collapsed, cast(s32) condition); }
// Brings the next window to the front.
set_next_window_focus :: () { C.SetNextWindowFocus(); }
// How opaque the next window's background is, from 0 to 1.
set_next_window_opacity :: (opacity: float) { C.SetNextWindowBgAlpha(opacity); }

// The upper left corner of the window that's being made, where the mouse's position counts from.
window_position :: () -> Vector2 { return C.GetWindowPos(); } @UseResult
window_size :: () -> Vector2 { return C.GetWindowSize(); } @UseResult
// How much room is left from here to the window's right and lower edge.
available_space :: () -> Vector2 { return C.GetContentRegionAvail(); } @UseResult
is_window_focused :: (flags: Imgui_Focused_Flags = 0) -> bool { return C.IsWindowFocused(bits(flags)); } @UseResult
is_window_hovered :: (flags: Imgui_Hovered_Flags = 0) -> bool { return C.IsWindowHovered(bits(flags)); } @UseResult
// Whether the window wasn't there in the last frame.
is_window_appearing :: () -> bool { return C.IsWindowAppearing(); } @UseResult

// How far the window is scrolled, and how far it can be.
window_scroll :: () -> position: Vector2, largest: Vector2 { return .{ C.GetScrollX(), C.GetScrollY() }, .{ C.GetScrollMaxX(), C.GetScrollMaxY() }; } @UseResult
set_window_scroll :: (position: Vector2) { C.SetScrollX(position.x); C.SetScrollY(position.y); }
// Scrolls so that this place can be seen: at the top with 0, in the middle with 0.5, at the bottom with 1.
scroll_here :: (ratio: float = 0.5) { C.SetScrollHereY(ratio); }

// A place that windows can be docked to, with `docking = true` in [Imgui_Options]. `name` is what it's known by. Returns the number for [set_next_window_dock].
dock_space :: (name: string, size := Vector2.{}, flags: Imgui_Dock_Node_Flags = 0) -> u32 {
    auto_release_temp();
    return C.DockSpace(C.GetID(temp_c_string(name)), size, bits(flags), null);
}
// The same, over the whole area, below all windows. Call it before the windows.
dock_space_everywhere :: (flags: Imgui_Dock_Node_Flags = 0) -> u32 { return C.DockSpaceOverViewport(0, null, bits(flags), null); }
set_next_window_dock :: (dock: u32, condition := Imgui_Condition.FIRST_USE_EVER) { C.SetNextWindowDockID(dock, cast(s32) condition); }
is_window_docked :: () -> bool { return C.IsWindowDocked(); } @UseResult

// ---- Menus and popups ---------------------------------------------------------------------------------------------------------------------------------

// The menu bar of a window, which needs the flag `.MENU_BAR`.
menu_bar :: (body: Code) #expand {
    visible := begin_menu_bar();
    defer if visible end_menu_bar();
    if visible #insert body;
}
begin_menu_bar :: () -> bool { return C.BeginMenuBar(); }
end_menu_bar :: () { C.EndMenuBar(); }

// The menu bar at the top of everything.
main_menu_bar :: (body: Code) #expand {
    visible := begin_main_menu_bar();
    defer if visible end_main_menu_bar();
    if visible #insert body;
}
begin_main_menu_bar :: () -> bool { return C.BeginMainMenuBar(); }
end_main_menu_bar :: () { C.EndMainMenuBar(); }

// A menu in a menu bar, popup or other menu, with [menu_item]s.
menu :: (label: string, body: Code, enabled := true) #expand {
    visible := begin_menu(label, enabled);
    defer if visible end_menu();
    if visible #insert body;
}
begin_menu :: (label: string, enabled := true) -> bool {
    auto_release_temp();
    return C.BeginMenu(temp_c_string(label), enabled);
}
end_menu :: () { C.EndMenu(); }

// What [open_popup] opened. It closes itself when something else is clicked.
popup :: (name: string, body: Code, flags: Imgui_Window_Flags = 0) #expand {
    visible := begin_popup(name, flags);
    defer if visible end_popup();
    if visible #insert body;
}
begin_popup :: (name: string, flags: Imgui_Window_Flags = 0) -> bool {
    auto_release_temp();
    return C.BeginPopup(temp_c_string(name), bits(flags));
}
end_popup :: () { C.EndPopup(); }

// The same, but nothing else can be used while it's open. `open` gives it a close button.
modal :: (name: string, body: Code, open: *bool = null, flags: Imgui_Window_Flags = 0) #expand {
    visible := begin_modal(name, open, flags);
    defer if visible end_popup();
    if visible #insert body;
}
// Begins a modal. [end_popup] ends it.
begin_modal :: (name: string, open: *bool = null, flags: Imgui_Window_Flags = 0) -> bool {
    auto_release_temp();
    return C.BeginPopupModal(temp_c_string(name), open, bits(flags));
}

// A popup for a right click on the last widget. `name` is needed if that has none, as a text.
context_menu :: (body: Code, name := "", flags := Imgui_Popup_Flags.MOUSE_BUTTON_RIGHT) #expand {
    visible := begin_context_menu(name, flags);
    defer if visible end_popup();
    if visible #insert body;
}
// Begins a context menu. [end_popup] ends it.
begin_context_menu :: (name := "", flags := Imgui_Popup_Flags.MOUSE_BUTTON_RIGHT) -> bool {
    auto_release_temp();
    return C.BeginPopupContextItem(optional(name), bits(flags));
}

// Opens the popup or modal of this name, which must be made at the same level: in the same window, [with_id] and tree.
open_popup :: (name: string, flags: Imgui_Popup_Flags = 0) {
    auto_release_temp();
    C.OpenPopup(temp_c_string(name), bits(flags));
}
// Closes the popup that's being made.
close_popup :: () { C.CloseCurrentPopup(); }
is_popup_open :: (name: string, flags: Imgui_Popup_Flags = 0) -> bool {
    auto_release_temp();
    return C.IsPopupOpen(temp_c_string(name), bits(flags));
} @UseResult

// A box by the mouse pointer, with any widgets that only show something.
tooltip :: (body: Code) #expand {
    visible := begin_tooltip();
    defer if visible end_tooltip();
    if visible #insert body;
}
// Text by the mouse pointer while it's on the last widget.
tooltip :: (format: string, args: ..Any) {
    if !C.IsItemHovered(cast(s32) C.HoveredFlags_.ForTooltip) return;
    if !C.BeginTooltip() return;
    text(format, ..args);
    C.EndTooltip();
}
begin_tooltip :: () -> bool { return C.BeginTooltip(); }
end_tooltip :: () { C.EndTooltip(); }

// ---- Tables -------------------------------------------------------------------------------------------------------------------------------------------

// A table. Give it its columns with [table_column], if they should have names or widths, then rows with [table_next_column] or [table_row].
//
// - size: with scrolling on, the table's own size. A height of 0 takes what's left.
// - inner_width: with `.SCROLL_X`, how wide the content is.
//
// ```jai,ignore
// table("files", 2, #code {
//     table_column("Name");
//     table_column("Size", .WIDTH_FIXED);
//     table_headers();
//     for files {
//         table_next_column(); text(it.name);
//         table_next_column(); text("%", it.size);
//     }
// }, .ROW_BG | .BORDERS);
// ```
table :: (name: string, columns: int, body: Code, flags: Imgui_Table_Flags = 0, size := Vector2.{}, inner_width: float = 0) #expand {
    visible := begin_table(name, columns, flags, size, inner_width);
    defer if visible end_table();
    if visible #insert body;
}
begin_table :: (name: string, columns: int, flags: Imgui_Table_Flags = 0, size := Vector2.{}, inner_width: float = 0) -> bool {
    auto_release_temp();
    return C.BeginTable(temp_c_string(name), cast(s32) columns, bits(flags), size, inner_width);
}
end_table :: () { C.EndTable(); }

// Describes the next column, before the first row. `width` is in units with `.WIDTH_FIXED`, or a weight with `.WIDTH_STRETCH`. `id` is for [Imgui_Table_Sort].
table_column :: (label: string, flags: Imgui_Table_Column_Flags = 0, width: float = 0, id: u32 = 0) {
    auto_release_temp();
    C.TableSetupColumn(temp_c_string(label), bits(flags), width, id);
}
// The first columns and rows that stay when the table scrolls. Before the first row.
table_freeze :: (columns: int, rows: int) { C.TableSetupScrollFreeze(cast(s32) columns, cast(s32) rows); }
// A row with the columns' names, which sort and resize when that's on.
table_headers :: () { C.TableHeadersRow(); }
// Goes to the first column of a new row. Not needed with [table_next_column].
table_row :: (flags: Imgui_Table_Row_Flags = 0, min_height: float = 0) { C.TableNextRow(bits(flags), min_height); }
// Goes to the next column, or the next row's first. False if it can't be seen, and then its content may be left out.
table_next_column :: () -> bool { return C.TableNextColumn(); }
// Goes to a column of this row, from 0. False if it can't be seen.
table_set_column :: (column: int) -> bool { return C.TableSetColumnIndex(cast(s32) column); }
// Colors a cell or row. `column` is -1 for the one that's being made.
table_background :: (part: Imgui_Table_Background, color: Vector4, column := -1) { C.TableSetBgColor(cast(s32) part, C.GetColorU32ImVec4(color), cast(s32) column); }

// How the user sorted a table with `.SORTABLE`.
Imgui_Table_Sort :: struct {
    changed: bool;                      // Since the last call. Sort the rows then. True in the first frame.
    column: int;                        // From 0, in the order of the [table_column] calls. -1 if it isn't sorted.
    id: u32;                            // As given to [table_column].
    direction: Imgui_Sort_Direction;
}
// The column to sort by. After the columns are described and before the first row.
table_sort :: () -> Imgui_Table_Sort {
    sort: Imgui_Table_Sort;
    sort.column = -1;
    specs := C.TableGetSortSpecs();
    if !specs return sort;
    sort.changed = specs.SpecsDirty;
    specs.SpecsDirty = false;
    if specs.SpecsCount > 0 {
        sort.column = specs.Specs[0].ColumnIndex;
        sort.id = specs.Specs[0].ColumnUserID;
        sort.direction = cast(Imgui_Sort_Direction) specs.Specs[0].SortDirection;
    }
    return sort;
} @UseResult

// ---- Trees and tabs -----------------------------------------------------------------------------------------------------------------------------------

// A line that opens and closes what's under it.
tree_node :: (label: string, body: Code, flags: Imgui_Tree_Node_Flags = 0) #expand {
    visible := begin_tree_node(label, flags);
    defer if visible end_tree_node();
    if visible #insert body;
}
// Not with `.NO_TREE_PUSH_ON_OPEN`, after which there's nothing to end.
begin_tree_node :: (label: string, flags: Imgui_Tree_Node_Flags = 0) -> bool {
    auto_release_temp();
    return C.TreeNodeEx(temp_c_string(label), bits(flags));
}
end_tree_node :: () { C.TreePop(); }
// Opens or closes the next tree node or header.
set_next_item_open :: (open: bool, condition := Imgui_Condition.ONCE) { C.SetNextItemOpen(open, cast(s32) condition); }

// A heading that opens and closes what follows: `if collapsing_header("Details") { ... }`. There's nothing to end. `open` gives it a close button.
collapsing_header :: (label: string, flags: Imgui_Tree_Node_Flags = 0, open: *bool = null) -> bool {
    auto_release_temp();
    if open return C.CollapsingHeaderBoolPtr(temp_c_string(label), open, bits(flags));
    return C.CollapsingHeader(temp_c_string(label), bits(flags));
}

// A row of [tab_item]s.
tab_bar :: (name: string, body: Code, flags: Imgui_Tab_Bar_Flags = 0) #expand {
    visible := begin_tab_bar(name, flags);
    defer if visible end_tab_bar();
    if visible #insert body;
}
begin_tab_bar :: (name: string, flags: Imgui_Tab_Bar_Flags = 0) -> bool {
    auto_release_temp();
    return C.BeginTabBar(temp_c_string(name), bits(flags));
}
end_tab_bar :: () { C.EndTabBar(); }

// A tab and what's on its page. `open` gives it a close button.
tab_item :: (label: string, body: Code, open: *bool = null, flags: Imgui_Tab_Item_Flags = 0) #expand {
    visible := begin_tab_item(label, open, flags);
    defer if visible end_tab_item();
    if visible #insert body;
}
begin_tab_item :: (label: string, open: *bool = null, flags: Imgui_Tab_Item_Flags = 0) -> bool {
    auto_release_temp();
    return C.BeginTabItem(temp_c_string(label), open, bits(flags));
}
end_tab_item :: () { C.EndTabItem(); }

// ---- Lists --------------------------------------------------------------------------------------------------------------------------------------------

// A choice that shows `preview` and opens to the content, [selectable]s as a rule. For an enum or an array of texts, there's [combo].
combo_box :: (label: string, preview: string, body: Code, flags: Imgui_Combo_Flags = 0) #expand {
    visible := begin_combo_box(label, preview, flags);
    defer if visible end_combo_box();
    if visible #insert body;
}
begin_combo_box :: (label: string, preview: string, flags: Imgui_Combo_Flags = 0) -> bool {
    auto_release_temp();
    return C.BeginCombo(temp_c_string(label), temp_c_string(preview), bits(flags));
}
end_combo_box :: () { C.EndCombo(); }

// A framed area that scrolls, for [selectable]s. For an array of texts, there's [list_box].
list_area :: (label: string, body: Code, size := Vector2.{}) #expand {
    visible := begin_list_area(label, size);
    defer if visible end_list_area();
    if visible #insert body;
}
begin_list_area :: (label: string, size := Vector2.{}) -> bool {
    auto_release_temp();
    return C.BeginListBox(temp_c_string(label), size);
}
end_list_area :: () { C.EndListBox(); }

// The rows of a long list that can be seen, for `for`. They must all have the same height. The others aren't made, but the scrollbar knows of them.
//
// ```jai,ignore
// for visible_rows(1_000_000) text("Row %", it);
// ```
//
// The `for` needs a plain `#import "dear-imgui";`. With `break`, what follows comes after the last row that was made, or after all of them if `height` is given.
visible_rows :: (count: int, height: float = -1) -> Imgui_Visible_Rows {
    return .{ count, height };
}
Imgui_Visible_Rows :: struct { count: int; height: float; }

for_expansion :: (rows: Imgui_Visible_Rows, body: Code, flags: For_Flags) #expand {
    #assert flags == 0 "dear-imgui: visible_rows goes forward, by value";
    clipper: Visible_Rows_State;
    begin_visible_rows(*clipper, rows);
    defer end_visible_rows(*clipper);
    while next_visible_row(*clipper) {
        `it := clipper.row;
        `it_index := clipper.row;
        #insert body;
    }
}

// ---- Settings for a few widgets -----------------------------------------------------------------------------------------------------------------------

// Keeps widgets with the same label apart, as in a loop: a number, a text or a pointer that's different for each.
//
// ```jai,ignore
// for * tracks with_id(it, #code { slider("Gain", *it.gain, 0, 1); });
// ```
with_id :: (id: $T, body: Code) #expand {
    push_id(id);
    defer pop_id();
    #insert body;
}
push_id :: (id: int) { number := id; C.PushIDStr(cast(*u8) *number, cast(*u8) (*number + 1)); }
push_id :: (id: string) { C.PushIDStr(id.data, id.data + id.count); }
push_id :: (id: *void) { C.PushIDPtr(id); }
pop_id :: () { C.PopID(); }

// Grays out widgets and stops them from being used, if `condition`.
disabled_if :: (condition: bool, body: Code) #expand {
    begin_disabled(condition);
    defer end_disabled();
    #insert body;
}
begin_disabled :: (condition := true) { C.BeginDisabled(condition); }
end_disabled :: () { C.EndDisabled(); }

// Widgets that count as one for [same_line], [is_item_hovered] and such.
group :: (body: Code) #expand {
    begin_group();
    defer end_group();
    #insert body;
}
begin_group :: () { C.BeginGroup(); }
end_group :: () { C.EndGroup(); }

// Another font, another size of text, or both. `.{}` keeps the font, and 0 the size. The size is before [set_scale].
with_font :: (font: Imgui_Font, size: float, body: Code) #expand {
    push_font(font, size);
    defer pop_font();
    #insert body;
}
push_font :: (font: Imgui_Font, size: float = 0) { C.PushFontFloat(font.raw, size); }
pop_font :: () { C.PopFont(); }

// Another color for one part of the interface.
with_style_color :: (part: Imgui_Color, color: Vector4, body: Code) #expand {
    push_style_color(part, color);
    defer pop_style_color();
    #insert body;
}
push_style_color :: (part: Imgui_Color, color: Vector4) { C.PushStyleColorImVec4(cast(s32) part, color); }
pop_style_color :: (count := 1) { C.PopStyleColor(cast(s32) count); }

// Another number for the style: one number or a Vector2, as the comments on [Imgui_Style_Var] say.
with_style_var :: (variable: Imgui_Style_Var, value: $T, body: Code) #expand {
    push_style_var(variable, value);
    defer pop_style_var();
    #insert body;
}
push_style_var :: (variable: Imgui_Style_Var, value: float) { C.PushStyleVar(cast(s32) variable, value); }
push_style_var :: (variable: Imgui_Style_Var, value: Vector2) { C.PushStyleVarImVec2(cast(s32) variable, value); }
pop_style_var :: (count := 1) { C.PopStyleVar(cast(s32) count); }

// The width of sliders, fields and such. A negative number leaves that much to the right.
with_item_width :: (width: float, body: Code) #expand {
    push_item_width(width);
    defer pop_item_width();
    #insert body;
}
push_item_width :: (width: float) { C.PushItemWidth(width); }
pop_item_width :: () { C.PopItemWidth(); }

// Something for all the widgets in the block, such as `.BUTTON_REPEAT`.
with_item_flag :: (flag: Imgui_Item_Flags, body: Code, on := true) #expand {
    push_item_flag(flag, on);
    defer pop_item_flag();
    #insert body;
}
push_item_flag :: (flag: Imgui_Item_Flags, on := true) { C.PushItemFlag(bits(flag), on); }
pop_item_flag :: () { C.PopItemFlag(); }

#scope_module

// A flag set's bits as the C API wants them.
bits :: (flags: $T) -> s32 #expand { return cast,trunc(s32) cast(u32) flags; }

// Macros of this module use these in the program's code, so they're reached through procedures.
Visible_Rows_State :: struct { clipper: C.ListClipper; row: int; started: bool; }

begin_visible_rows :: (s: *Visible_Rows_State, rows: Imgui_Visible_Rows) {
    C.ListClipper_Begin(*s.clipper, cast(s32) rows.count, rows.height);
}
next_visible_row :: (s: *Visible_Rows_State) -> bool {
    s.row += 1;
    while !s.started || s.row >= s.clipper.DisplayEnd {
        s.started = true;
        if !C.ListClipper_Step(*s.clipper) return false;
        s.row = s.clipper.DisplayStart;
    }
    return true;
}
end_visible_rows :: (s: *Visible_Rows_State) {
    // Left with `break` before a row was measured, Dear ImGui would go to the list's end with a height of -1 for each row: upwards. Without a known number of rows it stays.
    if s.clipper.ItemsHeight <= 0 s.clipper.ItemsCount = S32_MAX;
    C.ListClipper_End(*s.clipper);
}
