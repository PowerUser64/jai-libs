// The few Win32 calls an editor (and the test host) needs, declared here rather than taken from the Windows module,
// so the layouts are the ones written out below. 64-bit Windows.

user32 :: #system_library "user32";
gdi32 :: #system_library "gdi32";
kernel32 :: #system_library "kernel32";

HWND :: *void;
HDC :: *void;
HINSTANCE :: *void;

W_POINT :: struct { x: s32; y: s32; }
W_RECT :: struct { left: s32; top: s32; right: s32; bottom: s32; }

W_WNDCLASSEXW :: struct {
    cbSize: u32;
    style: u32;
    lpfnWndProc: (hwnd: HWND, message: u32, wparam: u64, lparam: s64) -> s64 #c_call;
    cbClsExtra: s32;
    cbWndExtra: s32;
    hInstance: HINSTANCE;
    hIcon: *void;
    hCursor: *void;
    hbrBackground: *void;
    lpszMenuName: *u16;
    lpszClassName: *u16;
    hIconSm: *void;
}

W_PAINTSTRUCT :: struct {
    hdc: HDC;
    fErase: s32;
    rcPaint: W_RECT;
    fRestore: s32;
    fIncUpdate: s32;
    rgbReserved: [32] u8;
}

W_BITMAPINFOHEADER :: struct {
    biSize: u32;
    biWidth: s32;
    biHeight: s32;
    biPlanes: u16;
    biBitCount: u16;
    biCompression: u32;
    biSizeImage: u32;
    biXPelsPerMeter: s32;
    biYPelsPerMeter: s32;
    biClrUsed: u32;
    biClrImportant: u32;
}

W_BITMAPINFO :: struct {
    bmiHeader: W_BITMAPINFOHEADER;
    bmiColors: [1] u32;
}

W_MSG :: struct {
    hwnd: HWND;
    message: u32;
    wParam: u64;
    lParam: s64;
    time: u32;
    pt: W_POINT;
    lPrivate: u32;
}

WM_DESTROY :: 0x0002;
WM_KILLFOCUS :: 0x0008;
WM_KEYDOWN :: 0x0100;
WM_KEYUP :: 0x0101;
WM_CHAR :: 0x0102;
WM_SYSKEYDOWN :: 0x0104;
WM_SYSKEYUP :: 0x0105;
WM_MOUSELEAVE :: 0x02A3;
TME_LEAVE :: 2;
MK_SHIFT :: 4;
MK_CONTROL :: 8;
CF_UNICODETEXT :: 13;
GMEM_MOVEABLE :: 2;
VK_SHIFT :: 0x10;
VK_CONTROL :: 0x11;
VK_MENU :: 0x12;
VK_LWIN :: 0x5B;
VK_RWIN :: 0x5C;
WM_PAINT :: 0x000F;
WM_ERASEBKGND :: 0x0014;
WM_TIMER :: 0x0113;
WM_MOUSEMOVE :: 0x0200;
WM_LBUTTONDOWN :: 0x0201;
WM_RBUTTONDOWN :: 0x0204;
WM_LBUTTONUP :: 0x0202;
WM_MOUSEWHEEL :: 0x020A;
WM_DPICHANGED :: 0x02E0;
WM_DPICHANGED_AFTERPARENT :: 0x02E3;
WS_CHILD :: 0x40000000;
WS_VISIBLE :: 0x10000000;
WS_CLIPSIBLINGS :: 0x04000000;
WS_OVERLAPPEDWINDOW :: 0x00CF0000;
GWLP_USERDATA :: -21;
GW_CHILD :: 5;
SW_HIDE :: 0;
SW_SHOW :: 5;
SWP_NOMOVE :: 0x0002;
SWP_NOZORDER :: 0x0004;
PM_REMOVE :: 1;
MK_LBUTTON :: 1;
DIB_RGB_COLORS :: 0;
SRCCOPY :: 0x00CC0020;
IDC_ARROW :: 32512;
GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS :: 4;
GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT :: 2;

RegisterClassExW :: (c: *W_WNDCLASSEXW) -> u16 #foreign user32;
UnregisterClassW :: (name: *u16, instance: HINSTANCE) -> s32 #foreign user32;
CreateWindowExW :: (ex_style: u32, class_name: *u16, name: *u16, style: u32, x: s32, y: s32, w: s32, h: s32, parent: HWND, menu: *void, instance: HINSTANCE, param: *void) -> HWND #foreign user32;
DestroyWindow :: (hwnd: HWND) -> s32 #foreign user32;
DefWindowProcW :: (hwnd: HWND, message: u32, wparam: u64, lparam: s64) -> s64 #foreign user32;
SetWindowLongPtrW :: (hwnd: HWND, index: s32, value: s64) -> s64 #foreign user32;
GetWindowLongPtrW :: (hwnd: HWND, index: s32) -> s64 #foreign user32;
BeginPaint :: (hwnd: HWND, ps: *W_PAINTSTRUCT) -> HDC #foreign user32;
EndPaint :: (hwnd: HWND, ps: *W_PAINTSTRUCT) -> s32 #foreign user32;
InvalidateRect :: (hwnd: HWND, rect: *W_RECT, erase: s32) -> s32 #foreign user32;
UpdateWindow :: (hwnd: HWND) -> s32 #foreign user32;
SetTimer :: (hwnd: HWND, id: u64, ms: u32, proc: *void) -> u64 #foreign user32;
KillTimer :: (hwnd: HWND, id: u64) -> s32 #foreign user32;
SetCapture :: (hwnd: HWND) -> HWND #foreign user32;
ReleaseCapture :: () -> s32 #foreign user32;
ShowWindow :: (hwnd: HWND, cmd: s32) -> s32 #foreign user32;
SetWindowPos :: (hwnd: HWND, after: HWND, x: s32, y: s32, cx: s32, cy: s32, flags: u32) -> s32 #foreign user32;
ScreenToClient :: (hwnd: HWND, p: *W_POINT) -> s32 #foreign user32;
ClientToScreen :: (hwnd: HWND, p: *W_POINT) -> s32 #foreign user32;
GetMessageTime :: () -> s32 #foreign user32;
SendMessageW :: (hwnd: HWND, message: u32, wparam: u64, lparam: s64) -> s64 #foreign user32;
PeekMessageW :: (msg: *W_MSG, hwnd: HWND, first: u32, last: u32, remove_flags: u32) -> s32 #foreign user32;
TranslateMessage :: (msg: *W_MSG) -> s32 #foreign user32;
DispatchMessageW :: (msg: *W_MSG) -> s64 #foreign user32;
GetWindow :: (hwnd: HWND, cmd: u32) -> HWND #foreign user32;
LoadCursorW :: (instance: HINSTANCE, name: *u16) -> *void #foreign user32;
StretchDIBits :: (hdc: HDC, x: s32, y: s32, w: s32, h: s32, sx: s32, sy: s32, sw: s32, sh: s32, bits: *void, info: *W_BITMAPINFO, usage: u32, rop: u32) -> s32 #foreign gdi32;
GetModuleHandleExW :: (flags: u32, name: *u16, module: *HINSTANCE) -> s32 #foreign kernel32;
GetModuleHandleW :: (name: *u16) -> HINSTANCE #foreign kernel32;
GetProcAddress :: (module: HINSTANCE, name: *u8) -> *void #foreign kernel32;
GetParent :: (hwnd: HWND) -> HWND #foreign user32;
GetClientRect :: (hwnd: HWND, rect: *W_RECT) -> s32 #foreign user32;
SetFocus :: (hwnd: HWND) -> HWND #foreign user32;
GetFocus :: () -> HWND #foreign user32;
GetKeyState :: (key: s32) -> s16 #foreign user32;
PostMessageW :: (hwnd: HWND, message: u32, wparam: u64, lparam: s64) -> s32 #foreign user32;
TrackMouseEvent :: (track: *W_TRACKMOUSEEVENT) -> s32 #foreign user32;
OpenClipboard :: (owner: HWND) -> s32 #foreign user32;
CloseClipboard :: () -> s32 #foreign user32;
EmptyClipboard :: () -> s32 #foreign user32;
SetClipboardData :: (format: u32, data: *void) -> *void #foreign user32;
GetClipboardData :: (format: u32) -> *void #foreign user32;
GlobalAlloc :: (flags: u32, bytes: u64) -> *void #foreign kernel32;
GlobalFree :: (memory: *void) -> *void #foreign kernel32;
GlobalLock :: (memory: *void) -> *void #foreign kernel32;
GlobalUnlock :: (memory: *void) -> s32 #foreign kernel32;
GlobalSize :: (memory: *void) -> u64 #foreign kernel32;

W_TRACKMOUSEEVENT :: struct {
    cbSize: u32;
    dwFlags: u32;
    hwndTrack: HWND;
    dwHoverTime: u32;
}

// lParam's packed client coordinates, signed.
lparam_x :: (l: s64) -> int { return cast(int) cast,no_check(s16) (l & 0xFFFF); }
lparam_y :: (l: s64) -> int { return cast(int) cast,no_check(s16) ((l >> 16) & 0xFFFF); }
make_lparam :: (x: int, y: int) -> s64 { return cast(s64) (((cast,no_check(u32) y & 0xFFFF) << 16) | (cast,no_check(u32) x & 0xFFFF)); }

// A NUL-terminated UTF-16 copy of ASCII `text`, in temporary storage.
wide :: (text: string) -> *u16 {
    w := cast(*u16) talloc((text.count + 1) * 2);
    for 0..text.count - 1 w[it] = text[it];
    w[text.count] = 0;
    return w;
}
