// Loading a shared library and finding its symbols: dlopen on Linux and macOS, LoadLibraryW on Windows.

#import "Basic";

#if OS == .WINDOWS {
    #scope_file
    Win :: #import "Windows";
    Utf8 :: #import "Windows_Utf8";
    #scope_export
} else {
    #scope_file
    Posix :: #import "POSIX";
    #scope_export
}

// A loaded shared library. Release it with [close].
Shared_Library :: struct {
    handle: *void;
}

// Loads the shared library at `path`. The error is temporary text, empty on success.
open_shared_library :: (path: string) -> Shared_Library, error: string {
    #if OS == .WINDOWS {
        wide := Utf8.utf8_to_wide_new(path,, temp);
        handle := Win.LoadLibraryW(wide);
        if !handle return .{}, tprint("can't load %: Windows error %", path, Win.GetLastError());
        return .{cast(*void) handle}, "";
    } else {
        handle := Posix.dlopen(temp_c_string(path), Posix.RTLD_NOW | Posix.RTLD_LOCAL);
        if !handle return .{}, tprint("can't load %: %", path, to_string(Posix.dlerror()));
        return .{handle}, "";
    }
} @Opens

// The address of the exported symbol `name`, or null if the library has none.
find_symbol :: (library: Shared_Library, name: string) -> *void {
    if !library.handle return null;
    #if OS == .WINDOWS return cast(*void) Win.GetProcAddress(cast(Win.HMODULE) library.handle, temp_c_string(name));
    else return Posix.dlsym(library.handle, temp_c_string(name));
} @UseResult

// Unloads the library. Safe twice, and on a zero value.
close :: (library: *Shared_Library) {
    if !library.handle return;
    #if OS == .WINDOWS Win.FreeLibrary(cast(Win.HMODULE) library.handle);
    else Posix.dlclose(library.handle);
    library.* = .{};
}
