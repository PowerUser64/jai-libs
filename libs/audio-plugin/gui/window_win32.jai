// The editor's window on Windows: a child HWND of the host's window, with a window procedure for the mouse and a
// timer for redrawing what the audio thread or host changed. Windows calls the procedure from the host's message
// loop, on the main thread.

#load "win32.jai";

Native_Window :: struct {
    hwnd: HWND;
    capturing: bool;
    parent: HWND;
    dpi: u32;           // the parent's DPI when last looked at, to see it change
    high_surrogate: u16;    // the first half of a character that WM_CHAR gives in two
    tracking: bool;         // TrackMouseEvent was asked for WM_MOUSELEAVE
}

// Opens the editor in `parent`, an HWND.
open_window :: (e: *Editor, parent: *void) -> bool {
    if e.window.hwnd return true;
    if !register_class() return false;
    pw, ph := physical_size(e);
    hwnd := CreateWindowExW(0, wide(class_name), wide(""), WS_CHILD | WS_VISIBLE | WS_CLIPSIBLINGS, 0, 0, cast(s32) pw, cast(s32) ph, parent, null, module_instance, null);
    if !hwnd return false;
    e.window.hwnd = hwnd;
    e.window.parent = parent;
    e.window.dpi = windows_dpi(parent);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, cast(s64) e);
    SetTimer(hwnd, 1, 30, null);
    open_windows += 1;
    render(e);
    InvalidateRect(hwnd, null, 0);
    return true;
}

close_window :: (e: *Editor) {
    if !e.window.hwnd return;
    KillTimer(e.window.hwnd, 1);
    SetWindowLongPtrW(e.window.hwnd, GWLP_USERDATA, 0);
    DestroyWindow(e.window.hwnd);
    e.window = .{};
    open_windows -= 1;
    // The class names this library's window procedure: drop it with the last window, so a later copy of the library,
    // loaded elsewhere, can register its own.
    if open_windows == 0 && class_atom { UnregisterClassW(wide(class_name), module_instance); class_atom = 0; }
}

show_window :: (e: *Editor, show: bool) {
    if e.window.hwnd ShowWindow(e.window.hwnd, cast(s32) ifx show then SW_SHOW else SW_HIDE);
}

resize_window :: (e: *Editor) {
    if !e.window.hwnd return;
    pw, ph := physical_size(e);
    SetWindowPos(e.window.hwnd, null, 0, 0, cast(s32) pw, cast(s32) ph, SWP_NOMOVE | SWP_NOZORDER);
    InvalidateRect(e.window.hwnd, null, 0);
}

// Nothing to poll: Windows sends the window its messages.
poll_window :: (e: *Editor) {}

#scope_module

window_keys_from_host :: (e: *Editor) {}     // keys come to a window only with the focus, which it then doesn't take

// Takes the keyboard for typing, or gives it back to the host's window.
window_keyboard :: (e: *Editor, wanted: bool) {
    w := *e.window;
    if !w.hwnd return;
    if wanted SetFocus(w.hwnd);
    else if GetFocus() == w.hwnd SetFocus(w.parent);
}

window_set_clipboard :: (e: *Editor) {
    w := *e.window;
    if !w.hwnd || !OpenClipboard(w.hwnd) return;
    EmptyClipboard();
    units := utf8_to_utf16(e.clipboard);
    memory := GlobalAlloc(GMEM_MOVEABLE, cast(u64) (units.count * 2));
    if memory {
        p := GlobalLock(memory);
        if p { memcpy(p, units.data, units.count * 2); GlobalUnlock(memory); }
        if !p || !SetClipboardData(CF_UNICODETEXT, memory) GlobalFree(memory);     // once set, the clipboard owns it
    }
    CloseClipboard();
}

window_get_clipboard :: (e: *Editor) -> string, bool {
    w := *e.window;
    if !w.hwnd return e.clipboard, true;
    if !OpenClipboard(w.hwnd) return "", true;
    defer CloseClipboard();
    memory := GetClipboardData(CF_UNICODETEXT);
    if !memory return "", true;
    p := cast(*u16) GlobalLock(memory);
    if !p return "", true;
    text := utf16_to_utf8(.{cast(s64) (GlobalSize(memory) / 2), p});
    GlobalUnlock(memory);
    return text, true;
}

// A virtual-key code's Key, and the modifiers held now.
windows_key :: (vk: u64) -> Key {
    if (vk >= 0x30 && vk <= 0x39) || (vk >= 0x41 && vk <= 0x5A) return cast(Key) vk;
    if vk >= 0x70 && vk <= 0x7B return cast(Key) (cast(u64) Key.F1 + vk - 0x70);
    if vk == {
        case 0x08; return .BACKSPACE;
        case 0x09; return .TAB;
        case 0x0D; return .ENTER;
        case 0x1B; return .ESCAPE;
        case 0x20; return .SPACE;
        case 0x21; return .PAGE_UP;
        case 0x22; return .PAGE_DOWN;
        case 0x23; return .END;
        case 0x24; return .HOME;
        case 0x25; return .LEFT;
        case 0x26; return .UP;
        case 0x27; return .RIGHT;
        case 0x28; return .DOWN;
        case 0x2D; return .INSERT;
        case 0x2E; return .DELETE;
    }
    return .OTHER;
}

windows_modifiers :: () -> Key_Modifiers {
    m: Key_Modifiers;
    if GetKeyState(VK_SHIFT) < 0   m |= .SHIFT;
    if GetKeyState(VK_CONTROL) < 0 m |= .CONTROL;
    if GetKeyState(VK_MENU) < 0    m |= .ALT;
    if GetKeyState(VK_LWIN) < 0 || GetKeyState(VK_RWIN) < 0 m |= .SUPER;
    return m;
}

#scope_file

check_dpi :: (e: *Editor) {
    dpi := windows_dpi(e.window.parent);
    if dpi == e.window.dpi return;
    e.window.dpi = dpi;
    system_scale_changed(e, e.window.parent);
    InvalidateRect(e.window.hwnd, null, 0);
}

class_name: string;
class_atom: u16;
module_instance: HINSTANCE;
open_windows: int;

register_class :: () -> bool {
    if class_atom return true;
    // This DLL's handle, from an address inside it, so the class belongs to it rather than to the host.
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, cast(*u16) cast(*void) window_proc, *module_instance);
    class_name = sprint("JaiAudioPluginEditor%", cast(u64) module_instance,, plugin_heap());
    c: W_WNDCLASSEXW;
    c.cbSize = size_of(W_WNDCLASSEXW);
    c.lpfnWndProc = window_proc;
    c.hInstance = module_instance;
    c.hCursor = LoadCursorW(null, cast(*u16) cast(*void) IDC_ARROW);
    c.lpszClassName = wide(class_name);
    class_atom = RegisterClassExW(*c);
    return class_atom != 0;
}

window_proc :: (hwnd: HWND, message: u32, wparam: u64, lparam: s64) -> s64 #c_call {
    e := cast(*Editor) GetWindowLongPtrW(hwnd, GWLP_USERDATA);
    if !e return DefWindowProcW(hwnd, message, wparam, lparam);
    handled := true;
    with_main_context(#code {
        ev: Ui_Event;
        ev.time_ms = GetMessageTime();
        ev.x = lparam_x(lparam) / e.scale;
        ev.y = lparam_y(lparam) / e.scale;
        if message == {
            case WM_LBUTTONDOWN;
                SetCapture(hwnd);
                e.window.capturing = true;
                ev.kind = .PRESS;
                ev.modifiers = windows_modifiers();
                render(e, *ev);
                InvalidateRect(hwnd, null, 0);
            case WM_LBUTTONUP;
                if e.window.capturing { ReleaseCapture(); e.window.capturing = false; }
                ev.kind = .RELEASE;
                render(e, *ev);
                InvalidateRect(hwnd, null, 0);
            case WM_RBUTTONDOWN;
                ev.kind = .MENU;
                render(e, *ev);
                InvalidateRect(hwnd, null, 0);
            case WM_MOUSEMOVE;
                if !e.window.tracking {
                    track := W_TRACKMOUSEEVENT.{cast(u32) size_of(W_TRACKMOUSEEVENT), TME_LEAVE, hwnd, 0};
                    e.window.tracking = TrackMouseEvent(*track) != 0;
                }
                ev.kind = .MOVE;
                render(e, *ev);
                InvalidateRect(hwnd, null, 0);
            case WM_MOUSEWHEEL;
                // Screen coordinates, and the delta in the high word, 120 a notch.
                p := W_POINT.{cast(s32) lparam_x(lparam), cast(s32) lparam_y(lparam)};
                ScreenToClient(hwnd, *p);
                ev.kind = .WHEEL;
                ev.x = p.x / e.scale;
                ev.y = p.y / e.scale;
                ev.wheel = cast,no_check(s16) ((wparam >> 16) & 0xFFFF) / 120.0;
                render(e, *ev);
                InvalidateRect(hwnd, null, 0);
            case WM_MOUSELEAVE;
                e.window.tracking = false;
                ev.kind = .LEAVE;
                render(e, *ev);
                InvalidateRect(hwnd, null, 0);
            case WM_KEYDOWN; #through;
            case WM_SYSKEYDOWN; #through;
            case WM_KEYUP; #through;
            case WM_SYSKEYUP;
                if e.keys_from_host { handled = false; }
                else {
                    down := message == WM_KEYDOWN || message == WM_SYSKEYDOWN;
                    used := editor_key(e, down, windows_key(wparam), windows_modifiers(), "", ev.time_ms);
                    InvalidateRect(hwnd, null, 0);
                    if !used {
                        // The host's window has it, as if the editor weren't there; Alt's system keys go on as usual.
                        if message == WM_SYSKEYDOWN || message == WM_SYSKEYUP handled = false;
                        else if e.window.parent PostMessageW(e.window.parent, message, wparam, lparam);
                    }
                }
            case WM_CHAR;
                if e.keys_from_host { handled = false; }
                else {
                    unit := cast(u32) (wparam & 0xFFFF);
                    c: u32;
                    if unit >= 0xD800 && unit <= 0xDBFF { e.window.high_surrogate = cast(u16) unit; }
                    else if unit >= 0xDC00 && unit <= 0xDFFF {
                        if e.window.high_surrogate c = 0x10000 + (((cast(u32) e.window.high_surrogate) - 0xD800) << 10) + (unit - 0xDC00);
                        e.window.high_surrogate = 0;
                    } else c = unit;
                    if c >= 0x20 && c != 0x7F {
                        buffer: [4] u8;
                        n := utf8_encode(c, buffer.data);
                        if n editor_text(e, .{n, buffer.data});
                        InvalidateRect(hwnd, null, 0);
                    }
                }
            case WM_KILLFOCUS;
                if e.has_keyboard {
                    ev.kind = .FOCUS_OUT;
                    render(e, *ev);
                    InvalidateRect(hwnd, null, 0);
                }
            case WM_DPICHANGED; #through;
            case WM_DPICHANGED_AFTERPARENT;
                check_dpi(e);
            case WM_TIMER;
                // A host that is per-monitor aware (v1) moves its window to another monitor without telling the
                // child: look at the parent's DPI each tick too, which is cheap.
                check_dpi(e);
                if e.dirty || values_changed(e) { render(e); InvalidateRect(hwnd, null, 0); }
            case WM_ERASEBKGND;
                // Nothing: the paint covers it all, and erasing would flicker.
            case WM_PAINT;
                ps: W_PAINTSTRUCT;
                dc := BeginPaint(hwnd, *ps);
                info: W_BITMAPINFO;
                info.bmiHeader.biSize = size_of(W_BITMAPINFOHEADER);
                info.bmiHeader.biWidth = cast(s32) e.canvas.width;
                info.bmiHeader.biHeight = -cast(s32) e.canvas.height;     // top-down
                info.bmiHeader.biPlanes = 1;
                info.bmiHeader.biBitCount = 32;
                StretchDIBits(dc, 0, 0, cast(s32) e.canvas.width, cast(s32) e.canvas.height, 0, 0, cast(s32) e.canvas.width, cast(s32) e.canvas.height, e.canvas.pixels.data, *info, DIB_RGB_COLORS, SRCCOPY);
                EndPaint(hwnd, *ps);
            case;
                handled = false;
        }
    });
    if message == WM_ERASEBKGND return 1;
    if handled return 0;
    return DefWindowProcW(hwnd, message, wparam, lparam);
}
