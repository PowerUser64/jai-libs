// Reading environment variables, through the C library or Windows, since the stdlib module for it is Jacket's own.

#scope_module

// The value of the environment variable `name`, in temporary storage, or "" when it isn't set. UTF-8 on every platform.
#if OS == .WINDOWS {
    Wide :: #import "Windows_Utf8";
    testkit_kernel32 :: #system_library "kernel32";
    GetEnvironmentVariableW :: (name: *u16, buffer: *u16, size: u32) -> u32 #foreign testkit_kernel32;

    environment_variable :: (name: string) -> string {
        wide_name, ok := Wide.utf8_to_wide(name,, temp);
        if !ok return "";
        // Asked with no room, it says how much the value needs, with its terminating zero. 0: not set.
        size := GetEnvironmentVariableW(xx wide_name, null, 0);
        while size {
            buffer := NewArray(size, u16, false,, temp);
            written := GetEnvironmentVariableW(xx wide_name, buffer.data, size);
            if written < size {
                if !written return "";
                value, converted := Wide.wide_to_utf8(buffer.data,, temp);
                return ifx converted then value else "";
            }
            size = written; // it grew in between
        }
        return "";
    }
} else {
    testkit_libc :: #system_library "libc";
    testkit_getenv :: (name: *u8) -> *u8 #foreign testkit_libc "getenv";

    environment_variable :: (name: string) -> string {
        value := testkit_getenv(temp_c_string(name));
        if !value return "";
        return copy_string(to_string(value),, temp);
    }
}
