// Text in the editor: Noto Sans, built into libs/font, rasterized at the editor's scale, so labels are as sharp on a
// HiDPI screen as anywhere. The 8x8 bitmap font stays as a fallback (`ui.text_style = .BITMAP`), which draws
// exactly as editors did before. Both are pure Jai and give the same pixels on every platform: libs/font does all
// its geometry in integers.

Ui_Text_Style :: enum u8 {
    TRUETYPE;
    BITMAP;
}

// The TrueType size of a label, in logical pixels per em, and where its baseline sits below the label's top: so its
// capitals take the 8x8 font's place, 8 pixels down from the top.
UI_TEXT_SIZE :: 11.0;
UI_TEXT_BASELINE :: 8.0;

// The width of `text` as a label draws it, in logical pixels.
label_width :: (ui: *Ui, text: string) -> float64 {
    if ui.text_style == .BITMAP return cast(float64) text_width(text, text_scale(ui)) / ui.scale;
    ensure_glyphs(ui);
    return cast(float64) measure_text(*ui.glyphs.face, text, UI_TEXT_SIZE * ui.scale) / (64 * ui.scale);
}

// Draws `text` with the font of `glyphs`, its pen starting at `x` (1/64 physical pixel) on the baseline at row
// `baseline`, `size` pixels per em, blending `color` by each pixel's coverage.
draw_font_text :: (c: *Canvas, glyphs: *Font_Glyph_Cache, x: s64, baseline: int, text: string, size: float64, color: Color) {
    layout := layout_text(*glyphs.face, text, .{ size = size },, temp);
    for g: layout.glyphs {
        px, sub := split_position(x + g.x);
        _, image := cached_glyph(glyphs, g.glyph, layout.ppem64, sub);
        ox := px + image.left;
        oy := baseline - image.top;
        for row: 0..image.height - 1 for col : 0..image.width - 1 {
            a := image.pixels[row * image.stride + col];
            if a blend(c, ox + col, oy + row, color, cast(float64) a / 255);
        }
    }
}

#scope_file

ensure_glyphs :: (ui: *Ui) {
    if !ui.glyphs.face.data ui.glyphs = make_glyph_cache(font_noto_sans());
}

#scope_module

// The text procedures of ui.jai, for each style.
draw_label_text :: (ui: *Ui, x: float64, y: float64, text: string, color: Color) {
    if ui.text_style == .BITMAP {
        draw_text(ui.canvas, cast(int) floor(x * ui.scale + 0.5), cast(int) floor(y * ui.scale + 0.5), text, color, text_scale(ui));
        return;
    }
    ensure_glyphs(ui);
    pen := cast(s64) floor(x * ui.scale * 64 + 0.5);
    baseline := cast(int) floor((y + UI_TEXT_BASELINE) * ui.scale + 0.5);
    draw_font_text(ui.canvas, *ui.glyphs, pen, baseline, text, UI_TEXT_SIZE * ui.scale, color);
}

draw_label_text_centered :: (ui: *Ui, x: float64, y: float64, text: string, color: Color) {
    if ui.text_style == .BITMAP {
        ts := text_scale(ui);
        w := text_width(text, ts);
        draw_text(ui.canvas, cast(int) floor(x * ui.scale + 0.5) - w / 2, cast(int) floor(y * ui.scale + 0.5), text, color, ts);
        return;
    }
    ensure_glyphs(ui);
    w := measure_text(*ui.glyphs.face, text, UI_TEXT_SIZE * ui.scale);
    pen := cast(s64) floor(x * ui.scale * 64 + 0.5) - w / 2;
    baseline := cast(int) floor((y + UI_TEXT_BASELINE) * ui.scale + 0.5);
    draw_font_text(ui.canvas, *ui.glyphs, pen, baseline, text, UI_TEXT_SIZE * ui.scale, color);
}
