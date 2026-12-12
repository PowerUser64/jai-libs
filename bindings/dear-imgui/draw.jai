// Drawing of your own. Positions are in the unit of the mouse, from the upper left corner of the whole area: [cursor_position], [window_position] and [item_rect] give some.
// Colors are red, green, blue and alpha, from 0 to 1.

// A layer to draw on, valid in this frame.
Imgui_Draw_List :: struct {
    raw: *C.ImDrawList;
}

// The window's own: over its background, and below the widgets that come later.
window_draw_list :: () -> Imgui_Draw_List { return .{ C.GetWindowDrawList() }; } @UseResult
// Below all windows.
background_draw_list :: () -> Imgui_Draw_List { return .{ C.GetBackgroundDrawList(null) }; } @UseResult
// Above all windows.
foreground_draw_list :: () -> Imgui_Draw_List { return .{ C.GetForegroundDrawList(null) }; } @UseResult

// A line, with `thickness` evenly on both sides of it. For one that's exactly one pixel wide, its ends are the middles of pixels: 10.5, not 10.
draw_line :: (list: Imgui_Draw_List, a: Vector2, b: Vector2, color: Vector4, thickness: float = 1, flags: Imgui_Draw_Flags = 0) { C.ImDrawList_AddLine(list.raw, a, b, packed(color), thickness, bits(flags)); }
// The edge of a rectangle, inside of it.
draw_rect :: (list: Imgui_Draw_List, low: Vector2, high: Vector2, color: Vector4, rounding: float = 0, thickness: float = 1, flags: Imgui_Draw_Flags = 0) { C.ImDrawList_AddRect(list.raw, low, high, packed(color), rounding, thickness, bits(flags)); }
draw_rect_filled :: (list: Imgui_Draw_List, low: Vector2, high: Vector2, color: Vector4, rounding: float = 0, flags: Imgui_Draw_Flags = 0) { C.ImDrawList_AddRectFilled(list.raw, low, high, packed(color), rounding, bits(flags)); }
// A rectangle that goes from one color to another, with one for each corner.
draw_rect_shaded :: (list: Imgui_Draw_List, low: Vector2, high: Vector2, upper_left: Vector4, upper_right: Vector4, lower_right: Vector4, lower_left: Vector4) { C.ImDrawList_AddRectFilledMultiColor(list.raw, low, high, packed(upper_left), packed(upper_right), packed(lower_right), packed(lower_left)); }
draw_circle :: (list: Imgui_Draw_List, center: Vector2, radius: float, color: Vector4, thickness: float = 1, segments := 0, flags: Imgui_Draw_Flags = 0) { C.ImDrawList_AddCircle(list.raw, center, radius, packed(color), cast(s32) segments, thickness, bits(flags)); }
draw_circle_filled :: (list: Imgui_Draw_List, center: Vector2, radius: float, color: Vector4, segments := 0) { C.ImDrawList_AddCircleFilled(list.raw, center, radius, packed(color), cast(s32) segments); }
draw_triangle :: (list: Imgui_Draw_List, a: Vector2, b: Vector2, c: Vector2, color: Vector4, thickness: float = 1, flags: Imgui_Draw_Flags = 0) { C.ImDrawList_AddTriangle(list.raw, a, b, c, packed(color), thickness, bits(flags)); }
draw_triangle_filled :: (list: Imgui_Draw_List, a: Vector2, b: Vector2, c: Vector2, color: Vector4) { C.ImDrawList_AddTriangleFilled(list.raw, a, b, c, packed(color)); }
// Lines from point to point, and back to the first with `.CLOSED`.
draw_lines :: (list: Imgui_Draw_List, points: [] Vector2, color: Vector4, thickness: float = 1, flags: Imgui_Draw_Flags = 0) { C.ImDrawList_AddPolyline(list.raw, points.data, cast(s32) points.count, packed(color), thickness, bits(flags)); }
// A filled shape, whose points go around it clockwise. Faster with `convex`, if it has no dents.
draw_polygon_filled :: (list: Imgui_Draw_List, points: [] Vector2, color: Vector4, convex := false) {
    if convex C.ImDrawList_AddConvexPolyFilled(list.raw, points.data, cast(s32) points.count, packed(color), 0);
    else C.ImDrawList_AddConcavePolyFilled(list.raw, points.data, cast(s32) points.count, packed(color));
}
// A curve from `a` to `d`, drawn towards `b` and `c`.
draw_bezier :: (list: Imgui_Draw_List, a: Vector2, b: Vector2, c: Vector2, d: Vector2, color: Vector4, thickness: float = 1, segments := 0, flags: Imgui_Draw_Flags = 0) { C.ImDrawList_AddBezierCubic(list.raw, a, b, c, d, packed(color), thickness, cast(s32) segments, bits(flags)); }
// Text, whose upper left corner is at `position`, as it is: format it with `tprint`. `font` and `size` are the current ones if they're left out.
draw_text :: (list: Imgui_Draw_List, position: Vector2, color: Vector4, value: string, font := Imgui_Font.{}, size: float = 0, wrap_width: float = 0) {
    C.ImDrawList_AddTextImFontPtr(list.raw, font.raw, size, position, packed(color), value.data, value.data + value.count, wrap_width, null);
}
draw_image :: (list: Imgui_Draw_List, texture: Imgui_Texture, low: Vector2, high: Vector2, uv0 := Vector2.{ 0, 0 }, uv1 := Vector2.{ 1, 1 }, tint := Vector4.{ 1, 1, 1, 1 }, rounding: float = 0) {
    if rounding > 0 C.ImDrawList_AddImageRounded(list.raw, texture_ref(texture), low, high, uv0, uv1, packed(tint), rounding, 0);
    else C.ImDrawList_AddImage(list.raw, texture_ref(texture), low, high, uv0, uv1, packed(tint));
}

// Shows only what's inside a rectangle of what the block draws, with widgets or on the window's draw list.
with_clip_rect :: (low: Vector2, high: Vector2, body: Code) #expand {
    push_clip_rect(low, high);
    defer pop_clip_rect();
    #insert body;
}
push_clip_rect :: (low: Vector2, high: Vector2) { C.PushClipRect(low, high, true); }
pop_clip_rect :: () { C.PopClipRect(); }

// A color from a number such as 0xFF8000, red, green and blue from the left.
color_from_hex :: (rgb: u32, alpha: float = 1) -> Vector4 {
    return .{ cast(float) ((rgb >> 16) & 0xFF) / 255, cast(float) ((rgb >> 8) & 0xFF) / 255, cast(float) (rgb & 0xFF) / 255, alpha };
} @UseResult
// A color from its hue, saturation and value, all from 0 to 1.
color_from_hsv :: (hue: float, saturation: float, value: float, alpha: float = 1) -> Vector4 {
    result: Vector4;
    result.w = alpha;
    C.ColorConvertHSVtoRGB(hue, saturation, value, *result.x, *result.y, *result.z);
    return result;
} @UseResult

#scope_module

// As Dear ImGui's vertices have it. Doesn't take the style's alpha into account, which is for widgets.
packed :: (color: Vector4) -> u32 { return C.ColorConvertFloat4ToU32(color); }
