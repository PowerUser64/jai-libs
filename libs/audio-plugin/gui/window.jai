// The native child window an editor draws into, for each platform.

#if OS == .LINUX        #load "window_x11.jai";
else #if OS == .WINDOWS #load "window_win32.jai";
else #if OS == .MACOS   #load "window_cocoa.jai";
else {
    Native_Window :: struct { handle: *void; }
    open_window :: (e: *Editor, parent: *void) -> bool { return false; }
    close_window :: (e: *Editor) {}
    poll_window :: (e: *Editor) {}
    resize_window :: (e: *Editor) {}
    show_window :: (e: *Editor, show: bool) {}
}
