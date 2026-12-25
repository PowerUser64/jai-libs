# dear-imgui

Jai bindings for [Dear ImGui](https://github.com/ocornut/imgui) 1.93.1, with docking: windows, buttons, sliders, tables, text fields and menus for tools, editors and debug views. You call a procedure for each widget in each frame, and there's nothing to keep in step. Two modules come with it: one opens a window, and one draws into pixels in memory.

| Platforms | Linux x64. The others are in the code and untested: [details](#testing) |
|---|---|
| **License** | MIT: [details](#license) |
| **At run time** | Nothing but the C library. With `dear-imgui/app`, OpenGL 3, and on Linux X11 |
| **Is it ready?** | See [how far it is](https://github.com/PowerUser64/jai-libs#libraries), and [whether it works with the official Jai compiler](https://github.com/PowerUser64/jai-libs#official-compiler) |

Jai compilers come with a module for Dear ImGui too, named `ImGui`. It has the C++ functions as they are. This one takes Jai strings and values, closes what it opens, and has newer features, a window and a software renderer. Both can be in one program on Linux, and `#import "ImGui"` is still the compiler's.

## Quick start

```jai
#import "Basic";
#import "dear-imgui";
#import "dear-imgui/app";

Shape :: enum { SINE; SAW; SQUARE; }

main :: () {
    app, error := open_app("Synthesizer", 640, 400);
    if error { print("%\n", error); exit(1); }
    defer close(*app);

    gain: float = -6;
    shape := Shape.SAW;
    name := copy_string("Untitled");

    while next_frame(*app) {
        window("Sound", #code {
            input_text("Name", *name);
            combo("Shape", *shape);
            slider("Gain", *gain, -60, 6, "% dB", decimals = 1);
            if button("Reset") gain = -6;
            text("% is a % at % dB", name, shape, gain);
        });
    }
}
```

[Install it](#install), save this as `main.jai`, and run:

```sh
jaic main.jai -import_dir path/to/jai-libs/bindings -exe main && ./main
```

On Linux, a program with a window needs the development files of X11 and OpenGL to link: `apt install libx11-dev libgl-dev` on Debian and Ubuntu. Without `dear-imgui/app`, nothing.

## Install

You need [Jacket](https://github.com/matteopolak/jacket), an independent compiler for Jai, whose command is `jaic`, and a linker: `cc` on Linux, Xcode Command Line Tools on macOS, or Visual Studio Build Tools on Windows. Then choose one:

| From | Steps |
|---|---|
| A clone or submodule of [jai-libs](https://github.com/PowerUser64/jai-libs) | `jaic path/to/jai-libs/build.jai -interp -- libs dear-imgui` downloads the compiled library. Compile with `-import_dir path/to/jai-libs/bindings` |
| A [package](https://github.com/PowerUser64/jai-libs/releases?q=dear-imgui&expanded=true) | Unpack the one for your platform. Compile with `-import_dir` and the folder that holds `dear-imgui/`, or put `dear-imgui/` into `modules/` beside your program |
| Jacket's dependencies, in a git repository with a `jacket.toml` | `jacket dep add https://github.com/PowerUser64/jai-libs --name dear-imgui --module bindings/dear-imgui --min-release-age 0`, then `jaic modules/dear-imgui/build.jai -interp -- libs dear-imgui`. Then `jacket run`, or compile with `-import_dir modules/dear-imgui/bindings` |

`--min-release-age 0` turns off a safety wait: Jacket takes only releases that have been out for a while, and it can't tell how old a commit of this repository is.

## API

| File | What's in it |
|---|---|
| [widgets.jai](widgets.jai) | Text, buttons, checkboxes, sliders, number and text fields, colors, pictures, curves, drag and drop, and what the mouse and keys did |
| [scopes.jai](scopes.jai) | Windows, menus, popups, tables, trees, tabs, lists, and settings for a few widgets, such as `with_id` and `with_style_color` |
| [draw.jai](draw.jai) | Lines, shapes and text of your own |
| [module.jai](module.jai) | `create_imgui` and its options, frames, themes, fonts, window positions, the clipboard, and what your own window and renderer need |
| [enums.jai](enums.jai) | The flags, keys and colors |
| [app](app/module.jai) | `open_app`, `next_frame`: a window on Linux, Windows and macOS |
| [software](software/module.jai) | `make_canvas`, `draw_frame`: pixels in memory |

**What begins also ends.** `window("Tools", #code { ... });` closes itself, also after a `return` or `break` inside. The other form is `if begin_window("Tools") { defer end_window(); ... }`. It's the same for every pair: end it only if the begin said true. Dear ImGui's own rule differs between them.

**Labels** are what a widget is known by, so two in a window need different ones. `"Delete##2"` shows only `Delete`. In a loop, use `with_id(it_index, #code { ... });`.

**Numbers:** sliders and fields take a pointer to any integer or float, to a fixed array of them, or to a Vector2, 3 or 4. In a format, the first `%` is the number, and the rest is shown as it is.

**Enums:** `combo("Shape", *shape)` offers an enum's names. `checkbox("Bold", *style, .BOLD)` is for one flag of an `enum_flags` value.

**Text fields:** `input_text` takes a `*string` from `context.allocator`, which it replaces when the text changes. Never give it a literal that can be typed into. Or give it a `*[..] u8`. Neither has a limit.

**Fonts:** Dear ImGui's own has few letters beyond English. `add_font` takes a TrueType or OpenType file's bytes, such as `FONT_NOTO_SANS_DATA` of [font](https://github.com/PowerUser64/jai-libs/tree/trunk/libs/font), and any size can be had of it.

**Files:** nothing is read or written unless you name a `settings_file` in the options.

## Without a window, or with your own

```jai
#import "Basic";
#import "dear-imgui";
#import "dear-imgui/software";

main :: () {
    ui := create_imgui();
    defer close(*ui);
    canvas := make_canvas(320, 200);
    defer free_canvas(*canvas);

    for 1..2 {      // a window is shown from its second frame on
        begin_frame(*ui, 320, 200);
        window("Hello", #code { text("Drawn without a window"); });
        clear_canvas(*canvas, .{ 0.2, 0.3, 0.4, 1 });
        draw_frame(*canvas, end_frame(*ui));
    }
    print("% pixels, the first is %\n", canvas.pixels.count, get_pixel(canvas, 0, 0));
}
```

The software renderer needs no graphics card, and gives the same pixels each time. A full window of 1920 * 1200 takes about a millisecond with `-o` and eight without, on a fast processor of 2025. It suits pictures, tests, and editors of audio plugins, whose window shows a bitmap: make the canvas with `order = .BGRA` for X11, Windows and macOS.

For your own window and renderer: pass what the user does with the `add_*` procedures, then call `begin_frame`, the widgets and `end_frame`. Do what `texture_requests` asks for, as Dear ImGui adds letters to its textures while the program runs, and draw what `draw_commands` gives. [software/module.jai](software/module.jai) and [app/module.jai](app/module.jai) are examples.

## Good to know

- **Mistakes:** a missing `end_window` or the like stops the program, with a message that names the window. With a `mistake_handler` in the options, it gets the message instead, Dear ImGui repairs the frame, and the program goes on.
- **Failed checks inside Dear ImGui** end the program, with the check in the message. Nothing can prevent that, not even your own `assertion_failed`, since what comes after a check counts on it.
- **Widget calls outside a frame** crash.
- **Several interfaces** can be in one program, in turns or on threads of their own. Each thread has a current one. One `Imgui` belongs to one thread at a time, and its mistake handler and clipboard procedures run with the context of the thread that called `begin_frame` or `make_current` for it last.
- **Memory:** Dear ImGui allocates with `malloc`, and `close` frees it. Widget calls leave no temporary storage behind, so a loop needn't reset it for them. Only a text field's `[..] u8` that is in temporary storage itself grows there.
- **Names:** short ones such as `text` and `button` are in your scope with a plain import. `Ui :: #import "dear-imgui";` works too, for all but `for visible_rows(...)`.
- **Fonts from outside:** `add_font` checks that a font's tables are within the file. Dear ImGui trusts what's in them, so a font made to do harm may do it.

## Limits

| Not available | Instead |
|---|---|
| Windows outside of the program's own window (multi-viewport), and setting up docked windows by code | The raw C API has the first, and needs a renderer for it |
| Selecting several rows (multi-select) | The raw C API |
| Pointer shapes in `dear-imgui/app`: it's always the arrow. And a second app at the same time | Your own window |
| In `dear-imgui/app` on Linux, typing letters that aren't in Latin-1, such as Greek, and input methods for Chinese, Japanese and Korean. The compiler's module Input doesn't pass them on | Pasting works |
| `#run` | |

## Examples

Run them from this folder, such as `jaic examples/hello.jai -import_dir .. -exe .build/hello && .build/hello`.

| Example | What it shows |
|---|---|
| [hello](examples/hello.jai) | Three frames without a window or renderer |
| [picture](examples/picture.jai) | An interface drawn into `examples/picture.ppm` |
| [tool](examples/tool.jai) | A window with a list of tasks: a table that sorts, a text field and a menu |

## The raw C API

All of Dear ImGui's public API is in `dear-imgui/c`, as [dear_bindings](https://github.com/dearimgui/dear_bindings) 0.29 gives it to C. It works on the current interface, so within a frame, or after `make_current`:

```jai,ignore
C :: #import "dear-imgui/c";
make_current(*ui);
C.GetStyle().WindowRounding = 6;
```

## Testing

Tests and examples pass on Linux x64, with a window on an X server without a screen. A C++ program makes the same calls on Dear ImGui itself: in 60 frames of clicking and typing, what's drawn is the same to the last bit on Linux x64. Elsewhere the last frame is compared, to within a hundredth of a pixel, since other C libraries' sines can differ in the last bit. Each struct of the raw API is compared with C++'s. The software renderer is tested against known pixels, and the window against the software renderer. **Linux ARM64, Windows and macOS have never been tried.** [MAINTAINING.md](MAINTAINING.md) has the details.

## License

Dear ImGui and dear_bindings are under the MIT License, and so are the two fonts in Dear ImGui. A program that you distribute must come with [imgui-LICENSE](vendor/licenses/imgui-LICENSE), [dear_bindings-LICENSE](vendor/licenses/dear_bindings-LICENSE) and [proggy-fonts-LICENSE](vendor/licenses/proggy-fonts-LICENSE). The stb libraries in it are in the public domain. The binding's own code is under the [MIT License](https://github.com/PowerUser64/jai-libs/blob/trunk/LICENSE).
