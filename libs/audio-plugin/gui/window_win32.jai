// The editor's window on Windows: a child HWND of the host's window, with a window procedure for the mouse and a
// timer for redrawing what the audio thread or host changed. Windows calls the procedure from the host's message
// loop, on the main thread.

#load "win32.jai";

Native_Window :: struct {
    hwnd: HWND;
    capturing: bool;
    parent: HWND;
    dpi: u32;           // the parent's DPI when last looked at, to see it change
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
