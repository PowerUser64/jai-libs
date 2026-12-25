// Images for a plugin's own artwork: PNG or QOI files decoded in pure Jai, drawn scaled with alpha, a nine-slice panel
// that keeps its corners, and frames of a filmstrip (a knob's look at each position, as KnobMan and most plugin art
// export them). Drawing uses integer arithmetic and IEEE-rounded division only, so it gives the same pixels on every
// platform, like the rest of the renderer.

// 0xAARRGGBB, each colour already multiplied by alpha (what the filters and blending need).
Image :: struct {
    width: int;
    height: int;
    pixels: [] u32;         // width * height, rows top to bottom, premultiplied
    density: float64 = 1;   // image pixels for each logical pixel: 2 for art made for a 200% screen
}

MAX_IMAGE_PIXELS :: 1 << 25;   // 32 Mpixels: 128 MB decoded. Larger files are refused before anything is allocated for them

Image_Filter :: enum u8 {
    BILINEAR;   // smooth, for scaling art by other than a whole number
    NEAREST;    // blocky, for pixel art and exact 1:1 drawing
}

// A PNG or QOI file (told apart by its first bytes) as an image, from `context.allocator`, or an error. `density` is
// how many of its pixels make a logical pixel: give 2 for art drawn at twice the editor's size, so that it's sharp at
// 200% and the right size at any scale. Release it with [free_image]. Usually called once, from an `editor` procedure
// on its first pass, with bytes built into the plugin:
//
// ```jai,ignore
// KNOB_PNG :: #run read_entire_file("art/knob.png");    // in the struct; #import "File" for it
// ...
// if !p.knob_art.pixels.data p.knob_art = load_image(cast([] u8) KNOB_PNG, density = 2);
// ```
load_image :: (bytes: [] u8, density: float64 = 1) -> Image, error: string {
    result: Image;
    error: string;
    if bytes.count >= 4 && bytes[0] == #char "q" && bytes[1] == #char "o" && bytes[2] == #char "i" && bytes[3] == #char "f" {
        result, error = decode_qoi_image(bytes);
    } else {
        result, error = decode_png(bytes);
    }
    if error return .{}, error;
    if is_number(density) { if density > 0 result.density = density; }     // a NaN's comparisons differ between compilers beside &&
    return result, "";
}

// Reads and decodes an image file, for `#run` in a plugin's struct, so the art is decoded when the plugin is built and
// is part of it: no file to ship with it, nothing to decode when an editor opens, and nothing to free. A file that
// isn't there, or isn't an image this reads, stops the build with the reason.
//
// ```jai,ignore
// KNOB_ART :: #run load_image_file(tprint("%art/knob.png", #filepath), density = 2);
// ...
// art := KNOB_ART;      // in `editor`: a copy of the constant, to point at
// image_knob(ui, "cutoff", *art, 48, x, y);
// ```
load_image_file :: (path: string, density: float64 = 1) -> Image {
    bytes, ok := read_entire_file(path);
    assert(ok, "audio-plugin: can't read the image %", path);
    result, error := load_image(cast([] u8) bytes, density);
    assert(!error, "audio-plugin: %: %", path, error);
    free(bytes);
    return result;
}

free_image :: (img: *Image) {
    array_free(img.pixels);
    img.* = .{};
}

// 0xAARRGGBB as it's usually written (not premultiplied) to what an Image holds.
premultiply :: (argb: u32) -> u32 {
    a := argb >> 24;
    if a == 255 return argb;
    r := (((argb >> 16) & 0xFF) * a + 127) / 255;
    g := (((argb >> 8) & 0xFF) * a + 127) / 255;
    b := ((argb & 0xFF) * a + 127) / 255;
    return (a << 24) | (r << 16) | (g << 8) | b;
}

// --- Drawing in physical pixels

// Draws the part of `image` from (sx, sy), sw by sh image pixels, into the canvas's rectangle from (x0, y0) to (x1, y1)
// (whole pixels, right and bottom not included), scaled to fit it, over what's there, within the canvas's clip. Each
// canvas pixel takes the image at its centre: with BILINEAR from the four nearest image pixels, never from outside the
// part, so frames side by side in one image don't bleed into each other.
draw_image :: (c: *Canvas, img: *Image, sx: int, sy: int, sw: int, sh: int, x0: int, y0: int, x1: int, y1: int, filter := Image_Filter.BILINEAR) {
    if !img.pixels.count return;
    // The part, within the img.
    ex := min(sx + sw, img.width);
    ey := min(sy + sh, img.height);
    sx = max(sx, 0);
    sy = max(sy, 0);
    sw = ex - sx;
    sh = ey - sy;
    dw := x1 - x0;
    dh := y1 - y0;
    if sw <= 0 || sh <= 0 || dw <= 0 || dh <= 0 return;
    vx0, vy0, vx1, vy1 := visible(c, x0, y0, x1, y1);
    for py: vy0..vy1 - 1 {
        v := (cast(float64) (py - y0) + 0.5) * sh / dh;         // in the part, 0 to sh
        row := c.pixels.data + py * c.width;
        if filter == .NEAREST {
            iy := sy + min(cast(int) floor(v), sh - 1);
            for px: vx0..vx1 - 1 {
                u := (cast(float64) (px - x0) + 0.5) * sw / dw;
                ix := sx + min(cast(int) floor(u), sw - 1);
                row[px] = over(row[px], img.pixels[iy * img.width + ix]);
            }
        } else {
            fy := clamp(v - 0.5, cast(float64) 0, cast(float64) (sh - 1));
            iy0 := cast(int) floor(fy);
            iy1 := min(iy0 + 1, sh - 1);
            wy := cast(u32) floor((fy - iy0) * 256 + 0.5);
            r0 := img.pixels.data + (sy + iy0) * img.width + sx;
            r1 := img.pixels.data + (sy + iy1) * img.width + sx;
            for px: vx0..vx1 - 1 {
                u := (cast(float64) (px - x0) + 0.5) * sw / dw;
                fx := clamp(u - 0.5, cast(float64) 0, cast(float64) (sw - 1));
                ix0 := cast(int) floor(fx);
                ix1 := min(ix0 + 1, sw - 1);
                wx := cast(u32) floor((fx - ix0) * 256 + 0.5);
                row[px] = over(row[px], bilinear(r0[ix0], r0[ix1], r1[ix0], r1[ix1], wx, wy));
            }
        }
    }
}

// --- Drawing in logical pixels, at the editor's scale

// `image` at its own size (its pixels over its density, in logical pixels), its top left at (x, y).
image :: (ui: *Ui, img: *Image, x: float64, y: float64, filter := Image_Filter.BILINEAR) {
    image_part(ui, img, 0, 0, img.width, img.height, x, y, img.width / img.density, img.height / img.density, filter);
}

// `image` scaled to w by h logical pixels.
image :: (ui: *Ui, img: *Image, x: float64, y: float64, w: float64, h: float64, filter := Image_Filter.BILINEAR) {
    image_part(ui, img, 0, 0, img.width, img.height, x, y, w, h, filter);
}

// The part of `image` from (sx, sy), sw by sh image pixels, scaled to w by h logical pixels at (x, y).
image_part :: (ui: *Ui, img: *Image, sx: int, sy: int, sw: int, sh: int, x: float64, y: float64, w: float64, h: float64, filter := Image_Filter.BILINEAR) {
    s := ui.scale;
    draw_image(ui.canvas, img, sx, sy, sw, sh, snap(x * s), snap(y * s), snap((x + w) * s), snap((y + h) * s), filter);
}

// A panel or button of any size from one image: its corners drawn at their own size, its edges stretched along one
// way and its middle both ways. `left`, `top`, `right` and `bottom` are the border's widths in image pixels. If the
// panel is smaller than its borders, they share what there is.
nine_slice :: (ui: *Ui, img: *Image, x: float64, y: float64, w: float64, h: float64, left: int, top: int, right: int, bottom: int, filter := Image_Filter.BILINEAR) {
    s := ui.scale;
    d := img.density;
    cuts :: (start: float64, length: float64, a: float64, b: float64, s: float64) -> [4] int {
        p0 := snap(start * s);
        p3 := snap((start + length) * s);
        p1 := snap((start + a) * s);
        p2 := snap((start + length - b) * s);
        if p1 > p2 {
            // Too small for both borders: they meet where their shares say.
            m := snap((start + length * a / max(a + b, 1.0e-9)) * s);
            p1, p2 = m, m;
        }
        return .[p0, max(p1, p0), min(p2, p3), p3];
    }
    xs := cuts(x, w, left / d, right / d, s);
    ys := cuts(y, h, top / d, bottom / d, s);
    sxs := int.[0, left, img.width - right, img.width];
    sys := int.[0, top, img.height - bottom, img.height];
    for j: 0..2 for i: 0..2 {
        draw_image(ui.canvas, img, sxs[i], sys[j], sxs[i + 1] - sxs[i], sys[j + 1] - sys[j], xs[i], ys[j], xs[i + 1], ys[j + 1], filter);
    }
}

// The size of a frame of a filmstrip of `frames` frames, in image pixels: a strip taller than it's wide has its frames
// one under another, a wider one side by side.
filmstrip_frame_size :: (img: *Image, frames: int) -> width: int, height: int {
    n := max(frames, 1);
    if img.height >= img.width return img.width, img.height / n;
    return img.width / n, img.height;
}

// Frame `frame` (0 is the first) of a filmstrip, at its own size or scaled to w by h logical pixels.
filmstrip :: (ui: *Ui, img: *Image, frames: int, frame: int, x: float64, y: float64, w: float64 = -1, h: float64 = -1, filter := Image_Filter.BILINEAR) {
    fw, fh := filmstrip_frame_size(img, frames);
    f := clamp(frame, 0, max(frames, 1) - 1);
    sx, sy := 0, f * fh;
    if img.height < img.width sx, sy = f * fw, 0;
    if w < 0 w = fw / img.density;
    if h < 0 h = fh / img.density;
    image_part(ui, img, sx, sy, fw, fh, x, y, w, h, filter);
}

// A knob drawn from a filmstrip: the frame for the parameter's position (the first at its minimum, the last at its
// maximum), at the frame's own size or w by h. It moves as [knob] does, by drag, wheel and keys, and shows the same
// tooltip. Draw its name and value around it yourself, the value with [param_control_overlay] first, which shows the
// box for a typed value there when it's open (a Ctrl-click or Enter opens it): see the synth example.
image_knob :: (ui: *Ui, index: int, img: *Image, frames: int, x: float64, y: float64, w: float64 = -1, h: float64 = -1) -> bool {
    if index < 0 || index >= ui.params.count return false;
    fw, fh := filmstrip_frame_size(img, frames);
    if w < 0 w = fw / img.density;
    if h < 0 h = fh / img.density;
    p := ui.params[index];
    inside := mouse_in(ui, x, y, w, h);
    changed := param_control(ui, index, inside, x, y, w, h, vertical = true);
    n := normalized(p, ui.host.value(ui.host.data, index));
    frame := cast(int) floor(n * (max(frames, 1) - 1) + 0.5);
    filmstrip(ui, img, frames, frame, x, y, w, h);
    return changed;
}

image_knob :: (ui: *Ui, field: string, img: *Image, frames: int, x: float64, y: float64, w: float64 = -1, h: float64 = -1) -> bool {
    return image_knob(ui, param_index(ui, field), img, frames, x, y, w, h);
}

#scope_file

snap :: (v: float64) -> int { return cast(int) floor(v + 0.5); }

// The part of the rectangle that the canvas and its clip let through.
visible :: (c: *Canvas, x0: int, y0: int, x1: int, y1: int) -> int, int, int, int {
    vx0, vy0, vx1, vy1 := max(x0, 0), max(y0, 0), min(x1, c.width), min(y1, c.height);
    if c.clipped {
        vx0 = max(vx0, c.clip_x0);
        vy0 = max(vy0, c.clip_y0);
        vx1 = min(vx1, c.clip_x1);
        vy1 = min(vy1, c.clip_y1);
    }
    return vx0, vy0, vx1, vy1;
}

// A premultiplied pixel over an opaque one.
over :: (d: u32, s: u32) -> u32 {
    a := s >> 24;
    if a == 255 return s & 0xFFFFFF;
    if s == 0 return d;
    k := 255 - a;
    r := ((s >> 16) & 0xFF) + (((d >> 16) & 0xFF) * k + 127) / 255;
    g := ((s >> 8) & 0xFF) + (((d >> 8) & 0xFF) * k + 127) / 255;
    b := (s & 0xFF) + ((d & 0xFF) * k + 127) / 255;
    return (r << 16) | (g << 8) | b;
}

// Four premultiplied pixels mixed by weights out of 256, each channel rounded.
bilinear :: (p00: u32, p01: u32, p10: u32, p11: u32, wx: u32, wy: u32) -> u32 {
    w00 := (256 - wx) * (256 - wy);
    w01 := wx * (256 - wy);
    w10 := (256 - wx) * wy;
    w11 := wx * wy;
    result: u32;
    for shift: u32.[0, 8, 16, 24] {
        c := ((p00 >> shift) & 0xFF) * w00 + ((p01 >> shift) & 0xFF) * w01 + ((p10 >> shift) & 0xFF) * w10 + ((p11 >> shift) & 0xFF) * w11;
        result |= ((c + 32768) >> 16) << shift;
    }
    return result;
}
