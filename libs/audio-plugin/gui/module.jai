// audio-plugin/gui: plugin editors drawn in pure Jai. A software renderer draws immediate-mode widgets (knobs,
// sliders, switches, text) into a pixel buffer, which is blitted to a native child window inside the host's: X11 on
// Linux, an HWND on Windows, an NSView on macOS. No GPU, and no graphics library.
//
// Every plugin gets a generic editor from its @Param list. A plugin draws its own instead with an `editor` procedure
// and `EDITOR_SIZE` inside its struct:
//
// ```jai,ignore
// #import "audio-plugin/gui";
// Gain :: struct {
//     ...
//     EDITOR_SIZE :: int.[220, 140];
//     editor :: (g: *Gain, ui: *Ui) {
//         clear(ui.canvas, ui.theme.background);
//         knob(ui, "gain_db", 20, 20);
//     }
// }
// ```
//
// Read parameter values in `editor` through the widgets or `ui.host.value`, never the struct's fields: the struct
// belongs to the audio thread.

#import "Basic";
#import "Math";
#import "File";
#import "audio-plugin";
#import "font";

#load "font.jai";
#load "canvas.jai";
#load "ui.jai";
#load "keys.jai";
#load "text_field.jai";
#load "tooltip.jai";
#load "presets.jai";
#load "editor.jai";
#load "text.jai";
#load "qoi.jai";
#load "png.jai";
#load "inflate.jai";
#load "image.jai";
#load "window.jai";
#load "scale.jai";
#load "user_scale.jai";
