// Regenerates c/module.jai, the raw C API, and enums.jai, the public enums, from vendor/include/imgui_shim.h. Maintainers only; consumers never run this:
//   jaic tools/generate.jai -interp
// Needs a C compiler and llvm-nm on PATH, and a built lib/<host>/ (see tools/build_libs.jai), which also puts dear_bindings' header in vendor/include/.
#import "Basic";
#import "File";
#import "String";
#import "Bindings_Generator";
Translate :: #import,dir "../../../tools/translate";   // the forms the official Jai compiler rejects, such as offset_of in the layout checks

main :: () {
    set_working_directory(tprint("%..", #filepath));
    o: Generate_Bindings_Options;
    #if OS == .WINDOWS archive := "lib/windows-x64/dear-imgui";
    else #if OS == .LINUX && CPU == .X64 archive := "lib/linux-x64/libdear-imgui";
    else #if OS == .LINUX archive := "lib/linux-arm64/libdear-imgui";
    else #if CPU == .ARM64 archive := "lib/macos-arm64/libdear-imgui";
    else archive := "lib/macos-x64/libdear-imgui";
    // The name carries a path on purpose: a bare name would also match a system library of the same name.
    array_add(*o.libraries, .{ filename = archive, identifier = "imgui_lib" });
    o.generate_library_declarations = false; // link.jai picks the archive for each platform
    array_add(*o.include_paths, "vendor/include");
    array_add(*o.source_files, "vendor/include/imgui_shim.h");
    array_add(*o.strip_prefixes, "ImGui_");
    array_add(*o.strip_prefixes, "ImGui");
    o.footer = "#scope_file\n#load \"link.jai\";\n";
    raw := Translate.raw_output();
    if !generate_bindings(o, raw) exit(1);

    text, ok := read_entire_file(raw);
    if !ok stop("cannot read %", raw);
    // ImVec2 and ImVec4 become Math's types, which have the same layout. Their size and offset asserts stay, and check Math's types then.
    text = make_alias(text, "ImVec2_t", "Vector2");
    text = make_alias(text, "ImVec4_t", "Vector4");
    // The keys' enum has no name in C, where ImGuiKey is an int.
    if split(text, "anon_enum :: enum").count != 2 stop("expected one enum without a name");
    text = replace(text, "anon_enum :: enum", "Key_ :: enum");
    text = tprint("#import \"Math\";\n\n%", text);
    Translate.write_generated("c/module.jai", text);
    write_public_enums(text);
}

stop :: (format: string, args: ..Any) {
    print(format, ..args);
    print("\n");
    exit(1);
}

make_alias :: (text: string, name: string, other: string) -> string {
    start := find_index_from_left(text, tprint("%1 :: struct {", name));
    if start < 0 stop("no struct % in the output", name);
    end := find_index_from_left(text, "}\n", start);
    return tprint("%1%2 :: %3;%4", slice(text, 0, start), name, other, slice(text, end + 1, text.count - end - 1));
}

// ---- enums.jai ----------------------------------------------------------------------------------------------------

Public_Enum :: struct {
    c: string;           // as in c/module.jai
    jai: string;
    flags: bool;
    doc: string;
    left_out: string;    // members that only Dear ImGui itself uses, or that aren't values, separated by spaces
    prefix: string;      // only the members that begin with this, without it
}

ENUMS :: Public_Enum.[
    .{ "WindowFlags_", "Imgui_Window_Flags", true, "How a window looks and behaves: [window], [begin_window].", "ChildWindow Tooltip Popup Modal ChildMenu DockNodeHost", "" },
    .{ "ChildFlags_", "Imgui_Child_Flags", true, "For an area of its own inside a window: [child], [begin_child].", "", "" },
    .{ "ItemFlags_", "Imgui_Item_Flags", true, "For all the items in an [with_item_flag].", "", "" },
    .{ "InputTextFlags_", "Imgui_Input_Text_Flags", true, "For [input_text] and [input_number].", "CallbackCompletion CallbackHistory CallbackAlways CallbackCharFilter CallbackResize CallbackEdit", "" },
    .{ "TreeNodeFlags_", "Imgui_Tree_Node_Flags", true, "For [tree_node] and [collapsing_header].", "", "" },
    .{ "PopupFlags_", "Imgui_Popup_Flags", true, "Which mouse button opens a popup, and when.", "", "" },
    .{ "SelectableFlags_", "Imgui_Selectable_Flags", true, "For [selectable].", "", "" },
    .{ "ComboFlags_", "Imgui_Combo_Flags", true, "For [combo].", "HeightMask_", "" },
    .{ "TabBarFlags_", "Imgui_Tab_Bar_Flags", true, "For [tab_bar].", "", "" },
    .{ "TabItemFlags_", "Imgui_Tab_Item_Flags", true, "For [tab_item].", "", "" },
    .{ "FocusedFlags_", "Imgui_Focused_Flags", true, "For [is_window_focused].", "", "" },
    .{ "HoveredFlags_", "Imgui_Hovered_Flags", true, "For [is_item_hovered] and [is_window_hovered].", "", "" },
    .{ "DockNodeFlags_", "Imgui_Dock_Node_Flags", true, "For [dock_space].", "", "" },
    .{ "DragDropFlags_", "Imgui_Drag_Drop_Flags", true, "For [drag_source].", "", "" },
    .{ "ImGuiDir", "Imgui_Direction", false, "One of four directions.", "COUNT", "" },
    .{ "ImGuiSortDirection", "Imgui_Sort_Direction", false, "How a table's column is sorted: [table_sort].", "", "" },
    .{ "Key_", "Imgui_Key", false, "A key, mouse button or gamepad button, by where it is on a US keyboard.", "ReservedForModCtrl ReservedForModShift ReservedForModAlt ReservedForModSuper NamedKey_BEGIN NamedKey_END NamedKey_COUNT Keys_BEGIN Keys_END", "ImGuiKey_" },
    .{ "Key_", "Imgui_Modifiers", true, "Keys that are held while another is pressed: [shortcut]. On macOS, `.CTRL` is the Cmd key and `.SUPER` the Ctrl key.", "None Mask_", "ImGuiMod_" },
    .{ "InputFlags_", "Imgui_Input_Flags", true, "For [shortcut].", "", "" },
    .{ "ConfigFlags_", "Imgui_Config_Flags", true, "Dear ImGui's features that a program turns on: [enable_feature].", "", "" },
    .{ "Col_", "Imgui_Color", false, "The parts of the interface that have a color: [with_style_color], [set_style_color].", "COUNT", "" },
    .{ "StyleVar_", "Imgui_Style_Var", false, "The sizes and other numbers of the style: [with_style_var].", "COUNT", "" },
    .{ "ButtonFlags_", "Imgui_Button_Flags", true, "For [invisible_button].", "MouseButtonMask_", "" },
    .{ "ColorEditFlags_", "Imgui_Color_Edit_Flags", true, "For [color_edit] and [color_picker].", "DefaultOptions_ AlphaMask_ DisplayMask_ DataTypeMask_ PickerMask_ InputMask_", "" },
    .{ "SliderFlags_", "Imgui_Slider_Flags", true, "For [slider] and [drag].", "InvalidMask_", "" },
    .{ "MouseButton_", "Imgui_Mouse_Button", false, "A mouse button.", "COUNT", "" },
    .{ "MouseCursor_", "Imgui_Mouse_Cursor", false, "The shape that the mouse pointer should have: [mouse_cursor].", "COUNT", "" },
    .{ "ImGuiMouseSource", "Imgui_Mouse_Source", false, "What moves the mouse pointer.", "COUNT", "" },
    .{ "Cond_", "Imgui_Condition", false, "When a setting applies.", "", "" },
    .{ "TableFlags_", "Imgui_Table_Flags", true, "For [table].", "SizingMask_", "" },
    .{ "TableColumnFlags_", "Imgui_Table_Column_Flags", true, "For [table_column].", "WidthMask_ IndentMask_ StatusMask_ NoDirectResize_", "" },
    .{ "TableRowFlags_", "Imgui_Table_Row_Flags", true, "For [table_row].", "", "" },
    .{ "TableBgTarget_", "Imgui_Table_Background", false, "Which part of a table [table_background] colors.", "", "" },
    .{ "ImDrawFlags_", "Imgui_Draw_Flags", true, "How [draw_rect] and the others draw.", "RoundMask_ RoundDefault_ StrokePosMask_ InvalidMask_", "" },
];

write_public_enums :: (generated: string) {
    lines := split(generated, "\n");
    out: String_Builder;
    append(*out, "// Generated by tools/generate.jai from vendor/include/dcimgui_nodefaultargfunctions.h, whose comments these are. Don't edit.\n");
    for e: ENUMS {
        left_out := split(e.left_out, " ");
        print_to_builder(*out, "\n// %\n% :: % {\n", e.doc, e.jai, ifx e.flags then "enum_flags u32" else "enum s32");
        inside := false;
        count := 0;
        for line: lines {
            if !inside {
                if begins_with(line, tprint("%1 :: enum ", e.c)) inside = true;
                continue;
            }
            if begins_with(line, "}") break;
            found, name, rest := split_from_left(trim(line), " :: cast(");
            if !found continue; // the same member again under its C name, or the rest of a comment
            // `u32) (4); // comment`
            at := find_index_from_left(rest, ") (");
            end := find_index_from_left(rest, ");", at + 3);
            if at < 0 || end < 0 stop("% %: %", e.c, name, line);
            if e.prefix {
                if !begins_with(name, e.prefix) continue;
                name = slice(name, e.prefix.count, name.count - e.prefix.count);
            }
            if array_find(left_out, name) || ends_with(name, "_") continue;
            value := slice(rest, at + 3, end - at - 3);
            comment := trim(slice(rest, end + 2, rest.count - end - 2));
            comment = replace(replace(comment, "[", "("), "]", ")");      // [Internal] isn't a link
            public := upper_snake(name);
            if e.flags && public == "NONE" continue;  // 0
            print_to_builder(*out, "    % :: %;%\n", public, value, ifx comment then tprint(" %", comment) else "");
            count += 1;
        }
        if !count stop("no members found for %", e.c);
        append(*out, "}\n");
    }
    if !write_entire_file("enums.jai", builder_to_string(*out)) stop("cannot write enums.jai");
    print("wrote enums.jai\n");
}

// NoTitleBar -> NO_TITLE_BAR, ResizeNESW -> RESIZE_NESW, DisplayRGB -> DISPLAY_RGB, F1 -> F1, Keypad0 -> KEYPAD_0, _0 -> DIGIT_0.
upper_snake :: (name: string) -> string {
    is_upper :: (c: u8) -> bool { return c >= #char "A" && c <= #char "Z"; }
    is_lower :: (c: u8) -> bool { return c >= #char "a" && c <= #char "z"; }
    out: String_Builder;
    text := name;
    while text.count && text[0] == #char "_" text = slice(text, 1, text.count - 1);
    if is_digit(text[0]) append(*out, "DIGIT_");
    for c, i: text {
        if i > 0 && is_upper(c) {
            before := text[i - 1];
            after := ifx i + 1 < text.count then text[i + 1] else 0;
            if is_lower(before) || (is_digit(before) && is_lower(after)) || (is_upper(before) && is_lower(after)) append(*out, "_");
        }
        if i > 0 && is_digit(c) && is_lower(text[i - 1]) append(*out, "_");
        append(*out, ifx is_lower(c) then c - 32 else c);
    }
    return builder_to_string(*out);
}
